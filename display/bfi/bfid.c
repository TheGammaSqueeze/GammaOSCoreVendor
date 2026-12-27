/* bfid: vblank-locked backlight strobe driver for the RG DDS (probe).
 *
 * One SCHED_FIFO thread per panel. Each waits for its panel's vblank (DRM_IOCTL_WAIT_VBLANK on
 * /dev/dri/card0, never as its DRM master), sleeps to the lit window's start, writes "1" to the
 * rgdds_bfi.ko gate node, sleeps lit_us more and writes "0". Sleeps end spin_us (default 150) early and spin
 * the rest, since the scheduler wake-up alone wanders by tens of microseconds.
 *
 * Config /data/local/tmp/rgdds_bfid.conf (key=value, re-read when it changes):
 *   top=0|1 bottom=0|1        which panels strobe
 *   level=0..3                dark fraction of each frame: 0 off (panels lit), 1 = 25%, 2 = 50%,
 *                             3 = "75%" in the settings, 60% dark in fact (see the lit time);
 *                             the lit time follows each panel's measured vblank period
 *   top_lit_us=N bottom_lit_us=N   absolute lit time override for testing (0 = use level)
 *   top_offset_us=N bottom_offset_us=N   start of the lit window after the vblank; a window
 *                             that runs past the next vblank stays lit across it
 *   top_crtc=ID bottom_crtc=ID     DRM CRTC object ids (default 180 / 245)
 *   spin_us=N                 how long before each gate the sleep ends and a spin begins
 * Every 5 s per panel: frames, vblank period, missed vblanks, wake lateness, gate write cost,
 * where the lit window actually began and how long it lasted.
 * SIGTERM/SIGINT: leaves both panels lit and the module disabled.
 */
#define _GNU_SOURCE
#include <drm/drm.h>
#include <drm/drm_mode.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

/* the config file: argv[1] (the vendor service passes /data/vendor/gammaos/bfid.conf), else the
 * test tools' copy */
static const char *CONF = "/data/local/tmp/rgdds_bfid.conf";
#define KMOD "/sys/kernel/rgdds_bfi/"

typedef struct {
   const char *name, *node;
   volatile int enabled, lit_us, offset_us, crtc;
   unsigned int seq;   /* last vblank sequence handled (0: none yet) */
   int cpu, pipe, gate_fd;
} panel_t;

static volatile int g_stop;
#define END_MARGIN_NS 1200000LL   /* lit window end to the next vblank, at the least */
#define START_MARGIN_NS 400000LL  /* a gate write after a vblank: not before this */
#define MIN_LEVEL_LIT_NS 6000000LL   /* shortest lit pulse both panels show (see lit time) */
static volatile int g_level = 2;     /* conf level: dark quarters of the frame (0..3) */
static volatile int g_spin_us = 150;   /* conf spin_us: how early a sleep ends to spin */
static int g_drm;
static panel_t g_p[2] = {
   { "top", KMOD "top", 0, 0, 0, 180, 6, -1, -1 },
   { "bottom", KMOD "bottom", 0, 0, 0, 245, 5, -1, -1 },
};

static int64_t now_ns(void)
{
   struct timespec ts;
   clock_gettime(CLOCK_MONOTONIC, &ts);
   return (int64_t)ts.tv_sec * 1000000000LL + ts.tv_nsec;
}

/* Returns how late the spin ended past @t (ns). */
static int64_t sleep_until(int64_t t)
{
   int64_t early = t - g_spin_us * 1000LL, n;
   struct timespec ts = { early / 1000000000LL, early % 1000000000LL };
   if (early > now_ns())
      while (clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &ts, NULL) == EINTR && !g_stop)
         ;
   while ((n = now_ns()) < t && !g_stop)
      ;
   return n - t;
}

static void load_conf(void)
{
   FILE *f = fopen(CONF, "re");
   char line[128];
   if (!f)
      return;
   while (fgets(line, sizeof(line), f))
   {
      char k[48];
      int v, i;
      if (sscanf(line, "%47[^=]=%d", k, &v) != 2)
         continue;
      if (!strcmp(k, "level"))
         g_level = v < 0 ? 0 : v > 3 ? 3 : v;
      if (!strcmp(k, "spin_us"))
         g_spin_us = v < 50 ? 50 : v > 3000 ? 3000 : v;
      for (i = 0; i < 2; i++)
      {
         size_t l = strlen(g_p[i].name);
         const char *s;
         if (strncmp(k, g_p[i].name, l))
            continue;
         s = k + l;
         if (!*s) g_p[i].enabled = v;
         else if (!strcmp(s, "_lit_us")) g_p[i].lit_us = v <= 0 ? 0 : v < 500 ? 500 : v > 16000 ? 16000 : v;
         else if (!strcmp(s, "_offset_us")) g_p[i].offset_us = v < 0 ? 0 : v > 16000 ? 16000 : v;
         else if (!strcmp(s, "_crtc")) g_p[i].crtc = v;
      }
   }
   fclose(f);
}

static int pipe_of_crtc(uint32_t id)
{
   struct drm_mode_card_res res = {0};
   uint32_t crtcs[32];
   unsigned k;
   if (ioctl(g_drm, DRM_IOCTL_MODE_GETRESOURCES, &res) != 0 || res.count_crtcs > 32)
      return -1;
   memset(&res, 0, sizeof(res));
   res.count_crtcs = 32;
   res.crtc_id_ptr = (uint64_t)(uintptr_t)crtcs;
   if (ioctl(g_drm, DRM_IOCTL_MODE_GETRESOURCES, &res) != 0)
      return -1;
   for (k = 0; k < res.count_crtcs; k++)
      if (crtcs[k] == id)
         return (int)k;
   return -1;
}

static int64_t wait_vblank(panel_t *p)
{
   union drm_wait_vblank v;
   memset(&v, 0, sizeof(v));
   /* The vblank after the last one handled, by its number: the lit window can end a fraction of a
    * millisecond before the next vblank (bfi_start.sh puts it last in the frame), and a waiter that
    * wakes just after that vblank must still get it (DRM answers at once with its time) instead of
    * the one after, which would leave a frame unstrobed. */
   const unsigned int hi = (p->pipe << _DRM_VBLANK_HIGH_CRTC_SHIFT) & _DRM_VBLANK_HIGH_CRTC_MASK;
   v.request.type = p->seq ? (_DRM_VBLANK_ABSOLUTE | hi) : (_DRM_VBLANK_RELATIVE | hi);
   v.request.sequence = p->seq ? p->seq + 1 : 1;
   if (ioctl(g_drm, DRM_IOCTL_WAIT_VBLANK, &v) != 0)
   {
      p->seq = 0;
      return 0;
   }
   p->seq = v.reply.sequence;
   return (int64_t)v.reply.tval_sec * 1000000000LL + (int64_t)v.reply.tval_usec * 1000LL;
}

static int64_t gate(panel_t *p, int lit)
{
   int64_t t = now_ns();
   pwrite(p->gate_fd, lit ? "1" : "0", 1, 0);
   return now_ns() - t;
}

#define MINI(a, b) do { if ((b) < (a)) (a) = (b); } while (0)
#define MAXI(a, b) do { if ((b) > (a)) (a) = (b); } while (0)

static void *panel_main(void *arg)
{
   panel_t *p = arg;
   struct sched_param sp = { 90 };
   cpu_set_t cs;
   int64_t last = 0, stat_t = now_ns(), per = 16666667;
   int64_t wsum = 0, wmax = 0, late_max = 0, on_min = INT64_MAX, on_max = 0;
   int64_t lit_min = INT64_MAX, lit_max = 0, dmin = INT64_MAX, dmax = 0;
   long frames = 0, missed = 0, wn = 0;
   int lit = 1;
   int64_t lit_ns, on_at = 0;

   pthread_setschedparam(pthread_self(), SCHED_FIFO, &sp);
   CPU_ZERO(&cs);
   CPU_SET(p->cpu, &cs);
   sched_setaffinity(0, sizeof(cs), &cs);
   while (!g_stop)
   {
      int64_t T = wait_vblank(p), a, e, w, l;
      if (!T)
      {
         usleep(5000);
         continue;
      }
      if (last)
      {
         int64_t d = T - last;
         MINI(dmin, d);
         MAXI(dmax, d);
         if (d > 12000000 && d < 24000000)
            per = (per * 7 + d) / 8;
         else if (d >= 24000000)
            missed += d / per - 1 > 0 ? d / per - 1 : 1;
      }
      last = T;
      if (!p->enabled || (!g_level && !p->lit_us))
      {
         if (!lit)
            gate(p, 1), lit = 1;
         continue;
      }
      /* Lit time: the override, else the level's share of this panel's measured period: three
       * quarters at level 1, half at level 2, two fifths at level 3. The settings call level 3
       * "75%", and a quarter of the frame lit is what it stood for; that pulse is too short for
       * the backlight (below), so it ran at the 6 ms floor, 64% dark, which the owner found too
       * strong on the console. Two fifths (6.67 ms at 60 Hz, 60% dark) is the strongest step he
       * was content with, against 6.32 ms and 6.0 ms tried beside it. */
      lit_ns = p->lit_us ? p->lit_us * 1000LL
             : g_level >= 3 ? per * 2 / 5 : per * (4 - g_level) / 4;
      /* The panels' LED drivers give no light at all on short pulses: 4.2 ms (75% of a 16.7 ms
       * frame) left the top panel black and 5 ms flickered a little, while 6 ms is steady and even on both
       * panels, checked by eye on the console. Level lit times never go under that; the test override is left as given. */
      if (!p->lit_us && lit_ns < MIN_LEVEL_LIT_NS)
         lit_ns = MIN_LEVEL_LIT_NS;
      /* Lit window [offset, offset + lit) after this vblank. It may run across the next vblank:
       * the panel writes its rows through the whole frame and the rows written around the
       * window's start are lit half way through their change, so where that strip lies on the
       * screen follows the offset, and a window that starts late in the frame puts the clean
       * part in the middle. Only the two gate writes stay clear of the vblank itself: a write
       * takes up to ~0.3 ms, and one that ran past the vblank left frames unstrobed (flicker). */
      a = p->offset_us * 1000LL;
      if (a > per - END_MARGIN_NS)
         a = per - END_MARGIN_NS;
      e = a + lit_ns;                       /* the window's end, after this vblank */
      if (e > per - END_MARGIN_NS && e < per + START_MARGIN_NS)
         e = e - per < -END_MARGIN_NS / 2 ? per - END_MARGIN_NS : per + START_MARGIN_NS;
      if (e > per)
      {
         /* the window opened in the frame before: close it first, then open this frame's */
         if (lit)
         {
            l = sleep_until(T + e - per);
            MAXI(late_max, l);
            w = gate(p, 0);
            wsum += w; wn++; MAXI(wmax, w);
            if (on_at)
            {
               MINI(lit_min, now_ns() - on_at); MAXI(lit_max, now_ns() - on_at);
            }
            lit = 0;
         }
         l = sleep_until(T + a);
         MAXI(late_max, l);
         w = gate(p, 1);
         on_at = now_ns();
         wsum += w; wn++; MAXI(wmax, w);
         MINI(on_min, on_at - T); MAXI(on_max, on_at - T);
         lit = 1;
      }
      else
      {
         if (lit && on_at && now_ns() - on_at > lit_ns)
            gate(p, 0), lit = 0;            /* left open by a window that ran across before */
         l = sleep_until(T + a);
         MAXI(late_max, l);
         w = gate(p, 1);
         on_at = now_ns();
         wsum += w; wn++; MAXI(wmax, w);
         MINI(on_min, on_at - T); MAXI(on_max, on_at - T);
         lit = 1;
         l = sleep_until(T + e);
         MAXI(late_max, l);
         w = gate(p, 0);
         wsum += w; wn++; MAXI(wmax, w);
         MINI(lit_min, now_ns() - on_at); MAXI(lit_max, now_ns() - on_at);
         lit = 0;
      }
      frames++;
      if (now_ns() - stat_t > 5000000000LL)
      {
         printf("%s: level %d lit_us %lld, %ld frames, period %.3f ms (vblank gap %.3f..%.3f), missed %ld, late max %lld us, "
               "gate write avg %lld us max %lld us, lit from %.3f..%.3f ms, lit %.3f..%.3f ms\n",
               p->name, g_level, (long long)(lit_ns / 1000), frames, per / 1e6, dmin / 1e6, dmax / 1e6, missed, (long long)(late_max / 1000),
               wn ? (long long)(wsum / wn / 1000) : 0, (long long)(wmax / 1000),
               on_min / 1e6, on_max / 1e6, lit_min / 1e6, lit_max / 1e6);
         fflush(stdout);
         stat_t = now_ns();
         frames = missed = wn = 0;
         wsum = wmax = late_max = on_max = lit_max = dmax = 0;
         on_min = lit_min = dmin = INT64_MAX;
      }
   }
   gate(p, 1);
   return NULL;
}

static void on_sig(int s)
{
   (void)s;
   g_stop = 1;
}

static int write_node(const char *path, const char *v)
{
   int fd = open(path, O_WRONLY | O_CLOEXEC), ok;
   if (fd < 0)
      return -1;
   ok = write(fd, v, strlen(v)) == (ssize_t)strlen(v);
   close(fd);
   return ok ? 0 : -1;
}

int main(int argc, char **argv)
{
   pthread_t th[2];
   int i, started[2] = {0, 0};
   struct stat st;
   /* the settings file as last read: its writer replaces it (a new file moved over it), so the
    * inode tells two versions apart even when both were written within one second, which the
    * modification time in seconds did not (a second change of the level within a second was
    * missed, the strobe staying on the level before) */
   struct timespec mtime = { 0, 0 };
   ino_t ino = 0;
   off_t size = 0;
   struct drm_get_cap cap = { DRM_CAP_TIMESTAMP_MONOTONIC, 0 };

   if (argc > 1)
      CONF = argv[1];

   setvbuf(stdout, NULL, _IOLBF, 0);
   /* Opening card0 makes the opener DRM master whenever nobody is master. Under Android, and under
    * an app opened from the nano home, the composer is master only for the length of each commit
    * (libgammaos_drmmaster), so without the drop below every commit after this open was refused and
    * both screens froze until a reboot. A vblank wait needs no master. The two calls run at
    * real-time priority to keep that hold to microseconds, short enough for the composer's retry. */
   {
      struct sched_param rt = { 90 }, normal = { 0 };
      const int raised = sched_setscheduler(0, SCHED_FIFO, &rt) == 0;
      g_drm = open("/dev/dri/card0", O_RDWR | O_CLOEXEC);
      if (g_drm >= 0)
         ioctl(g_drm, DRM_IOCTL_DROP_MASTER, 0);   /* EINVAL when it was not master: fine */
      else
         perror("card0");
      if (raised)
         sched_setscheduler(0, SCHED_OTHER, &normal);
      if (g_drm < 0)
         return 1;
   }
   if (ioctl(g_drm, DRM_IOCTL_GET_CAP, &cap) != 0 || !cap.value)
   {
      fprintf(stderr, "vblank timestamps are not CLOCK_MONOTONIC\n");
      return 1;
   }
   signal(SIGTERM, on_sig);
   signal(SIGINT, on_sig);
   load_conf();
   if (stat(CONF, &st) == 0)
   {
      mtime = st.st_mtim;
      ino = st.st_ino;
      size = st.st_size;
   }
   {
      char lv[4];
      snprintf(lv, sizeof(lv), "%d", g_level);
      write_node(KMOD "level", lv);
   }
   if (write_node(KMOD "enable", "1"))
   {
      fprintf(stderr, "rgdds_bfi.ko not loaded or enable refused\n");
      return 1;
   }
   for (i = 0; i < 2; i++)
   {
      panel_t *p = &g_p[i];
      p->pipe = pipe_of_crtc(p->crtc);
      p->gate_fd = open(p->node, O_WRONLY | O_CLOEXEC);
      printf("%s: crtc %d pipe %d cpu %d enabled %d lit %d us offset %d us\n", p->name, p->crtc,
            p->pipe, p->cpu, p->enabled, p->lit_us, p->offset_us);
      if (p->pipe < 0 || p->gate_fd < 0)
         continue;
      started[i] = !pthread_create(&th[i], NULL, panel_main, p);
   }
   while (!g_stop)
   {
      usleep(300000);
      if (stat(CONF, &st) == 0 && (st.st_mtim.tv_sec != mtime.tv_sec || st.st_mtim.tv_nsec != mtime.tv_nsec
               || st.st_ino != ino || st.st_size != size))
      {
         mtime = st.st_mtim;
         ino = st.st_ino;
         size = st.st_size;
         load_conf();
         {
            char lv[4];
            snprintf(lv, sizeof(lv), "%d", g_level);
            write_node(KMOD "level", lv);
         }
         printf("conf: level %d | top %d lit %d offset %d | bottom %d lit %d offset %d\n",
               g_level, g_p[0].enabled, g_p[0].lit_us, g_p[0].offset_us,
               g_p[1].enabled, g_p[1].lit_us, g_p[1].offset_us);
      }
   }
   for (i = 0; i < 2; i++)
      if (started[i])
         pthread_join(th[i], NULL);
   write_node(KMOD "enable", "0");   /* restores the driver's registers */
   printf("stopped, backlights restored\n");
   return 0;
}

/* gammaos_bfid: times the OLED strobe of the Retroid Pocket Duo to each panel's refresh.
 *
 * One SCHED_FIFO thread per panel. It waits for the panel's vblank and tells rpduo_bfi.ko what
 * the next refresh shows, "1" lit or "0" dark. The panels take a brightness value 1.2 to 1.8 ms
 * after the vblank (measured on both), so a write goes out SEND_NS after the vblank: past the
 * point where this refresh took its value, and well in time for the next one. Refreshes with an
 * even number are lit, the odd ones dark. Which half is lit is kept: an OLED pixel has no drive
 * polarity for a strobe to lock onto, and a swap would be seen as a blink.
 *
 * The strobe runs at the panel's 120 Hz scan. When the display is in its 60 Hz mode the vblanks
 * come 16.7 ms apart; the thread then has the module set the panel itself to 120 Hz (nodes
 * *_fast). Until the refresh is that short the panel stays lit and steady: strobing a 60 Hz scan
 * would flash 30 times a second.
 *
 * While the home has the screens off (sys.gammaos.nano.screen_off=1) the display driver still
 * reports both panels as running; the strobe pauses then, so that their links can sleep.
 *
 * Config (argv[1], key=value, read again when it changes): level=0..3, top=0|1, bottom=0|1.
 * Every 10 s per panel, when "stats=1": refreshes, their period, the ones missed, write cost.
 * SIGTERM / SIGINT leave both panels lit and the module disabled.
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
#include <string.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <sys/system_properties.h>
#include <time.h>
#include <unistd.h>

#define KMOD "/sys/kernel/rpduo_bfi/"
#define FAST_NS 10500000LL      /* a refresh shorter than this can be strobed (95 Hz) */
#define SEND_NS 2500000LL       /* from the vblank to the write, see above */
#define TAKEN_NS 1000000LL      /* a value arriving this long after the next vblank is too late */
#define SLOW_COUNT 6            /* slow refreshes in a row before the panel is set to 120 Hz */
#define RETRY_NS 2000000000LL   /* between two tries of that */
#define TRIES 3                 /* and how many before the panel is left alone until it goes off */

typedef struct {
    const char *name;
    int pipe;                   /* index of the panel's CRTC */
    volatile int enabled;
    int gate_fd, fast_fd;
} panel_t;

static panel_t g_p[2] = { { "top", 0, 0, -1, -1 }, { "bottom", 1, 0, -1, -1 } };
static volatile int g_stop, g_level = 2, g_stats, g_asleep;
static int g_drm;

static int64_t now_ns(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000000000LL + ts.tv_nsec;
}

/* The refresh after *seq (or the next one when *seq is 0): its time, or 0 while the panel is off. */
static int64_t wait_refresh(const panel_t *p, unsigned *seq) {
    union drm_wait_vblank v;
    memset(&v, 0, sizeof(v));
    v.request.type = (*seq ? _DRM_VBLANK_ABSOLUTE : _DRM_VBLANK_RELATIVE) |
                     ((p->pipe << _DRM_VBLANK_HIGH_CRTC_SHIFT) & _DRM_VBLANK_HIGH_CRTC_MASK);
    v.request.sequence = *seq ? *seq + 1 : 1;
    if (ioctl(g_drm, DRM_IOCTL_WAIT_VBLANK, &v) != 0) {
        *seq = 0;
        return 0;
    }
    *seq = v.reply.sequence;
    return (int64_t)v.reply.tval_sec * 1000000000LL + (int64_t)v.reply.tval_usec * 1000LL;
}

static void put(int fd, int one) {
    (void)!pwrite(fd, one ? "1" : "0", 1, 0);
}

static void *panel_main(void *arg) {
    panel_t *p = arg;
    struct sched_param sp = { 90 };
    unsigned seq = 0, prev = 0;
    int64_t last = 0, tried = 0, stat_t = now_ns(), wsum = 0, wmax = 0, dsum = 0, amax = 0;
    int slow = 0, strobing = 0, tries = 0;
    long n = 0, missed = 0, late = 0;

    pthread_setschedparam(pthread_self(), SCHED_FIFO, &sp);
    while (!g_stop) {
        if (!p->enabled || !g_level || g_asleep) {
            /* lit at once; the module puts the driver's value and rate back when no gate follows */
            if (strobing) put(p->gate_fd, 1);
            last = 0; slow = 0; strobing = 0; tried = 0; tries = 0; seq = 0;
            usleep(200000);
            continue;
        }
        const int64_t t = wait_refresh(p, &seq);
        if (!t) {
            last = 0; slow = 0; strobing = 0; tried = 0; tries = 0;
            usleep(50000);
            continue;
        }
        const unsigned step = last ? seq - prev : 1;
        const int64_t d = last && step ? (t - last) / step : 0;
        last = t;
        prev = seq;
        if (step > 1) missed += step - 1;
        if (d) {
            if (d > FAST_NS) slow++;
            else { slow = 0; if (strobing && t - tried > RETRY_NS) tries = 0; }
        }
        if (slow >= SLOW_COUNT) {
            if (strobing) { put(p->gate_fd, 1); strobing = 0; }
            if (tries < TRIES && t - tried > RETRY_NS) {
                put(p->fast_fd, 1);
                tried = t;
                if (++tries == TRIES) printf("%s: stays at %.2f ms, no strobe\n", p->name, d / 1e6);
            }
            continue;
        }
        if (!d) continue;
        const struct timespec at = { (t + SEND_NS) / 1000000000LL, (t + SEND_NS) % 1000000000LL };
        while (clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &at, NULL) == EINTR && !g_stop) {}
        const int64_t a = now_ns();
        put(p->gate_fd, !((seq + 1) & 1));
        const int64_t e = now_ns();
        strobing = 1;
        n++; dsum += d; wsum += e - a;
        if (e - a > wmax) wmax = e - a;
        if (e > t + d + TAKEN_NS) late++;       /* the refresh it was meant for has begun without it */
        if (e - t > amax) amax = e - t;
        if (e - stat_t > 10000000000LL) {
            if (g_stats)
                printf("%s: %ld refreshes of %.3f ms, missed %ld, late writes %ld, write avg %lld us max %lld us, last arrival %lld us\n",
                       p->name, n, dsum / 1e6 / n, missed, late, (long long)(wsum / n / 1000), (long long)(wmax / 1000), (long long)(amax / 1000));
            stat_t = e; n = missed = late = 0; wsum = wmax = dsum = amax = 0;
        }
    }
    return NULL;
}

static int write_node(const char *path, const char *v) {
    const int fd = open(path, O_WRONLY | O_CLOEXEC);
    if (fd < 0) return -1;
    const int ok = write(fd, v, strlen(v)) == (ssize_t)strlen(v);
    close(fd);
    return ok ? 0 : -1;
}

static void load_conf(const char *path) {
    FILE *f = fopen(path, "re");
    char line[64], lv[4];
    int v;
    if (!f) return;
    while (fgets(line, sizeof(line), f)) {
        if (sscanf(line, "level=%d", &v) == 1) g_level = v < 0 ? 0 : v > 3 ? 3 : v;
        else if (sscanf(line, "top=%d", &v) == 1) g_p[0].enabled = v;
        else if (sscanf(line, "bottom=%d", &v) == 1) g_p[1].enabled = v;
        else if (sscanf(line, "stats=%d", &v) == 1) g_stats = v;
    }
    fclose(f);
    snprintf(lv, sizeof(lv), "%d", g_level);
    write_node(KMOD "level", lv);
    printf("level %d top %d bottom %d\n", g_level, g_p[0].enabled, g_p[1].enabled);
}

static int screens_off(void) {
    char v[PROP_VALUE_MAX] = "";
    __system_property_get("sys.gammaos.nano.screen_off", v);
    return v[0] == '1';
}

static void on_sig(int s) { (void)s; g_stop = 1; }

int main(int argc, char **argv) {
    struct drm_get_cap cap = { DRM_CAP_TIMESTAMP_MONOTONIC, 0 };
    struct stat st, seen;
    pthread_t th[2];
    int i;

    if (argc < 2) { fprintf(stderr, "usage: gammaos_bfid <config>\n"); return 1; }
    setvbuf(stdout, NULL, _IOLBF, 0);
    g_drm = open("/dev/dri/card0", O_RDWR | O_CLOEXEC);
    if (g_drm < 0) { perror("card0"); return 1; }
    if (ioctl(g_drm, DRM_IOCTL_GET_CAP, &cap) != 0 || !cap.value) {
        fprintf(stderr, "vblank times are not CLOCK_MONOTONIC\n");
        return 1;
    }
    /* never the master: the home and SurfaceFlinger need it */
    ioctl(g_drm, DRM_IOCTL_DROP_MASTER, 0);
    signal(SIGTERM, on_sig);
    signal(SIGINT, on_sig);
    for (i = 0; i < 2; i++) {
        char path[64];
        snprintf(path, sizeof(path), KMOD "%s", g_p[i].name);
        g_p[i].gate_fd = open(path, O_WRONLY | O_CLOEXEC);
        snprintf(path, sizeof(path), KMOD "%s_fast", g_p[i].name);
        g_p[i].fast_fd = open(path, O_WRONLY | O_CLOEXEC);
        if (g_p[i].gate_fd < 0 || g_p[i].fast_fd < 0) { fprintf(stderr, "rpduo_bfi.ko is not loaded\n"); return 1; }
    }
    memset(&seen, 0, sizeof(seen));
    if (stat(argv[1], &st) == 0) seen = st;
    load_conf(argv[1]);
    g_asleep = screens_off();
    if (write_node(KMOD "enable", "1")) { fprintf(stderr, "the module refused to start\n"); return 1; }
    for (i = 0; i < 2; i++)
        if (pthread_create(&th[i], NULL, panel_main, &g_p[i])) { write_node(KMOD "enable", "0"); return 1; }
    while (!g_stop) {
        usleep(300000);
        g_asleep = screens_off();
        /* its writer moves a new file over it: the inode tells two versions of one second apart */
        if (stat(argv[1], &st) == 0 && (st.st_ino != seen.st_ino || st.st_size != seen.st_size ||
                st.st_mtim.tv_sec != seen.st_mtim.tv_sec || st.st_mtim.tv_nsec != seen.st_mtim.tv_nsec)) {
            seen = st;
            load_conf(argv[1]);
        }
    }
    for (i = 0; i < 2; i++) pthread_join(th[i], NULL);
    write_node(KMOD "enable", "0");
    printf("stopped, both panels lit\n");
    return 0;
}

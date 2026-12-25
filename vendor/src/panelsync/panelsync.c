/*
 * panelsync - lock the RP Duo's top panel refresh to the bottom panel.
 *
 * Both panels are command-mode DSI panels whose refresh comes from each
 * DDIC's own oscillator (TE), so they free-run against each other: stock
 * top 119.44 / 59.67 Hz, bottom 119.78 / 59.90 Hz, a frame slip every 3 to
 * 4 seconds, and the bottom alone wanders several hundred ppm.
 *
 * The top DDIC (Visionox vtdr6130) frame is (clocks per line) x (lines),
 * set by register B1 on page 0x10: one group per refresh mode,
 *   <clocks per line:16> <vbp:16> <vfp:16> 00
 * group 1 = 120 Hz, group 2 = 60 Hz, group 3 unused here. One line is
 * about 4.25 us of frame time (509 ppm at 120 Hz, 254 ppm at 60 Hz).
 *
 * This daemon waits on the vblank of both CRTCs (no DRM master needed),
 * measures the top's phase against the bottom and steers the top's vfp a
 * few lines either side of the tuned centre, holding both panels on the
 * same vblank. Commands go through /dev/dsi_dcs0 (dsi_dcs.ko), or the
 * connector debugfs tx_cmd when the module is not loaded.
 *
 * The bootloader brings the panel up from its own tables at cold boot and
 * the kernel takes it over without resending the DT on-commands, so the
 * first write here is also what applies the tuned centre after boot.
 *
 * The lock is only for programs that flip both panels themselves over DRM
 * (the home, the DS and 3DS emulators). They say so with
 * sys.gammaos.nano.drm_active=1, the same property that stops SurfaceFlinger
 * from presenting. Only then is the porch steered. The rest of the time
 * (Android apps through the composer, a boot straight into Android) the
 * panel gets the centre once and no further command from here: a panel that
 * is being fed at an uneven pace should not have its frame length changed
 * under it several times a second. The price is that under SurfaceFlinger
 * the two panels drift past each other again, slowly at the tuned centre
 * (a refresh every few tens of seconds); persist.gammaos.panelsync.always=1
 * brings the lock back there.
 *
 * Each panel's refresh mode is read from its own vblank period, and the
 * porch is steered only while both run the same mode. The kernel's mode
 * switch and its switch-on sequence send B1 themselves (the device tree's
 * values), so after either the porch is taken as unknown and written again,
 * unless the device tree is seen to carry this centre already.
 *
 * Usage: panelsync [debug|trace]
 * Props: persist.gammaos.panelsync (default 1; 0 stops the loop)
 *        (The porch moves in steps of 4 lines and the line stays 534 clocks long: this
 *        panel shows its two halves in different tints on some consoles when a line has
 *        an odd number of clocks or a frame a line count that is not a multiple of 4.
 *        The panel maker's and Retroid's own tables keep to both, and so does Retroid's
 *        factory tool when it trims the porch. With steps of 4 the two panels' vblanks
 *        stay within about 150 us of each other, where single lines held 50.)
 *        persist.gammaos.panelsync.always (default 0): 1 steers whenever the
 *        panels are lit, whoever drives them (for tests)
 *        persist.gammaos.panelsync.v1 (default 0): 1 runs the daemon as it was
 *        before any of the above (/vendor/bin/panelsync_v1) in place of this
 *        one; read once at start, so it takes a restart of the service
 *        sys.gammaos.panelsync.offset_us (runtime, set by drastic-nano's panel
 *        phase lock) or persist.gammaos.panelsync.offset_us: how far the bottom's
 *        vblank trails the top's (default 0)
 *        persist.gammaos.panelsync.link_hold: keeps the display driver from switching the
 *        DSI links off between frames (0 never, 1 on a nano boot, 2 on every boot; not
 *        set: never), see link_hold_check(). sys.gammaos.panelsync.link_hold, when set,
 *        wins until the next boot: for trying it without touching the saved setting
 */
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <errno.h>
#include <dirent.h>
#include <fcntl.h>
#include <unistd.h>
#include <math.h>
#include <pthread.h>
#include <time.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <drm/drm.h>
#include <sys/system_properties.h>
#include <stdarg.h>
#include <glob.h>

#define TOP_CRTC      0
#define BOT_CRTC      1
#define TOP_TX        "/sys/kernel/debug/dri/0/DSI-1/tx_cmd"
#define DEBUGFS       "/sys/kernel/debug"
#define DRI_DEBUG     "/sys/kernel/debug/dri/0"
#define HOLD_MAX      4             /* command-mode encoders looked after */
#define HOLD_CHECK_NS 500000000LL   /* how often the driver's switch is read back */
#define HOLD_LOST     20            /* unreadable this many times in a row: mount debugfs again */

/* Centres: the stock line length, and the porch that is a multiple of 4 nearest to where the
 * console they were measured on (2026-11-02, oscillator about 125.53 MHz) runs at the bottom
 * panel's rate. Oscillators differ by a percent and more between consoles (one measured at
 * 126.79 MHz); the steering range below covers that. */
#define C120          534     /* clocks per line, 120 Hz group: stock, never changed */
#define VFP120        24      /* lines: 1920 + 20 + 24 = 1964, a multiple of 4 */
#define C60           534
#define VFP60         1984    /* lines: 1920 + 20 + 1984 = 3924, a multiple of 4 */
#define VBP           20
#define STEER_MAX     40      /* lines either side of the centre: a new phase is
                               * reached within about a second */
#define VFP_MIN       8       /* never shorter than this front porch */
#define GAIN          0.04    /* share of the phase error corrected per frame */
#define MIN_WRITE_NS  50000000LL
#define DCS_DEV       "/dev/dsi_dcs0"   /* dsi_dcs.ko: no global display lock */
#define STEP          4       /* lines per steering step: line counts stay multiples of 4 */
#define OLD_DAEMON    "/vendor/bin/panelsync_v1"

/* A vblank period counts for a refresh mode when it falls in that mode's window. The windows
 * hold the stock timing and the whole steering range (2 % at 120 Hz); what a mode switch in
 * progress or a stopped interrupt leaves between two vblanks falls outside both. */
#define P120_MIN_NS   7600000.0
#define P120_MAX_NS   9100000.0
#define P60_MIN_NS    15200000.0
#define P60_MAX_NS    18200000.0
#define DISCARD       4       /* periods thrown away after a panel came on or changed mode */
#define SETTLE        8       /* periods that must then agree before the mode is believed */
#define RETRY_NS      1000000000LL      /* between two tries to put the centre in place */
#define PROP_NS       250000000LL
#define PINNED_NS     3000000000LL      /* steering held at its limit this long: no lock to be had */
#define BACKOFF_NS    10000000000LL     /* how long the centre then stays, doubled each time */
#define BACKOFF_MAX   300000000000LL
#define OUT_RUN       60      /* refreshes in a row the two rates must look out of the porch's reach
                               * before that is believed: one late vblank timestamp is not it */
#define NOTE_SPAN_NS  60000000000LL     /* at most NOTE_MAX lines go to the kernel log in this time */
#define NOTE_MAX      20

/* The top panel's node in the live device tree (a child of the display controller's node):
 * what the kernel itself sends as B1. */
#define DT_TIMINGS    "/sys/firmware/devicetree/base/soc/*/" \
                      "qcom,mdss_dsi_vtdr6130_fhd_plus_cmd/qcom,mdss-dsi-display-timings"

static int debug;

typedef struct {
    pthread_mutex_t lock;
    int64_t t;          /* last vblank, ns (CLOCK_MONOTONIC) */
    uint32_t seq;
    int valid;
    unsigned fails;     /* waits that failed so far: a change means the vblanks stopped in between */
} vbl_t;

static vbl_t top_v = { PTHREAD_MUTEX_INITIALIZER, 0, 0, 0, 0 };

static int64_t now_ns(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000000000LL + ts.tv_nsec;
}

static int prop_int(const char *name, int def) {
    char v[PROP_VALUE_MAX] = "";
    if (__system_property_get(name, v) <= 0) return def;
    return atoi(v);
}

static int prop_enabled(void) {
    char v[PROP_VALUE_MAX] = "";
    __system_property_get("persist.gammaos.panelsync", v);
    return v[0] == 0 || strcmp(v, "0") != 0;
}

static void active_cb(void *cookie, const char *name, const char *value, uint32_t serial) {
    (void)name; (void)serial;
    /* the values SurfaceFlinger's gate takes as true */
    *(int *)cookie = !strcmp(value, "1") || !strcmp(value, "true") || !strcmp(value, "y") ||
                     !strcmp(value, "yes") || !strcmp(value, "on");
}

/* Does a DRM program hold the panels? Asked on every bottom vblank, which wakes this daemon
 * anyway: the property area is mapped memory, so the answer costs no system call, no timer
 * and no wake-up of its own, and a program that takes the panels is seen within one refresh. */
static int drm_active(void) {
    static const prop_info *pi;
    int on = 0;
    if (!pi) pi = __system_property_find("sys.gammaos.nano.drm_active");
    if (pi) __system_property_read_callback(pi, active_cb, &on);
    return on;
}

/* A line for the kernel log, where it sits between the display driver's own lines with the
 * same clock (as an init service this daemon has no terminal), and for the terminal when run
 * by hand. Only for changes of state: a handful of lines per session. */
static void note(const char *fmt, ...) {
    char line[200];
    va_list ap;
    va_start(ap, fmt);
    int n = vsnprintf(line, sizeof(line), fmt, ap);
    va_end(ap);
    if (n <= 0) return;
    if (n >= (int)sizeof(line)) n = (int)sizeof(line) - 1;
    fputs(line, stdout);
    /* A panel whose vblanks keep falling out of step would otherwise fill the kernel log with
     * the same few lines: past NOTE_MAX in a minute they are only counted, and the count is
     * given with the first line of the next minute. */
    static int64_t span_from;
    static int in_span, dropped;
    int64_t now = now_ns();
    if (!span_from || now - span_from >= NOTE_SPAN_NS) {
        if (dropped) {
            char more[80];
            int m = snprintf(more, sizeof(more), "panelsync: %d more lines not logged in the last minute\n", dropped);
            int kfd = open("/dev/kmsg", O_WRONLY | O_CLOEXEC);
            if (kfd >= 0) {
                if (write(kfd, more, (size_t)m) < 0) m = 0;
                close(kfd);
            }
        }
        span_from = now; in_span = 0; dropped = 0;
    }
    if (++in_span > NOTE_MAX) { dropped++; return; }
    int fd = open("/dev/kmsg", O_WRONLY | O_CLOEXEC);
    if (fd < 0) return;
    if (write(fd, line, (size_t)n) < 0) n = 0;
    close(fd);
}

/* One panel's vblanks, as its own clock shows them. */
typedef struct {
    int64_t t;          /* latest vblank, ns */
    uint32_t seq;
    int have;           /* t and seq are set */
    int kind;           /* what the latest periods look like: 0, 60 or 120 (Hz) */
    int run;            /* how many periods in a row looked like it */
    int64_t run_t;      /* the vblank the measured stretch starts from */
    uint32_t run_seq;
    int mode;           /* 60 or 120 once believed, 0 until then */
    double per;         /* smoothed period in that mode, ns */
    unsigned breaks;    /* how often a believed mode was lost again */
} track_t;

static void track_lose(track_t *k) {
    if (k->mode) k->breaks++;
    k->mode = 0; k->per = 0; k->kind = 0; k->run = 0;
}

/* Takes the answer of one vblank wait. A mode is believed only after DISCARD + SETTLE periods
 * in a row fell in its window: the first frames after a switch-on or a mode switch come at any
 * spacing, and the one period in between used to be taken at once as the new refresh rate.
 * Any period outside the believed mode's window, and any failed wait, takes the belief away
 * again. Returns the period just closed when it belongs to the believed mode, else 0. */
static double track_note(track_t *k, int ok, int64_t t, uint32_t seq) {
    if (!ok) { track_lose(k); k->have = 0; return 0; }
    if (!k->have) { k->t = t; k->seq = seq; k->have = 1; return 0; }
    if (seq == k->seq) return 0;        /* woken without a vblank: the CRTC is going off */
    /* by the sequence numbers, so a vblank this daemon slept through does not double the period */
    double per = (double)(t - k->t) / (double)(uint32_t)(seq - k->seq);
    int kind = per > P120_MIN_NS && per < P120_MAX_NS ? 120 :
               per > P60_MIN_NS && per < P60_MAX_NS ? 60 : 0;
    k->t = t; k->seq = seq;
    if (!kind || kind != k->kind) {
        track_lose(k);
        k->kind = kind; k->run = kind ? 1 : 0;
        return 0;
    }
    if (!k->mode) {
        k->run++;
        if (k->run == DISCARD) { k->run_t = t; k->run_seq = seq; }
        if (k->run < DISCARD + SETTLE) return 0;
        k->mode = kind;
        k->per = (double)(t - k->run_t) / (double)(uint32_t)(seq - k->run_seq);
        return 0;
    }
    k->per += (per - k->per) * 0.05;
    return per;
}

/* Does one of the kernel's own command sets (a property of the live device tree) carry B1
 * with this daemon's centre? */
static int dt_set_has_centre(const char *dir, const char *timing, const char *set) {
    static const unsigned char b1[] = {
        0xb1, C120 >> 8, C120 & 0xff, 0x00, VBP, VFP120 >> 8, VFP120 & 0xff, 0x00,
        C60 >> 8, C60 & 0xff, 0x00, VBP, VFP60 >> 8, VFP60 & 0xff, 0x00,
        0x02, 0x16, 0x00, 0x14, 0x00, 0x10, 0x00 };
    char path[384];
    unsigned char buf[4096];
    snprintf(path, sizeof(path), "%s/%s/%s", dir, timing, set);
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 0;
    ssize_t n = read(fd, buf, sizeof(buf));
    close(fd);
    return n >= (ssize_t)sizeof(b1) && memmem(buf, (size_t)n, b1, sizeof(b1)) != NULL;
}

/* The kernel sends B1 from the device tree at every switch-on and every mode switch of the top
 * panel. Where the device tree (the patched dtbo) holds this centre in both modes' sets, the
 * panel is at the centre after either and nothing has to be sent again. Anything else, a
 * stock dtbo or a node that is not where it is expected, answers 0 and the centre is written
 * after each of those events. */
static int dt_has_centre(void) {
    static const char *const timings[] = { "timing@0", "timing@1" };
    glob_t g;
    int yes = 0;
    memset(&g, 0, sizeof(g));
    if (glob(DT_TIMINGS, GLOB_NOSORT, NULL, &g) == 0 && g.gl_pathc == 1) {
        yes = 1;
        for (int i = 0; i < 2 && yes; i++)
            yes = dt_set_has_centre(g.gl_pathv[0], timings[i], "qcom,mdss-dsi-on-command") &&
                  dt_set_has_centre(g.gl_pathv[0], timings[i], "qcom,mdss-dsi-timing-switch-command");
    }
    globfree(&g);
    return yes;
}

/* One vblank wait; returns 0 and the timestamp, or -errno. */
static int wait_vblank(int fd, int crtc, int64_t *t, uint32_t *seq) {
    union drm_wait_vblank vb;
    for (;;) {
        memset(&vb, 0, sizeof(vb));
        vb.request.type = _DRM_VBLANK_RELATIVE;
        if (crtc == 1) vb.request.type |= _DRM_VBLANK_SECONDARY;
        else if (crtc > 1)
            vb.request.type |= (crtc << _DRM_VBLANK_HIGH_CRTC_SHIFT) & _DRM_VBLANK_HIGH_CRTC_MASK;
        vb.request.sequence = 1;
        if (ioctl(fd, DRM_IOCTL_WAIT_VBLANK, &vb) == 0) break;
        /* A signal (a debugger attaching) only cuts the wait short: ask again. It used to be
         * taken for "panels off" and cost a restart from the centre with a write of its own. */
        if (errno != EINTR) return -errno;
    }
    *t = (int64_t)vb.reply.tval_sec * 1000000000LL + (int64_t)vb.reply.tval_usec * 1000LL;
    *seq = vb.reply.sequence;
    return 0;
}

static void *top_thread(void *arg) {
    int fd = *(int *)arg;
    for (;;) {
        int64_t t; uint32_t s;
        int rc = wait_vblank(fd, TOP_CRTC, &t, &s);
        pthread_mutex_lock(&top_v.lock);
        if (rc == 0) { top_v.t = t; top_v.seq = s; top_v.valid = 1; }
        else { top_v.valid = 0; top_v.fails++; }
        pthread_mutex_unlock(&top_v.lock);
        if (rc) usleep(200000);
    }
    return NULL;
}

static int ensure_debugfs(void) {
    if (access(TOP_TX, W_OK) == 0) return 0;
    mount("debugfs", DEBUGFS, "debugfs", 0, NULL);
    return access(TOP_TX, W_OK);
}

/* The link hold.
 *
 * After 58 ms without a frame the display driver switches a command-mode panel's whole DSI
 * link off (link clocks, PLL, PHY, controller supply) and builds it again for the next frame
 * or command: PLL reset and relock, PHY enabled again, controller reprogrammed, retime FIFO
 * resynchronised. A program that owns the panels over DRM flips every 16.7 ms and never gets
 * there. Under SurfaceFlinger a still screen with one slowly updating layer crosses the 58 ms
 * line several times a second, and every B1 write of this daemon wakes a sleeping link for
 * one command and lets it drop again.
 *
 * Each DSI encoder has a debugfs switch for it (idle_power_collapse). Held off, the link stays
 * up between frames exactly as on the DRM path. Switching the panels off (sleep) still powers
 * everything down: the driver handles display off apart from this switch, and it turns the
 * switch back on at every display off, which is why it is read back twice a second here.
 *
 * Cost: the display controller and both DSI links stay clocked on a still Android screen
 * (they already are in the home and in every emulator). With the property at 1 a boot
 * straight into Android keeps the driver's own behaviour, and so does a console where the
 * property is not set at all.
 */
static char hold_enc[HOLD_MAX][32];     /* encoder directories of command-mode panels */
static int hold_found;
static int hold_misses;                 /* scans that found no such switch */
static int hold_ours[HOLD_MAX];         /* switched off by this daemon */
static int hold_lost;                   /* checks in a row that could not read a switch */

/* The runtime property wins while it is set, so a measurement can compare both ways without
 * changing what the user has saved, and a reboot ends the experiment by itself. */
static int hold_wanted(void) {
    int v = prop_int("sys.gammaos.panelsync.link_hold",
                     prop_int("persist.gammaos.panelsync.link_hold", 0));
    if (v >= 2) return 1;
    if (v <= 0) return 0;
    return prop_int("sys.gammaos.minimal_boot", 0) == 1;
}

/* A debugfs bool: 1, 0, or -1 when it cannot be read. */
static int flag_read(const char *path) {
    char c = 0;
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return -1;
    ssize_t n = read(fd, &c, 1);
    close(fd);
    if (n != 1) return -1;
    return c == 'Y' || c == 'y' || c == '1';
}

static int flag_write(const char *path, int on) {
    int fd = open(path, O_WRONLY | O_CLOEXEC);
    if (fd < 0) return -errno;
    int rc = write(fd, on ? "1" : "0", 1) == 1 ? 0 : -errno;
    close(fd);
    return rc;
}

/* Finds the encoders that drive a command-mode panel and have the switch. Video-mode,
 * writeback and external encoders are left alone. Returns how many were found. */
static int hold_scan(void) {
    DIR *d = opendir(DRI_DEBUG);
    if (!d) {
        mount("debugfs", DEBUGFS, "debugfs", 0, NULL);
        d = opendir(DRI_DEBUG);
        if (!d) return 0;
    }
    struct dirent *e;
    hold_found = 0;
    while ((e = readdir(d)) != NULL && hold_found < HOLD_MAX) {
        char path[160], buf[256];
        if (strncmp(e->d_name, "encoder", 7) != 0 || strlen(e->d_name) >= sizeof(hold_enc[0]))
            continue;
        snprintf(path, sizeof(path), DRI_DEBUG "/%s/idle_power_collapse", e->d_name);
        if (access(path, W_OK) != 0) continue;
        snprintf(path, sizeof(path), DRI_DEBUG "/%s/status", e->d_name);
        int fd = open(path, O_RDONLY | O_CLOEXEC);
        if (fd < 0) continue;
        ssize_t n = read(fd, buf, sizeof(buf) - 1);
        close(fd);
        if (n <= 0) continue;
        buf[n] = 0;
        if (!strstr(buf, "mode: command")) continue;
        strcpy(hold_enc[hold_found], e->d_name);
        hold_ours[hold_found] = 0;
        hold_found++;
    }
    closedir(d);
    return hold_found;
}

/* Brings the driver's switch in line with the property. Cheap enough to call from the
 * vblank loop: two small debugfs reads, and a write only when the driver changed it back. */
static void link_hold_check(void) {
    int want = hold_wanted();
    if (!hold_found) {
        /* A kernel without the switch is asked for ten seconds, then left in peace. */
        if (!want || hold_misses >= 20) return;
        if (hold_scan() == 0) {
            hold_misses++;
            return;
        }
    }
    for (int i = 0; i < hold_found; i++) {
        char path[160];
        snprintf(path, sizeof(path), DRI_DEBUG "/%s/idle_power_collapse", hold_enc[i]);
        int on = flag_read(path);
        if (on < 0) {
            /* The switch was there and now cannot be read: debugfs was taken away under
             * this daemon. The names do not change while the system is up, so mounting it
             * again is enough; what was switched off here stays on record. */
            if (++hold_lost >= HOLD_LOST) {
                mount("debugfs", DEBUGFS, "debugfs", 0, NULL);
                hold_lost = 0;
            }
            continue;
        }
        hold_lost = 0;
        if (want && on) {
            if (flag_write(path, 0) == 0) {
                if (!hold_ours[i]) note("panelsync: %s link held up between frames\n", hold_enc[i]);
                hold_ours[i] = 1;
            }
        } else if (!want && hold_ours[i]) {
            /* Only what this daemon switched off is given back. The driver may have turned it
             * on again by itself (it does when the panels go off): then nothing is owed, and
             * a switch somebody else turns off later is not this daemon's to touch. */
            if (on || flag_write(path, 1) == 0) {
                if (!on) note("panelsync: %s link idling as the driver likes again\n", hold_enc[i]);
                hold_ours[i] = 0;
            }
        }
    }
}

/* Writes page 0x10 B1: the active mode's group gets vfp centre + steer,
 * the other group its centre.
 * Through /dev/dsi_dcs0 (dsi_dcs.ko) when loaded: the display driver's
 * debugfs tx_cmd holds the SDE kms VM lock for the whole transfer (40-70 ms),
 * stalling commits on BOTH panels, so every correction cost a bottom frame.
 * The module sends the same packets under only the top display's own locks
 * (0.2 ms typical). */
static int write_b1(int mode120, int steer) {
    int v120 = VFP120 + (mode120 ? steer : 0);
    int v60  = VFP60  + (mode120 ? 0 : steer);
    const unsigned char pkt[] = {
        0x39, 0x01, 0x00, 0x00, 0x00, 0x00, 0x03, 0xf0, 0xaa, 0x10,
        0x39, 0x01, 0x00, 0x00, 0x00, 0x00, 0x16, 0xb1,
        C120 >> 8, C120 & 0xff, 0x00, VBP, v120 >> 8, v120 & 0xff, 0x00,
        C60 >> 8, C60 & 0xff, 0x00, VBP, v60 >> 8, v60 & 0xff, 0x00,
        0x02, 0x16, 0x00, 0x14, 0x00, 0x10, 0x00,
        0x39, 0x01, 0x00, 0x00, 0x00, 0x00, 0x03, 0xf0, 0xaa, 0x00 };
    int fd = open(DCS_DEV, O_WRONLY | O_CLOEXEC);
    if (fd >= 0) {
        int rc = write(fd, pkt, sizeof(pkt)) == (ssize_t)sizeof(pkt) ? 0 : -errno;
        close(fd);
        return rc;
    }
    char buf[512];
    int n = 0;
    for (size_t i = 0; i < sizeof(pkt); i++)
        n += snprintf(buf + n, sizeof(buf) - n, "%s0x%02x", i ? " " : "", pkt[i]);
    fd = open(TOP_TX, O_WRONLY | O_CLOEXEC);
    if (fd < 0) return -errno;
    int rc = write(fd, buf, (size_t)n) == n ? 0 : -errno;
    close(fd);
    return rc;
}

static int ensure_writer(void) {
    if (access(DCS_DEV, W_OK) == 0) return 0;
    return ensure_debugfs();
}

/* Puts the centre into B1 for the top panel's present mode. */
static int put_centre(int mode) {
    static int said;
    if (ensure_writer() != 0) {
        if (!said) note("panelsync: no DCS path (%s or %s)\n", DCS_DEV, TOP_TX);
        said = 1;
        return -1;
    }
    said = 0;
    static int failed;
    int rc = write_b1(mode == 120, 0);
    if (rc != 0) {
        /* said once per kind of failure: it is tried again every second */
        if (rc != failed) note("panelsync: the centre could not be written (%s)\n", strerror(-rc));
        failed = rc;
        return -1;
    }
    failed = 0;
    note("panelsync: %d Hz mode, centre applied (%s)\n", mode,
         access(DCS_DEV, W_OK) == 0 ? DCS_DEV : TOP_TX);
    return 0;
}

int main(int argc, char **argv) {
    debug = argc > 1 && strcmp(argv[1], "debug") == 0 ? 1 : argc > 1 && strcmp(argv[1], "trace") == 0 ? 2 : 0;
    setvbuf(stdout, NULL, _IOLBF, 0);

    /* The way back without a new image: with persist.gammaos.panelsync.v1=1 the daemon as it
     * was before it looked at who drives the panels runs in place of this one. Nobody can
     * look at a panel to judge the new behaviour, so all of it can be taken out again by
     * one property and a restart of the service. */
    if (prop_int("persist.gammaos.panelsync.v1", 0) == 1) {
        execv(OLD_DAEMON, argv);
        note("panelsync: persist.gammaos.panelsync.v1 is set but %s did not start (%s)\n",
             OLD_DAEMON, strerror(errno));
    }

    int fd_top = open("/dev/dri/card0", O_RDWR | O_CLOEXEC);
    int fd_bot = open("/dev/dri/card0", O_RDWR | O_CLOEXEC);
    if (fd_top < 0 || fd_bot < 0) { perror("panelsync: open card0"); return 1; }
    /* A file opened while nobody is DRM master becomes the master by itself. This one only
     * waits for vblanks, and by sitting on master it kept the display composer from ever
     * getting the panels on a boot straight into Android. */
    ioctl(fd_top, DRM_IOCTL_DROP_MASTER, 0);
    ioctl(fd_bot, DRM_IOCTL_DROP_MASTER, 0);
    pthread_t th;
    pthread_create(&th, NULL, top_thread, &fd_top);

    track_t bot, top;
    memset(&bot, 0, sizeof(bot));
    memset(&top, 0, sizeof(top));
    double p_bot = 0, p_top0 = 0;       /* smoothed bottom period, top period at steer 0 */
    int64_t last_write = 0, last_try = 0, last_prop = 0, last_report = 0, last_hold = 0;
    int64_t pinned_since = 0, backoff = BACKOFF_NS, backoff_until = 0;
    unsigned top_breaks = 0, top_fails = 0;
    /* What B1 holds: `steer` lines off the centre when `known`. Not known at the start (the
     * bootloader's table is in the panel) and after anything the kernel may have sent. */
    int steer = 0, known = 0;
    int writes = 0, state = -1, out_run = 0;
    double err_avg = 0;
    int offset_us = 0, enabled = 1, always = 0, step = STEP;
    double apart_min = 0, apart_max = 0;        /* debug: the vblanks' distance over one second */
    int apart_n = 0;
    int said_top = -1, said_bot = -1;   /* the modes named in the last "at the centre" line */
    const int dt_centre = dt_has_centre();
    note("panelsync: started, the kernel's own B1 %s\n",
         dt_centre ? "is this centre" : "is not this centre (or its device tree node was not found)");

    for (;;) {
        int64_t tb = 0; uint32_t sb = 0;
        int rc = wait_vblank(fd_bot, BOT_CRTC, &tb, &sb);
        int64_t now = now_ns();
        /* The link hold does not depend on the steering: it runs whoever drives the panels
         * and while they are dark. A wait that failed can mean the panels just went off,
         * which is when the driver turns its idle switch back on: look at once, so the hold
         * is in place before they are lit again. */
        if (rc) last_hold = 0;
        if (now - last_hold >= HOLD_CHECK_NS) {
            link_hold_check();
            last_hold = now;
        }
        if (last_prop == 0 || now - last_prop > PROP_NS) {
            enabled = prop_enabled();
            always = prop_int("persist.gammaos.panelsync.always", 0) == 1;
            step = STEP;
            offset_us = prop_int("sys.gammaos.panelsync.offset_us",
                                 prop_int("persist.gammaos.panelsync.offset_us", 0));
            last_prop = now;
        }
        int64_t tt; uint32_t st; int tv; unsigned tf;
        pthread_mutex_lock(&top_v.lock);
        tt = top_v.t; st = top_v.seq; tv = top_v.valid; tf = top_v.fails;
        pthread_mutex_unlock(&top_v.lock);
        /* A top panel whose vblanks have stopped keeps its last one on record for the three
         * seconds its wait takes to give up: that is not a vblank to steer by. */
        if (tv && rc == 0 && tb - tt > 100000000LL) tv = 0;

        /* Each panel's mode and period from its own vblanks. The bottom's period alone used
         * to decide the mode of both: with the top at 60 Hz beside a bottom at 120 Hz the
         * top's porch was driven to its shortest and left there. */
        track_note(&bot, rc == 0, tb, sb);
        if (tf != top_fails) { track_note(&top, 0, 0, 0); top_fails = tf; }
        double pt = track_note(&top, tv, tt, st);
        p_bot = bot.per;
        if (top.breaks != top_breaks) {
            /* The top panel went off and on, or to its other mode, and the kernel has sent
             * its own B1 with either (it leaves the panel on page 0x10 after a mode switch,
             * which no command of its own depends on: each of its sets selects its page).
             * A porch this daemon had moved is gone. The centre is still there only where
             * the device tree holds it too. */
            top_breaks = top.breaks;
            if (!dt_centre || steer != 0) known = 0;
            p_top0 = 0; err_avg = 0; pinned_since = 0;
        }

        /* How far the porch may go in the top's mode, and whether the two rates are within
         * its reach at all: `need` is the steer at which they are equal. Rates further apart
         * than that cannot be locked, and pushing the porch to its end does not change it. */
        double lines = 0;
        int hi = 0, lo = 0, out = 0;
        if (top.mode) {
            lines = top.mode == 120 ? (1940 + VFP120) : (1940 + VFP60);
            hi = STEER_MAX - STEER_MAX % step;
            lo = VFP_MIN - (top.mode == 120 ? VFP120 : VFP60);
            if (lo < -hi) lo = -hi;
            lo -= lo % step;
            if (top.mode == bot.mode && p_top0 > 0 && p_bot > 0) {
                double need = (p_bot / p_top0 - 1.0) * lines;
                if (need >= lo && need <= hi) out_run = 0;
                else if (out_run <= OUT_RUN) out_run++;
            } else {
                out_run = 0;
            }
        } else {
            out_run = 0;
        }
        /* Giving up the lock costs the programs that need it ten seconds or more, so it takes
         * half a second of agreeing measurements, not the one period the estimate starts from. */
        out = out_run > OUT_RUN;
        if (out && state == 3) {
            /* Found while steering: the centre for a while, longer each time it happens
             * again, so a top panel that does not follow its porch is not swung back and
             * forth every few seconds. At the centre the rates keep being measured, and the
             * lock is tried again only once they are within reach. */
            note("panelsync: bottom %.3f Hz and top %.3f Hz are further apart than the porch reaches: centre for %d s\n",
                 1e9 / p_bot, 1e9 / p_top0, (int)(backoff / 1000000000LL));
            backoff_until = now + backoff;
            if (backoff < BACKOFF_MAX) backoff *= 2;
        }

        int active = enabled && (always || drm_active());
        int lock = active && top.mode && top.mode == bot.mode && !out && now >= backoff_until;
        int state_now = !enabled ? 0 : !active ? 1 : !lock ? 2 : 3;
        if (state_now != state) {
            state = state_now;
            if (state == 0) note("panelsync: switched off by persist.gammaos.panelsync\n");
            else if (state == 1) note("panelsync: no DRM program on the panels: centre, then quiet\n");
            else if (state == 2) note("panelsync: at the centre, top %d Hz, bottom %d Hz\n", top.mode, bot.mode);
            else note("panelsync: steering the top panel, %d Hz, %d line steps\n", top.mode, step);
            said_top = top.mode; said_bot = bot.mode;
        } else if (state == 2 && top.mode && bot.mode && (top.mode != said_top || bot.mode != said_bot)) {
            /* The line above is written the moment the lock is given up, when the panel that
             * changed is not yet known again (0 Hz). Once both are, say what they settled on. */
            note("panelsync: at the centre, top %d Hz, bottom %d Hz\n", top.mode, bot.mode);
            said_top = top.mode; said_bot = bot.mode;
        }

        if (!lock) {
            /* Nobody needs the lock, or it cannot be had (the panels in different modes, one
             * of them dark or just switched). The centre goes in once, when the panel does
             * not already hold it, and then nothing is sent. Switched off by the property,
             * only a porch this daemon moved is put back. */
            if ((!known || steer != 0) && top.mode && (enabled || known) &&
                now - last_try >= RETRY_NS && now - last_write >= MIN_WRITE_NS) {
                last_try = now;
                if (put_centre(top.mode) == 0) {
                    steer = 0; known = 1; last_write = now; writes++;
                }
            }
            /* the top's own rate keeps being measured, so steering can start at once */
            if (known && steer == 0 && pt > 0) p_top0 = p_top0 > 0 ? p_top0 + (pt - p_top0) * 0.05 : top.per;
            err_avg = 0; pinned_since = 0;
        } else if (!known) {
            /* first the centre, so that every later step is counted from a porch we know */
            if (now - last_try >= RETRY_NS) {
                last_try = now;
                if (put_centre(top.mode) == 0) {
                    steer = 0; known = 1; last_write = now; writes++;
                }
            }
        } else {
            /* top period at steer 0, from the top's own vblanks */
            if (pt > 0) {
                double base = pt * lines / (lines + steer);
                /* (it starts from the tracker's mean of several periods, not from one) */
                p_top0 = p_top0 > 0 ? p_top0 + (base - p_top0) * 0.05 : top.per * lines / (lines + steer);
            }
            if (p_top0 > 0 && p_bot > 0) {
                /* how far the top's latest vblank is from where it should be against the
                 * bottom's (offset_us before it), within half a period either way */
                double e = remainder((double)(tt - tb) + offset_us * 1000.0, p_bot);
                err_avg += (e - err_avg) * 0.1;

                /* Wanted top period: the bottom's, minus a share of that error (top late ->
                 * shorter frames). Lines = (period / base - 1) x lines, in whole steps. */
                double want = p_bot - GAIN * err_avg;
                int s = step * (int)lround((want / p_top0 - 1.0) * lines / step);
                if (s > hi) s = hi;
                if (s < lo) s = lo;
                if (s != hi && s != lo) {
                    pinned_since = 0;
                    if (fabs(err_avg) < 200000.0) backoff = BACKOFF_NS;
                } else if (!pinned_since) {
                    pinned_since = now;
                } else if (now - pinned_since > PINNED_NS) {
                    /* Catching up from the far side of a frame takes half a second at the
                     * limit. Still there after three, the panels are not coming together.
                     * The porch does not stay at its shortest or longest: back to the centre
                     * for a while. */
                    note("panelsync: no lock after %d s at the steering limit (%+d lines): centre for %d s\n",
                         (int)(PINNED_NS / 1000000000LL), s, (int)(backoff / 1000000000LL));
                    backoff_until = now + backoff;
                    if (backoff < BACKOFF_MAX) backoff *= 2;
                    pinned_since = 0;
                    s = steer;
                }
                if (s != steer && now - last_write >= MIN_WRITE_NS) {
                    last_write = now;
                    if (write_b1(top.mode == 120, s) == 0) {
                        steer = s; writes++;
                        if (debug > 1) printf("write at %lld: steer %+d\n", (long long)(now / 1000), s);
                    } else {
                        known = 0;      /* refused (the panel is going off) or cut short */
                    }
                }
            }
        }

        if (debug && rc == 0 && tv && top.mode && top.mode == bot.mode) {
            /* Every refresh, not one sample a second: how far the top's vblank strayed from
             * where it is wanted against the bottom's is what a program that flips both panels
             * from one clock has to allow for. */
            double a = remainder((double)(tt - tb) + offset_us * 1000.0, p_bot);
            if (!apart_n || a < apart_min) apart_min = a;
            if (!apart_n || a > apart_max) apart_max = a;
            apart_n++;
        }
        if (debug && p_bot > 0 && p_top0 > 0 && now - last_report >= 1000000000LL)
            printf("bot %.3f Hz top0 %.3f Hz steer %+d phase %+.0f us writes %d\n",
                   1e9 / p_bot, 1e9 / p_top0, steer, err_avg / 1000.0, writes);
        if (debug && now - last_report >= 1000000000LL) {
            /* the second line: what the daemon is doing, and how far apart the panels' vblanks are */
            double apart = top.mode && top.mode == bot.mode ? remainder((double)(tt - tb), p_bot) : 0;
            printf("panelsync: %s, top %d Hz, bottom %d Hz, drm_active %d, porch %s, vblanks %+.0f us apart"
                   " (%+.0f to %+.0f off the wanted place over %d refreshes), mode lost %u/%u times, writes %d\n",
                   state == 3 ? "steering" : state == 2 ? "centre" : state == 1 ? "quiet" : "off",
                   top.mode, bot.mode, drm_active(), known ? "known" : "not known", apart / 1000.0,
                   apart_min / 1000.0, apart_max / 1000.0, apart_n, top.breaks, bot.breaks, writes);
            apart_n = 0;
            last_report = now;
        }
        /* Panels off (sleep) or mid-modeset: nothing to wait on, look again shortly. */
        if (rc && rc != -EBUSY) usleep(200000);
    }
    return 0;
}

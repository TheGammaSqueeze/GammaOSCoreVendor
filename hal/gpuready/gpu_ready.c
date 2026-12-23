/*
 * gammaos_gpu_ready: start the display allocator as early as the GPU allows
 * (vendor/etc/init/vendor.qti.hardware.display.allocator-service.rc).
 *
 *   gammaos_gpu_ready <program> [arguments]
 *
 * Waits for the GPU and display nodes, brings the Adreno GPU through its first open, then
 * becomes <program>.
 *
 * The allocator asks the GPU for its chip ID on its first buffer to pick the buffer layout
 * functions of that GPU generation. Started early, its first buffer is the nano home's, made
 * while the home opens the GPU for the first time. A query that lands inside that first open
 * gets no valid chip ID and every buffer of the boot is then sized wrongly (measured on the
 * RG DDS: SurfaceFlinger refuses them, the first app shows nothing).
 *
 * On this console init reaches post-fs before the kernel modules are in, so the wait is here,
 * in the allocator's own process, and never holds init. A missing GPU does not hold the boot
 * either: after WAIT_MS the program starts anyway. The outcome goes to the kernel log.
 */
#include <errno.h>
#include <fcntl.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>

#define WAIT_MS 5000
#define STEP_US 5000

/* The two kgsl UAPI definitions used (include/uapi/linux/msm_kgsl.h). */
struct kgsl_devinfo {
    unsigned int device_id;
    unsigned int chip_id;
    unsigned int mmu_enabled;
    unsigned long gmem_gpubaseaddr;
    unsigned int gpu_id;
    size_t gmem_sizebytes;
};
struct kgsl_device_getproperty {
    unsigned int type;
    void *value;
    size_t sizebytes;
};
#define KGSL_IOC_TYPE 0x09
#define IOCTL_KGSL_DEVICE_GETPROPERTY _IOWR(KGSL_IOC_TYPE, 0x2, struct kgsl_device_getproperty)
#define KGSL_PROP_DEVICE_INFO 0x1

static void kmsg(const char *msg) {
    int fd = open("/dev/kmsg", O_WRONLY | O_CLOEXEC);
    if (fd < 0) return;
    char line[200];
    int n = snprintf(line, sizeof line, "<6>gammaos_gpu_ready: %s\n", msg);
    if (n > 0) write(fd, line, (size_t)n < sizeof line ? (size_t)n : sizeof line - 1);
    close(fd);
}

static long long now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec * 1000LL + ts.tv_nsec / 1000000;
}

int main(int argc, char **argv) {
    char msg[160];
    const long long t0 = now_ms();
    int fd = -1;
    /* The display node only has to be there with the right access; opening it would make this
     * process its DRM master. */
    while (now_ms() - t0 < WAIT_MS) {
        if (fd < 0) fd = open("/dev/kgsl-3d0", O_RDWR | O_CLOEXEC);
        if (fd >= 0 && access("/dev/dri/card0", R_OK | W_OK) == 0) break;
        usleep(STEP_US);
    }
    const long long waited = now_ms() - t0;
    if (fd < 0) {
        snprintf(msg, sizeof msg, "no GPU node after %lld ms (%s)", waited, strerror(errno));
    } else {
        struct kgsl_devinfo info;
        memset(&info, 0, sizeof info);
        struct kgsl_device_getproperty prop = { KGSL_PROP_DEVICE_INFO, &info, sizeof info };
        if (ioctl(fd, IOCTL_KGSL_DEVICE_GETPROPERTY, &prop) == 0)
            snprintf(msg, sizeof msg, "nodes after %lld ms, GPU up after %lld ms, chip id 0x%08x",
                     waited, now_ms() - t0, info.chip_id);
        else
            snprintf(msg, sizeof msg, "device info query failed (%s) after %lld ms",
                     strerror(errno), now_ms() - t0);
        close(fd);
    }
    kmsg(msg);
    if (argc < 2) return 0;
    execv(argv[1], argv + 1);
    snprintf(msg, sizeof msg, "cannot start %s: %s", argv[1], strerror(errno));
    kmsg(msg);
    return 1;
}

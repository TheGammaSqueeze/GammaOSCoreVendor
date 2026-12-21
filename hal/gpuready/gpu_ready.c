/*
 * gammaos_gpu_ready: bring the Adreno GPU through its first open before the display allocator
 * starts (vendor/etc/init/init.gammaos-boot.rc, on post-fs).
 *
 * The allocator (libgrallocutils) asks libadreno_utils for the GPU's chip ID on its first buffer
 * to pick the buffer layout functions of that GPU generation. The allocator is started early, so
 * its first buffer is the nano home's, made while the home itself is opening the GPU for the first
 * time. When the allocator's query lands inside that first open, it gets no valid chip ID, falls
 * back to a layout API this GPU's libadreno_utils does not have, and sizes every buffer of that
 * boot wrongly: SurfaceFlinger then refuses each app buffer (validateBufferSize), the first app
 * launch after the boot shows nothing on the panels, and the home's overlay buffers end in GPU
 * page faults. Measured on the RG DDS: 8 of 10 boots; restarting the allocator after the GPU was
 * up fixed the same boot. One open and a device info query here finish the GPU's first open, so
 * the allocator always finds a GPU that answers.
 *
 * Exits 0 in every case (a missing GPU must not hold the boot); the outcome goes to the kernel log.
 */
#include <errno.h>
#include <fcntl.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>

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
    char line[160];
    int n = snprintf(line, sizeof line, "<6>gammaos_gpu_ready: %s\n", msg);
    if (n > 0) write(fd, line, (size_t)n < sizeof line ? (size_t)n : sizeof line - 1);
    close(fd);
}

static long long now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec * 1000LL + ts.tv_nsec / 1000000;
}

int main(void) {
    char msg[128];
    const long long t0 = now_ms();
    int fd = -1;
    /* The node comes with the kgsl module; post-fs runs after the modules, so this normally
     * opens at once. Wait up to 2 s in case ueventd is still making the node. */
    for (int i = 0; i < 100 && fd < 0; i++) {
        fd = open("/dev/kgsl-3d0", O_RDWR | O_CLOEXEC);
        if (fd < 0) usleep(20000);
    }
    if (fd < 0) {
        snprintf(msg, sizeof msg, "no GPU node (%s), the allocator starts anyway", strerror(errno));
        kmsg(msg);
        return 0;
    }
    struct kgsl_devinfo info;
    memset(&info, 0, sizeof info);
    struct kgsl_device_getproperty prop = { KGSL_PROP_DEVICE_INFO, &info, sizeof info };
    if (ioctl(fd, IOCTL_KGSL_DEVICE_GETPROPERTY, &prop) == 0)
        snprintf(msg, sizeof msg, "GPU up in %lld ms, chip id 0x%08x", now_ms() - t0, info.chip_id);
    else
        snprintf(msg, sizeof msg, "device info query failed (%s) after %lld ms", strerror(errno),
                 now_ms() - t0);
    kmsg(msg);
    close(fd);
    return 0;
}

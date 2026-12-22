/* vbrate <seconds>: each display pipe's refresh rate from its vblank count and timestamps over
 * the interval, and the spread of 600 consecutive vblank gaps. */
#include <drm/drm.h>
#include <fcntl.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>
static int q(int fd, int pipe, unsigned rel, unsigned *seq, double *t)
{
   union drm_wait_vblank v; memset(&v, 0, sizeof(v));
   v.request.type = _DRM_VBLANK_RELATIVE | ((pipe << _DRM_VBLANK_HIGH_CRTC_SHIFT) & _DRM_VBLANK_HIGH_CRTC_MASK);
   v.request.sequence = rel;
   if (ioctl(fd, DRM_IOCTL_WAIT_VBLANK, &v)) return -1;
   *seq = v.reply.sequence; *t = v.reply.tval_sec + v.reply.tval_usec / 1e6; return 0;
}
int main(int argc, char **argv)
{
   int secs = argc > 1 ? atoi(argv[1]) : 30, fd = open("/dev/dri/card0", O_RDWR), p, i;
   unsigned s0[2], s1[2]; double t0[2], t1[2]; int ok[2];
   if (fd < 0) { perror("card0"); return 1; }
   for (p = 0; p < 2; p++) ok[p] = !q(fd, p, 1, &s0[p], &t0[p]);
   for (p = 0; p < 2; p++) if (ok[p]) {
      double prev = t0[p], sum = 0, sq = 0, mn = 1e9, mx = 0, t; unsigned s, ps = s0[p]; int n = 0, skipped = 0;
      for (i = 0; i < 600; i++) {
         if (q(fd, p, 1, &s, &t)) break;
         if (s - ps != 1) skipped += s - ps - 1; else { double d = (t - prev) * 1e3; sum += d; sq += d * d; n++; if (d < mn) mn = d; if (d > mx) mx = d; }
         prev = t; ps = s;
      }
      printf("pipe %d: 600 gaps: mean %.4f ms, spread (sd) %.4f ms, min %.3f max %.3f, vblanks the reader slept through %d\n",
             p, sum / n, sqrt(sq / n - (sum / n) * (sum / n)), mn, mx, skipped);
   }
   sleep(secs);
   for (p = 0; p < 2; p++) if (ok[p] && !q(fd, p, 1, &s1[p], &t1[p]))
      printf("pipe %d: %u vblanks in %.4f s = %.4f Hz (period %.4f ms)\n", p, s1[p] - s0[p], t1[p] - t0[p],
             (s1[p] - s0[p]) / (t1[p] - t0[p]), (t1[p] - t0[p]) / (s1[p] - s0[p]) * 1e3);
   return 0;
}

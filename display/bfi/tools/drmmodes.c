/* drmmodes: prints each CRTC's current mode and each connector's mode list (read only). */
#include <drm/drm.h>
#include <drm/drm_mode.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>

static void pm(const char *t, const struct drm_mode_modeinfo *m)
{
   double hz = (double)m->clock * 1000.0 / ((double)m->htotal * m->vtotal);
   printf("%s %s %ux%u clock %u h %u/%u/%u/%u v %u/%u/%u/%u -> %.4f Hz (%.3f ms) flags 0x%x type 0x%x\n",
         t, m->name, m->hdisplay, m->vdisplay, m->clock, m->hsync_start, m->hsync_end, m->htotal,
         m->hskew, m->vsync_start, m->vsync_end, m->vtotal, m->vscan, hz, 1000.0 / hz, m->flags, m->type);
}

int main(void)
{
   int fd = open("/dev/dri/card0", O_RDWR | O_CLOEXEC);
   struct drm_mode_card_res r = {0};
   uint32_t crtcs[16], conns[16];
   unsigned i, k;
   if (fd < 0 || ioctl(fd, DRM_IOCTL_MODE_GETRESOURCES, &r))
      return 1;
   memset(&r, 0, sizeof(r));
   r.count_crtcs = 16; r.count_connectors = 16;
   r.crtc_id_ptr = (uintptr_t)crtcs; r.connector_id_ptr = (uintptr_t)conns;
   if (ioctl(fd, DRM_IOCTL_MODE_GETRESOURCES, &r))
      return 1;
   for (i = 0; i < r.count_crtcs && i < 16; i++)
   {
      struct drm_mode_crtc c = { .crtc_id = crtcs[i] };
      char t[64];
      if (ioctl(fd, DRM_IOCTL_MODE_GETCRTC, &c) || !c.mode_valid)
         continue;
      snprintf(t, sizeof(t), "crtc %u (pipe %u) fb %u:", crtcs[i], i, c.fb_id);
      pm(t, &c.mode);
   }
   for (i = 0; i < r.count_connectors && i < 16; i++)
   {
      struct drm_mode_get_connector g = { .connector_id = conns[i] };
      struct drm_mode_modeinfo *ms;
      struct drm_mode_get_encoder e = {0};
      if (ioctl(fd, DRM_IOCTL_MODE_GETCONNECTOR, &g) || !g.count_modes)
         continue;
      ms = calloc(g.count_modes, sizeof(*ms));
      g.modes_ptr = (uintptr_t)ms;
      g.count_props = g.count_encoders = 0;
      if (ioctl(fd, DRM_IOCTL_MODE_GETCONNECTOR, &g))
         continue;
      e.encoder_id = g.encoder_id;
      ioctl(fd, DRM_IOCTL_MODE_GETENCODER, &e);
      printf("connector %u type %u encoder %u crtc %u, %u modes\n", conns[i], g.connector_type,
            g.encoder_id, e.crtc_id, g.count_modes);
      for (k = 0; k < g.count_modes; k++)
         pm("  ", &ms[k]);
      free(ms);
   }
   return 0;
}

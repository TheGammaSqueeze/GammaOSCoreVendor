//#ifndef _GNU_SOURCE
//#define _GNU_SOURCE
//#endif
 
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <unistd.h>
#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <linux/input.h>
#include <linux/uinput.h>
#include <sys/ioctl.h>
#include <sys/time.h>
#include <pthread.h>

#include "ukey.h"


#define RXIO_NAME "Microsoft X-Box 360 pad"
#define RXIO_VID (0x045e)
#define RXIO_PID (0x028e)
#define RXIO_VER (0x0114)

static struct uinput_setup s_setup[TRIMUI_MAX_XPAD];
static const char *s_name[TRIMUI_MAX_XPAD] =
{
#if 0
	"Microsoft X-Box 360 pad",
	"Microsoft X-Box 360 pad",
	"Microsoft X-Box 360 pad",
	"Microsoft X-Box 360 pad",
#else
	"TRIMUI Player1",
	"TRIMUI Player2",
	"TRIMUI Player3",
	"TRIMUI Player4",
#endif
};
static int s_fd[TRIMUI_MAX_XPAD] = {-1, -1, -1, -1};

static void setup_abs(int fd, unsigned chan, int min, int max)
{
	if (ioctl(fd, UI_SET_ABSBIT, chan))
		perror("UI_SET_ABSBIT");

	struct uinput_abs_setup s =
	{
		.code = chan,
		.absinfo = {.minimum = min, .maximum = max},
	};

	if (ioctl(fd, UI_ABS_SETUP, &s))
		perror("UI_ABS_SETUP");
}

int trimui_setup_xpad(int index)
{
	if (index < 0 || index >= TRIMUI_MAX_XPAD)
		return -1;

	int fd = open("/dev/uinput", O_WRONLY | O_NONBLOCK);

	if (fd < 0)
	{
		perror("open /dev/uinput");
		return 1;
	}

	ioctl(fd, UI_SET_EVBIT, EV_KEY); // enable button/key handling
	ioctl(fd, UI_SET_EVBIT, EV_ABS); // enable analog absolute position handling
	// ioctl(fd, UI_SET_EVBIT, EV_FF);
	ioctl(fd, UI_SET_EVBIT, EV_SW); // enable SW for bottom DIP switch
	
	ioctl(fd, UI_SET_KEYBIT, BTN_A);
	ioctl(fd, UI_SET_KEYBIT, BTN_B);
	ioctl(fd, UI_SET_KEYBIT, BTN_X);
	ioctl(fd, UI_SET_KEYBIT, BTN_Y);

	ioctl(fd, UI_SET_KEYBIT, BTN_TL);
	ioctl(fd, UI_SET_KEYBIT, BTN_TR);
	ioctl(fd, UI_SET_KEYBIT, BTN_TL2);   /* GammaOS: L2/R2 as buttons */
	ioctl(fd, UI_SET_KEYBIT, BTN_TR2);
	ioctl(fd, UI_SET_KEYBIT, KEY_BACK);  /* GammaOS: MENU */
	ioctl(fd, UI_SET_KEYBIT, BTN_START);
	ioctl(fd, UI_SET_KEYBIT, BTN_SELECT);
	ioctl(fd, UI_SET_KEYBIT, BTN_MODE);
	ioctl(fd, UI_SET_KEYBIT, BTN_THUMBL);
	ioctl(fd, UI_SET_KEYBIT, BTN_THUMBR);

	ioctl(fd, UI_SET_SWBIT, SW_TABLET_MODE); // enable SW for bottom DIP switch

	ioctl(fd, UI_SET_KEYBIT, KEY_F1);
	ioctl(fd, UI_SET_KEYBIT, KEY_F2);
	ioctl(fd, UI_SET_KEYBIT, KEY_F3);
	ioctl(fd, UI_SET_KEYBIT, KEY_F4);

	ioctl(fd, UI_SET_KEYBIT, KEY_HOME); 


	setup_abs(fd, ABS_HAT0X, -1, 1);
	setup_abs(fd, ABS_HAT0Y, -1, 1);

	setup_abs(fd, ABS_X, -0x7FFF, 0x7FFF);
	setup_abs(fd, ABS_Y, -0x7FFF, 0x7FFF);
	setup_abs(fd, ABS_RX, -0x7FFF, 0x7FFF);
	setup_abs(fd, ABS_RY, -0x7FFF, 0x7FFF);
/* GammaOS: no trigger axes; L2/R2 are buttons and the gamepad service adds
 * ABS_BRAKE/ABS_GAS from them (persist.gammaos.gamepad.btn_axis). */	


	strcpy(s_setup[index].name, s_name[index]);
	s_setup[index].id.bustype = BUS_USB;
	s_setup[index].id.vendor = RXIO_VID;
	s_setup[index].id.product = RXIO_PID;
	s_setup[index].id.version = RXIO_VER;


#if 1 //for force feeback
    ioctl(fd, UI_SET_EVBIT, EV_FF);

	ioctl(fd, UI_SET_FFBIT, FF_RUMBLE);
	ioctl(fd, UI_SET_FFBIT, FF_GAIN);
	//ioctl(fd, UI_SET_FFBIT, FF_PERIODIC); SDL2 periodic support
	//ioctl(fd, UI_SET_FFBIT, FF_SINE);     SDL2 sine support

	ioctl(fd, UI_SET_FFBIT, FF_PERIODIC);
	ioctl(fd, UI_SET_FFBIT, FF_SQUARE);
	ioctl(fd, UI_SET_FFBIT, FF_TRIANGLE);
	ioctl(fd, UI_SET_FFBIT, FF_SINE);

	s_setup[index].ff_effects_max = 16;   //from xbox360 spec
#endif

	if (ioctl(fd, UI_DEV_SETUP, &(s_setup[index])))
	{
		perror("UI_DEV_SETUP");
		return 1;
	}

	if (ioctl(fd, UI_DEV_CREATE))
	{
		perror("UI_DEV_CREATE");
		return 1;
	}
    LOGD("register:%s\n", s_setup[index].name);
	s_fd[index] = fd;
    return 0;
}

int trimui_close_xpad(int index)
{
	if (index < 0 || index >= TRIMUI_MAX_XPAD || s_fd[index] <= 0)
		return -1;

	if (ioctl(s_fd[index], UI_DEV_DESTROY))
	{
		printf("UI_DEV_DESTROY");
		return 1;
	}

	close(s_fd[index]);
	s_fd[index] = -1;
    return 0;
}

/* GammaOS: the pad thread and the function switch thread both report on the
 * same uinput device; keep each event and its SYN_REPORT together. */
static pthread_mutex_t s_report_lock = PTHREAD_MUTEX_INITIALIZER;
static void trimui_report_event_locked(int uinput_fd, unsigned int type, unsigned int keycode, unsigned int value);

void trimui_report_event(int uinput_fd, unsigned int type, unsigned int keycode, unsigned int value)
{
	pthread_mutex_lock(&s_report_lock);
	trimui_report_event_locked(uinput_fd, type, keycode, value);
	pthread_mutex_unlock(&s_report_lock);
}

static void trimui_report_event_locked(int uinput_fd, unsigned int type, unsigned int keycode, unsigned int value)
{
	struct input_event key_event;
	int ret;

	memset(&key_event, 0, sizeof(struct input_event));

    struct timespec ts;

    clock_gettime(CLOCK_MONOTONIC, &ts);
    key_event.time.tv_sec = ts.tv_sec;
    key_event.time.tv_usec = ts.tv_nsec / 1000;
	
	key_event.type = type;
	key_event.code = keycode;
	key_event.value = value;
	ret = write(uinput_fd, &key_event, sizeof(struct input_event));
	if (ret < 0)
	{
		LOGE("%s:%d\n", __func__, __LINE__);
		return; // ret;//error process.
	}

    clock_gettime(CLOCK_MONOTONIC, &ts);
    key_event.time.tv_sec = ts.tv_sec;
    key_event.time.tv_usec = ts.tv_nsec / 1000;

	key_event.type = EV_SYN;
	key_event.code = SYN_REPORT;
	key_event.value = 0; // event status sync
	ret = write(uinput_fd, &key_event, sizeof(struct input_event));
	if (ret < 0)
	{
		LOGE("%s:%d\n", __func__, __LINE__);
		return; // ret;//error process.
	}

	// return 0;
}

void trimui_vkey(int port, int keycode, int value)
{
    LOGE("trimui_vkey[%d]:%d=%d\n", port, keycode, value);
    trimui_report_event(s_fd[port], EV_KEY, keycode, value);
}

void trimui_vaxis(int port, int axis, int value)
{
    LOGE("trimui_vaxis[%d]:%d=%d\n", port, axis, value);
	trimui_report_event(s_fd[port], EV_ABS, axis, value);
}
void trimui_vsw(int port, int sw, int value)
{
    LOGE("trimui_vsw[%d]:%d=%d\n", port, sw, value);
	trimui_report_event(s_fd[port], EV_SW, sw, value);	
}
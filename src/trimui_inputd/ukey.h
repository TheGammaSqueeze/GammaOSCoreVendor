#ifndef TRIMUI_UKEY_INCLUDE
#define TRIMUI_UKEY_INCLUDE

#if 1
#include <android/log.h>

#define TAG "trimui_inputd"
// #define LOGI(...) __android_log_print(ANDROID_LOG_INFO,TAG,__VA_ARGS__)
// #define LOGD(...) __android_log_print(ANDROID_LOG_DEBUG, TAG, __VA_ARGS__)
// #define LOGE(...) __android_log_print(ANDROID_LOG_ERROR,TAG,__VA_ARGS__)

#define LOGI(fmt...)
#define LOGD(fmt...)
#define LOGE(fmt...)
#else
#define LOGI printf
#define LOGD printf
#define LOGE printf
// #define LOGI(fmt...)
// #define LOGD(fmt...)
// #define LOGE(fmt...)
#endif

#define tprintf  LOGD

#define TRIMUI_MAX_XPAD   (4)
#define ARRAY_SIZE(x)    sizeof(x) / sizeof(x[0])


// #define TRIMUI_ENABLE_ANALOG_TRIGGER    (1)

int trimui_setup_xpad(int index);
int trimui_close_xpad(int index);
void trimui_report_event(int uinput_fd, unsigned int type, unsigned int keycode, unsigned int value);
void trimui_vkey(int port, int keycode, int value);
void trimui_vaxis(int port, int axis, int value);
void trimui_vsw(int port, int sw, int value);

#endif //TRIMUI_UKEY_INCLUDE
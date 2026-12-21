// GammaOS lights HAL for the Anbernic RG DDS (android.hardware.light, AIDL version 2).
//
// The console has two status LEDs. The stock Qualcomm HAL treated them as one RGB light for
// every light type: the red and green nodes are the bottom LED, the node named blue is the top
// LED (orange, a GPIO, on or off), so any request (the battery light, a notification, even a
// program setting the screen brightness through BACKLIGHT) rewrote both LEDs at once.
//
// This HAL describes the hardware as it is used:
//   battery light  the top LED, the charger LED. Android's battery light (Settings, Battery
//                  light) decides when it is on: charging, full, low. Any colour other than
//                  black lights it; a timed flash blinks it with the LED's own timer trigger.
//   bottom LED     not offered: it is the power LED, run by /vendor/bin/gammaos_led.sh
//                  (on with the screen, red on a low battery), and nothing here ever writes it.
//   no BACKLIGHT   the panels' brightness goes through the composer and their backlight nodes.

#include <aidl/android/hardware/light/BnLights.h>
#include <android/binder_manager.h>
#include <android/binder_process.h>
#include <android/log.h>

#include <fcntl.h>
#include <unistd.h>

#include <mutex>
#include <string>
#include <vector>

#define TAG "gammaos.lights"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, TAG, __VA_ARGS__)
#define LOGW(...) __android_log_print(ANDROID_LOG_WARN, TAG, __VA_ARGS__)

using aidl::android::hardware::light::BnLights;
using aidl::android::hardware::light::FlashMode;
using aidl::android::hardware::light::HwLight;
using aidl::android::hardware::light::HwLightState;
using aidl::android::hardware::light::LightType;

namespace {

constexpr const char* kChargerLed = "/sys/class/leds/blue";
constexpr int kBatteryId = 0;

bool writeNode(const std::string& path, const std::string& value) {
    const int fd = open(path.c_str(), O_WRONLY | O_CLOEXEC);
    if (fd < 0) return false;
    const bool ok = write(fd, value.data(), value.size()) == (ssize_t)value.size();
    close(fd);
    return ok;
}

class ChargerLight : public BnLights {
  public:
    ndk::ScopedAStatus setLightState(int32_t id, const HwLightState& state) override {
        if (id != kBatteryId) return ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
        const bool lit = (state.color & 0x00ffffff) != 0;
        const bool blink = lit && state.flashMode == FlashMode::TIMED && state.flashOnMs > 0 &&
                           state.flashOffMs > 0;
        std::lock_guard<std::mutex> lock(mLock);
        if (lit == mLit && blink == mBlink &&
            (!blink || (state.flashOnMs == mOnMs && state.flashOffMs == mOffMs)))
            return ndk::ScopedAStatus::ok();   // nothing changes: no write, no flicker
        const std::string led = kChargerLed;
        bool blinking = false;
        if (blink && writeNode(led + "/trigger", "timer")) {
            // the timer trigger creates its delay nodes as it is selected
            blinking = writeNode(led + "/delay_on", std::to_string(state.flashOnMs)) &&
                       writeNode(led + "/delay_off", std::to_string(state.flashOffMs));
        }
        if (!blinking) {
            writeNode(led + "/trigger", "none");
            if (!writeNode(led + "/brightness", lit ? "1" : "0"))
                LOGW("charger LED: brightness not written");
        }
        mLit = lit;
        mBlink = blinking;
        mOnMs = state.flashOnMs;
        mOffMs = state.flashOffMs;
        LOGI("charger LED %s", !lit ? "off" : blinking ? "blinking" : "on");
        return ndk::ScopedAStatus::ok();
    }

    ndk::ScopedAStatus getLights(std::vector<HwLight>* lights) override {
        HwLight battery;
        battery.id = kBatteryId;
        battery.ordinal = 0;
        battery.type = LightType::BATTERY;
        lights->assign(1, battery);
        return ndk::ScopedAStatus::ok();
    }

  private:
    std::mutex mLock;
    bool mLit = false;
    bool mBlink = false;
    int32_t mOnMs = 0;
    int32_t mOffMs = 0;
};

}  // namespace

int main() {
    ABinderProcess_setThreadPoolMaxThreadCount(0);
    auto light = ndk::SharedRefBase::make<ChargerLight>();
    const std::string instance = std::string(ChargerLight::descriptor) + "/default";
    if (AServiceManager_addService(light->asBinder().get(), instance.c_str()) != STATUS_OK) {
        LOGW("could not register %s", instance.c_str());
        return 1;
    }
    LOGI("%s registered", instance.c_str());
    ABinderProcess_joinThreadPool();
    return 1;   // joinThreadPool does not return
}

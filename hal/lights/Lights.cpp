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
//                  The Battery LED switch (persist.gammaos.led_mode, off) keeps it dark: the
//                  request is remembered and applied as soon as the switch is on again.
//   bottom LED     not offered: it is the power LED, run by /vendor/bin/gammaos_led.sh
//                  (on with the screen, red on a low battery), and nothing here ever writes it.
//   no BACKLIGHT   the panels' brightness goes through the composer and their backlight nodes.

#include <aidl/android/hardware/light/BnLights.h>
#include <android/binder_manager.h>
#include <android/binder_process.h>
#include <android/log.h>

#include <fcntl.h>
#include <string.h>
#include <sys/system_properties.h>
#include <unistd.h>

#include <mutex>
#include <string>
#include <thread>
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
constexpr const char* kModeProp = "persist.gammaos.led_mode";
constexpr int kBatteryId = 0;

bool writeNode(const std::string& path, const std::string& value) {
    const int fd = open(path.c_str(), O_WRONLY | O_CLOEXEC);
    if (fd < 0) return false;
    const bool ok = write(fd, value.data(), value.size()) == (ssize_t)value.size();
    close(fd);
    return ok;
}

// The Battery LED switch: off, false and 0 are off; anything else, unset included, is on.
bool ledAllowed() {
    char value[PROP_VALUE_MAX] = {};
    __system_property_get(kModeProp, value);
    return strcmp(value, "off") != 0 && strcmp(value, "false") != 0 && strcmp(value, "0") != 0;
}

class ChargerLight : public BnLights {
  public:
    ndk::ScopedAStatus setLightState(int32_t id, const HwLightState& state) override {
        if (id != kBatteryId) return ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
        Look look;
        look.lit = (state.color & 0x00ffffff) != 0;
        look.blink = look.lit && state.flashMode == FlashMode::TIMED && state.flashOnMs > 0 &&
                     state.flashOffMs > 0;
        if (look.blink) {
            look.onMs = state.flashOnMs;
            look.offMs = state.flashOffMs;
        }
        std::lock_guard<std::mutex> lock(mLock);
        mWanted = look;
        applyLocked();
        return ndk::ScopedAStatus::ok();
    }

    // The switch changed: what Android asked for last is shown, or hidden, at once.
    void switchChanged() {
        std::lock_guard<std::mutex> lock(mLock);
        applyLocked();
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
    struct Look {
        bool lit = false;
        bool blink = false;
        int32_t onMs = 0;
        int32_t offMs = 0;
        bool operator==(const Look& o) const {
            return lit == o.lit && blink == o.blink && onMs == o.onMs && offMs == o.offMs;
        }
    };

    void applyLocked() {
        const Look look = ledAllowed() ? mWanted : Look();
        if (look == mShown) return;   // nothing changes: no write, no flicker
        const std::string led = kChargerLed;
        bool blinking = false;
        if (look.blink && writeNode(led + "/trigger", "timer")) {
            // the timer trigger creates its delay nodes as it is selected
            blinking = writeNode(led + "/delay_on", std::to_string(look.onMs)) &&
                       writeNode(led + "/delay_off", std::to_string(look.offMs));
        }
        if (!blinking) {
            writeNode(led + "/trigger", "none");
            if (!writeNode(led + "/brightness", look.lit ? "1" : "0"))
                LOGW("charger LED: brightness not written");
        }
        mShown = look;
        LOGI("charger LED %s", !look.lit ? "off" : blinking ? "blinking" : "on");
    }

    std::mutex mLock;
    Look mWanted;   // what Android asked for last
    Look mShown;    // what the LED was set to last
};

// Blocks on the switch's property, so a change shows at once and nothing polls. build.prop
// sets the property, so it exists by the time this runs; should it not, any property change
// wakes the wait and the lookup is tried again.
void watchSwitch(ChargerLight* light) {
    const prop_info* info = nullptr;
    uint32_t any = 0;
    while ((info = __system_property_find(kModeProp)) == nullptr)
        __system_property_wait(nullptr, any, &any, nullptr);
    uint32_t serial = 0;
    for (;;) {
        if (!__system_property_wait(info, serial, &serial, nullptr)) continue;
        light->switchChanged();
    }
}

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
    std::thread(watchSwitch, light.get()).detach();   // the light lives as long as the process
    ABinderProcess_joinThreadPool();
    return 1;   // joinThreadPool does not return
}

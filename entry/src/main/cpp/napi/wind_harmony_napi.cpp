#include "wind_harmony.h"
#include <napi/native_api.h>

static napi_value Version(napi_env env, napi_callback_info info) {
    (void)info;
    napi_value result = nullptr;
    napi_create_string_utf8(env, wind_harmony_version(), NAPI_AUTO_LENGTH, &result);
    return result;
}

static napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor desc[] = {
        {"version", nullptr, Version, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
    return exports;
}

EXTERN_C_START
static napi_module windHarmonyModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "wind_harmony_napi",
    .nm_priv = nullptr,
    .reserved = {0},
};

extern "C" __attribute__((constructor)) void RegisterWindHarmonyModule(void) {
    napi_module_register(&windHarmonyModule);
}
EXTERN_C_END

#include "wind_harmony.h"
#include <hilog/log.h>
#include <napi/native_api.h>

#include <cstdlib>
#include <cstring>
#include <string>

namespace {

struct CoreHolder {
    void *core = nullptr;
    napi_threadsafe_function tsfn = nullptr;
};

std::string TakeCString(char *p) {
    if (p == nullptr) {
        return "{\"error\":\"null result\"}";
    }
    std::string s(p);
    wind_harmony_free_string(p);
    return s;
}

bool ReadString(napi_env env, const napi_value *argv, size_t index, std::string &out) {
    size_t len = 0;
    if (napi_get_value_string_utf8(env, argv[index], nullptr, 0, &len) != napi_ok) {
        return false;
    }
    out.resize(len + 1);
    size_t copied = 0;
    if (napi_get_value_string_utf8(env, argv[index], &out[0], len + 1, &copied) != napi_ok) {
        return false;
    }
    out.resize(copied);
    return true;
}

bool ReadU32(napi_env env, const napi_value *argv, size_t index, uint32_t &out) {
    int64_t v = 0;
    if (napi_get_value_int64(env, argv[index], &v) != napi_ok || v < 0) {
        return false;
    }
    out = static_cast<uint32_t>(v);
    return true;
}

napi_value ReturnString(napi_env env, const std::string &s) {
    napi_value result = nullptr;
    napi_create_string_utf8(env, s.c_str(), s.size(), &result);
    return result;
}

napi_value ReturnUndefined(napi_env env) {
    napi_value result = nullptr;
    napi_get_undefined(env, &result);
    return result;
}

CoreHolder *UnwrapHolder(napi_env env, const napi_value *argv, size_t index = 0) {
    CoreHolder *holder = nullptr;
    if (napi_unwrap(env, argv[index], reinterpret_cast<void **>(&holder)) != napi_ok) {
        return nullptr;
    }
    return holder;
}

// 核心 Rust 诊断日志经此 TSFN 送到 ArkTS console.warn（已验证稳定进入 hilog JSAPP 通道）。
// NDK OH_LOG_Print 在本输入法扩展进程不进入 hilog buffer，故保留 OH_LOG_Print 作对照并加此路径。
napi_threadsafe_function g_diagTsfn = nullptr;

napi_value DiagNoop(napi_env env, napi_callback_info info) {
    (void)info;
    napi_value v = nullptr;
    napi_get_undefined(env, &v);
    return v;
}

void DiagCallJs(napi_env env, napi_value js_callback, void *context, void *data) {
    (void)js_callback;
    (void)context;
    char *msg = static_cast<char *>(data);
    if (msg == nullptr) {
        return;
    }
    if (env != nullptr) {
        napi_value global = nullptr, console = nullptr, warn = nullptr, arg = nullptr;
        if (napi_get_global(env, &global) == napi_ok &&
            napi_get_named_property(env, global, "console", &console) == napi_ok &&
            napi_get_named_property(env, console, "warn", &warn) == napi_ok &&
            napi_create_string_utf8(env, msg, NAPI_AUTO_LENGTH, &arg) == napi_ok) {
            napi_value ignored = nullptr;
            napi_call_function(env, console, warn, 1, &arg, &ignored);
        }
    }
    free(msg);
}

void CallJsEvent(napi_env env, napi_value js_callback, void *context, void *data) {
    (void)context;
    char *json = static_cast<char *>(data);
    if (json == nullptr) {
        return;
    }
    if (env != nullptr && js_callback != nullptr) {
        napi_value arg = nullptr;
        if (napi_create_string_utf8(env, json, NAPI_AUTO_LENGTH, &arg) == napi_ok) {
            napi_value recv = nullptr;
            napi_get_undefined(env, &recv);
            napi_value ignored = nullptr;
            napi_call_function(env, recv, js_callback, 1, &arg, &ignored);
        }
    }
    free(json);
}

void OnCoreEvent(const char *event_json, void *user_data) {
    auto *tsfn = static_cast<napi_threadsafe_function>(user_data);
    if (tsfn == nullptr || event_json == nullptr) {
        return;
    }
    char *copy = strdup(event_json);
    if (copy == nullptr) {
        return;
    }
    if (napi_call_threadsafe_function(tsfn, copy, napi_tsfn_nonblocking) != napi_ok) {
        free(copy);
    }
}

void FinalizeCore(napi_env env, void *finalize_data, void *finalize_hint) {
    (void)finalize_hint;
    auto *holder = static_cast<CoreHolder *>(finalize_data);
    if (holder == nullptr) {
        return;
    }
    if (holder->core != nullptr) {
        wind_harmony_destroy(holder->core);
        holder->core = nullptr;
    }
    if (holder->tsfn != nullptr) {
        napi_release_threadsafe_function(holder->tsfn, napi_tsfn_release);
        holder->tsfn = nullptr;
    }
    if (g_diagTsfn != nullptr) {
        napi_release_threadsafe_function(g_diagTsfn, napi_tsfn_release);
        g_diagTsfn = nullptr;
    }
    delete holder;
    (void)env;
}

napi_value Version(napi_env env, napi_callback_info info) {
    (void)info;
    const char *v = wind_harmony_version();
    return ReturnString(env, v == nullptr ? std::string() : std::string(v, std::strlen(v)));
}

napi_value CreateCore(napi_env env, napi_callback_info info) {
    if (g_diagTsfn == nullptr) {
        napi_value noop = nullptr, resource = nullptr;
        if (napi_create_function(env, "wind_rust_diag_noop", NAPI_AUTO_LENGTH,
                                 DiagNoop, nullptr, &noop) == napi_ok &&
            napi_create_string_utf8(env, "wind_rust_diag", NAPI_AUTO_LENGTH,
                                    &resource) == napi_ok) {
            napi_create_threadsafe_function(env, noop, nullptr, resource, 0, 1, nullptr,
                                            nullptr, nullptr, DiagCallJs, &g_diagTsfn);
        }
    }
    size_t argc = 5;
    napi_value argv[5] = {};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 4) {
        return ReturnString(env, "{\"error\":\"createCore requires 4 string args\"}");
    }
    std::string data_dir, user_root, local_root, schema;
    if (!ReadString(env, argv, 0, data_dir) || !ReadString(env, argv, 1, user_root) ||
        !ReadString(env, argv, 2, local_root) || !ReadString(env, argv, 3, schema)) {
        return ReturnString(env, "{\"error\":\"invalid path arguments\"}");
    }
    auto *holder = new CoreHolder();
    if (argc >= 5) {
        napi_valuetype type = napi_undefined;
        if (napi_typeof(env, argv[4], &type) == napi_ok && type == napi_function) {
            napi_value resource_name = nullptr;
            if (napi_create_string_utf8(env, "wind_harmony_core", NAPI_AUTO_LENGTH,
                                        &resource_name) != napi_ok ||
                resource_name == nullptr) {
                delete holder;
                return ReturnString(env, "{\"error\":\"create resource name failed\"}");
            }
            // OHOS 的 napi_create_threadsafe_function 要求 async_resource_name 为有效 string，
            // 传 nullptr 会直接返回 napi_invalid_arg，导致核心无法创建。
            napi_status tsfn_status = napi_create_threadsafe_function(
                env, argv[4], nullptr, resource_name, 0, 1, nullptr, nullptr, nullptr,
                CallJsEvent, &holder->tsfn);
            if (tsfn_status != napi_ok) {
                delete holder;
                return ReturnString(env,
                    "{\"error\":\"create threadsafe function failed\",\"status\":" +
                    std::to_string(static_cast<int>(tsfn_status)) + "}");
            }
        }
    }
    // 泵线程回调发生在非主线程，必须经 TSFN 切回 ArkTS 线程。
    holder->core = wind_harmony_create(data_dir.c_str(), user_root.c_str(), local_root.c_str(),
                                       schema.c_str(), OnCoreEvent,
                                       holder->tsfn != nullptr ? static_cast<void *>(holder->tsfn) : nullptr);
    if (holder->core == nullptr) {
        FinalizeCore(env, holder, nullptr);
        return ReturnString(env, "{\"error\":\"wind_harmony_create failed\"}");
    }
    napi_value wrapped = nullptr;
    if (napi_create_object(env, &wrapped) != napi_ok ||
        napi_wrap(env, wrapped, holder, FinalizeCore, nullptr, nullptr) != napi_ok) {
        FinalizeCore(env, holder, nullptr);
        return ReturnString(env, "{\"error\":\"napi_wrap failed\"}");
    }
    return wrapped;
}

napi_value KeyDown(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value argv[3] = {};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 3) {
        return ReturnString(env, "{\"error\":\"keyDown(core, vk, modifiers)\"}");
    }
    auto *holder = UnwrapHolder(env, argv);
    uint32_t vk = 0, modifiers = 0;
    if (holder == nullptr || !ReadU32(env, argv, 1, vk) || !ReadU32(env, argv, 2, modifiers)) {
        return ReturnString(env, "{\"error\":\"invalid keyDown arguments\"}");
    }
    return ReturnString(env, TakeCString(wind_harmony_key_down(holder->core, vk, modifiers)));
}

napi_value Press(napi_env env, napi_callback_info info) {
    size_t argc = 5;
    napi_value argv[5] = {};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 5) {
        return ReturnString(env, "{\"error\":\"press(core, kind, ch, shifted, source)\"}");
    }
    auto *holder = UnwrapHolder(env, argv);
    uint32_t kind = 0, ch = 0, source = 0;
    uint32_t shifted = 0;
    if (holder == nullptr || !ReadU32(env, argv, 1, kind) || !ReadU32(env, argv, 2, ch) ||
        !ReadU32(env, argv, 3, shifted) || !ReadU32(env, argv, 4, source)) {
        return ReturnString(env, "{\"error\":\"invalid press arguments\"}");
    }
    return ReturnString(env, TakeCString(
        wind_harmony_press(holder->core, kind, ch, static_cast<uint8_t>(shifted), source)));
}

napi_value SetPrecedingText(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value argv[2] = {};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 2) {
        return ReturnUndefined(env);
    }
    auto *holder = UnwrapHolder(env, argv);
    std::string text;
    if (holder != nullptr && ReadString(env, argv, 1, text)) {
        wind_harmony_set_preceding_text(holder->core, text.c_str());
    }
    return ReturnUndefined(env);
}

napi_value FocusGained(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) == napi_ok && argc >= 1) {
        if (auto *holder = UnwrapHolder(env, argv)) {
            wind_harmony_focus_gained(holder->core);
        }
    }
    return ReturnUndefined(env);
}

napi_value FocusLost(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) == napi_ok && argc >= 1) {
        if (auto *holder = UnwrapHolder(env, argv)) {
            wind_harmony_focus_lost(holder->core);
        }
    }
    return ReturnUndefined(env);
}

napi_value Candidates(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value argv[3] = {};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 3) {
        return ReturnString(env, "{\"error\":\"candidates(core, offset, limit)\"}");
    }
    auto *holder = UnwrapHolder(env, argv);
    uint32_t offset = 0, limit = 0;
    if (holder == nullptr || !ReadU32(env, argv, 1, offset) || !ReadU32(env, argv, 2, limit)) {
        return ReturnString(env, "{\"error\":\"invalid candidates arguments\"}");
    }
    return ReturnString(env, TakeCString(wind_harmony_candidates(holder->core, offset, limit)));
}

napi_value SelectCandidate(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value argv[2] = {};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 2) {
        return ReturnString(env, "{\"error\":\"selectCandidate(core, index)\"}");
    }
    auto *holder = UnwrapHolder(env, argv);
    uint32_t index = 0;
    if (holder == nullptr || !ReadU32(env, argv, 1, index)) {
        return ReturnString(env, "{\"error\":\"invalid selectCandidate arguments\"}");
    }
    return ReturnString(env, TakeCString(wind_harmony_select_candidate(holder->core, index)));
}

napi_value RunCommand(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value argv[2] = {};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 2) {
        return ReturnString(env, "{\"error\":\"runCommand(core, command)\"}");
    }
    auto *holder = UnwrapHolder(env, argv);
    std::string cmd;
    if (holder == nullptr || !ReadString(env, argv, 1, cmd)) {
        return ReturnString(env, "{\"error\":\"invalid runCommand arguments\"}");
    }
    return ReturnString(env, TakeCString(wind_harmony_run_command(holder->core, cmd.c_str())));
}

napi_value ConfigSnapshot(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        return ReturnString(env, "{\"error\":\"configSnapshot(core)\"}");
    }
    auto *holder = UnwrapHolder(env, argv);
    if (holder == nullptr) {
        return ReturnString(env, "{\"error\":\"invalid core handle\"}");
    }
    return ReturnString(env, TakeCString(wind_harmony_config_snapshot(holder->core)));
}

napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor desc[] = {
        {"version", nullptr, Version, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"createCore", nullptr, CreateCore, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"keyDown", nullptr, KeyDown, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"press", nullptr, Press, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setPrecedingText", nullptr, SetPrecedingText, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"focusGained", nullptr, FocusGained, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"focusLost", nullptr, FocusLost, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"candidates", nullptr, Candidates, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"selectCandidate", nullptr, SelectCandidate, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"runCommand", nullptr, RunCommand, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"configSnapshot", nullptr, ConfigSnapshot, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
    return exports;
}

}  // namespace

// 核心 Rust crate 的 tracing 事件经此桥打到 OHOS hilog（tag WindRust），
// 便于真机定位 flypy-cfg-reload 后台线程崩溃前的最后阶段。
extern "C" void wind_rust_hilog(int level, const char *tag, const char *msg) {
    if (msg == nullptr) {
        return;
    }
    const char *t = tag != nullptr ? tag : "WindRust";
    OH_LOG_Print(LOG_APP, static_cast<LogLevel>(level), 0xA03D00, t, "%{public}s", msg);
    napi_threadsafe_function fn = g_diagTsfn;
    if (fn != nullptr) {
        std::string line = "[FlyPY][WindRust] ";
        line += msg;
        char *copy = strdup(line.c_str());
        if (copy != nullptr &&
            napi_call_threadsafe_function(fn, copy, napi_tsfn_nonblocking) != napi_ok) {
            free(copy);
        }
    }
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

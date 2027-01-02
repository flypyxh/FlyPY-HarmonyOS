#ifndef WIND_HARMONY_H
#define WIND_HARMONY_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef void (*WindHarmonyEventCallback)(const char *event_json, void *user_data);

const char *wind_harmony_version(void);
void wind_harmony_free_string(char *ptr);
void *wind_harmony_create(const char *data_dir, const char *user_root, const char *local_root,
                          const char *fallback_schema, WindHarmonyEventCallback cb, void *user_data);
void wind_harmony_destroy(void *handle);
char *wind_harmony_key_down(void *handle, uint32_t vk, uint32_t modifiers);
char *wind_harmony_press(void *handle, uint32_t kind, uint32_t ch, uint8_t shifted, uint32_t source);
void wind_harmony_set_preceding_text(void *handle, const char *text);
void wind_harmony_focus_gained(void *handle);
void wind_harmony_focus_lost(void *handle);
char *wind_harmony_candidates(void *handle, uint32_t offset, uint32_t limit);
char *wind_harmony_select_candidate(void *handle, uint32_t index);
char *wind_harmony_run_command(void *handle, const char *command);
char *wind_harmony_config_snapshot(void *handle);
/** 设置清单解析用：TOML 文本 → JSON 文本，失败返回 {"error": ...} */
char *wind_harmony_toml_to_json(const char *toml_text);

#ifdef __cplusplus
}
#endif
#endif

//! 鸿蒙绑定层：把 `wind_mobile::MobileCore` 投影成 C ABI（JSON 进出）。
//!
//! 与 Android 的 `rust/wind-android` 同构，只做三件事：
//! 1. **类型投影**：核心 Rust 类型 → JSON 字符串（跨 C ABI / Node-API 的稳定形状）
//! 2. **事件回调**：`MobileEventSink` → `extern "C"` 回调（泵线程调用，宿主须 post 到 UI 线程）
//! 3. **产物形态**：`cdylib` 供 ArkTS Node-API 加载
//!
//! 输入法的实际行为全在 `wind-mobile`；这里不放任何输入逻辑。
//! 首版不含同步（基础访问模式禁网络/剪贴板），同步留后续完整体验模式阶段。

use std::ffi::{CStr, CString, c_char, c_void};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::path::Path;
use std::sync::Arc;

use serde::Serialize;
use wind_mobile::config_api::ConfigValue;
use wind_mobile::{
    CandidateFrame, CandidateWindow as CoreCandidateWindow, EditOp as CoreEditOp, InputStatus as CoreStatus,
    KeyOutcome, KeySource, MobileCommand, MobileCore, MobileEventSink, PressKey,
    TextSegment as CoreTextSegment,
};

mod toml_text;

// ---------------------------------------------------------------------------
// 投影类型（字段语义与 WindInputAndroid/rust/wind-android 一致）
// ---------------------------------------------------------------------------

/// 一次编辑操作。`kind`: 0=Commit 1=SetComposition 2=DeleteBackward 3=ReplaceBackward 4=MoveCursor
#[derive(Debug, Serialize)]
pub struct EditOp {
    pub kind: u8,
    pub text: String,
    pub count: u32,
    pub delta: i32,
}

impl From<CoreEditOp> for EditOp {
    fn from(op: CoreEditOp) -> Self {
        match op {
            CoreEditOp::Commit(text) => Self { kind: 0, text, count: 0, delta: 0 },
            CoreEditOp::SetComposition { text, caret } => Self {
                kind: 1,
                text,
                count: caret as u32,
                delta: 0,
            },
            CoreEditOp::DeleteBackward { count } => Self {
                kind: 2,
                text: String::new(),
                count: count as u32,
                delta: 0,
            },
            CoreEditOp::ReplaceBackward { count, text } => Self {
                kind: 3,
                text,
                count: count as u32,
                delta: 0,
            },
            CoreEditOp::MoveCursor { delta } => Self {
                kind: 4,
                text: String::new(),
                count: 0,
                delta,
            },
        }
    }
}

/// 按键 / 选词的同步结果。`consumed=false` 时宿主执行默认行为。
#[derive(Debug, Default, Serialize)]
pub struct KeyResult {
    pub consumed: bool,
    pub ops: Vec<EditOp>,
    pub mode_changed: bool,
}

impl From<KeyOutcome> for KeyResult {
    fn from(o: KeyOutcome) -> Self {
        Self {
            consumed: o.consumed,
            ops: o.ops.into_iter().map(EditOp::from).collect(),
            mode_changed: o.mode_changed,
        }
    }
}

/// 候选帧：编码栏与候选栏一次渲染所需数据（候选文本另行拉取）。
#[derive(Debug, Serialize)]
pub struct CandidateUpdate {
    pub preedit: String,
    pub preedit_caret: u32,
    pub mode_label: String,
    pub composing: bool,
    pub has_candidates: bool,
    pub selected: u32,
    pub page: u32,
    pub total_pages: u32,
}

impl From<CandidateFrame> for CandidateUpdate {
    fn from(f: CandidateFrame) -> Self {
        Self {
            preedit: f.preedit,
            preedit_caret: f.preedit_caret as u32,
            mode_label: f.mode_label,
            composing: f.composing,
            has_candidates: f.has_candidates,
            selected: f.selected as u32,
            page: f.page as u32,
            total_pages: f.total_pages as u32,
        }
    }
}

/// 引擎模式真值。
#[derive(Debug, Serialize)]
pub struct InputStatus {
    pub chinese_mode: bool,
    pub latin_input: bool,
    pub icon_label: String,
    pub full_width: bool,
    pub chinese_punct: bool,
    pub s2t_enabled: bool,
    pub s2t_shown: bool,
}

impl From<CoreStatus> for InputStatus {
    fn from(s: CoreStatus) -> Self {
        Self {
            chinese_mode: s.chinese_mode,
            latin_input: s.latin_input,
            icon_label: s.icon_label,
            full_width: s.full_width,
            chinese_punct: s.chinese_punct,
            s2t_enabled: s.s2t_enabled,
            s2t_shown: s.s2t_shown,
        }
    }
}

#[derive(Debug, Serialize)]
pub struct TextSegment {
    pub text: String,
    pub role: Option<String>,
}

impl From<CoreTextSegment> for TextSegment {
    fn from(s: CoreTextSegment) -> Self {
        Self { text: s.text, role: s.role }
    }
}

/// 候选窗口。候选文本与 `comments` / `text_segments` 一一对应。
#[derive(Debug, Serialize)]
pub struct CandidateWindow {
    pub items: Vec<String>,
    pub offset: u32,
    pub total: u32,
    pub selected: u32,
    pub comments: Vec<String>,
    pub text_segments: Vec<Vec<TextSegment>>,
    pub rebuilt: bool,
}

impl From<CoreCandidateWindow> for CandidateWindow {
    fn from(w: CoreCandidateWindow) -> Self {
        Self {
            items: w.items,
            offset: w.offset as u32,
            total: w.total as u32,
            selected: w.selected as u32,
            comments: w.comments,
            text_segments: w
                .text_segments
                .into_iter()
                .map(|segs| segs.into_iter().map(TextSegment::from).collect())
                .collect(),
            rebuilt: w.rebuilt,
        }
    }
}

#[derive(Debug, Serialize)]
pub struct EventEnvelope<T: Serialize> {
    #[serde(rename = "type")]
    pub kind: &'static str,
    pub data: T,
}

#[derive(Debug, Serialize)]
pub struct ToastData {
    pub text: String,
}

#[derive(Debug, Serialize)]
pub struct ErrorData {
    pub error: String,
}

// ---------------------------------------------------------------------------
// 事件回调（核心泵线程 → 宿主）
// ---------------------------------------------------------------------------

/// `user_data` 由宿主保证在核心销毁前有效且可跨线程访问（与 Android UiEventListener 同契约）。
pub type HarmonyEventCallback = Option<unsafe extern "C" fn(*const c_char, *mut c_void)>;

#[derive(Clone, Copy)]
struct EventCallback {
    func: HarmonyEventCallback,
    user_data: *mut c_void,
}

// SAFETY: 宿主必须保证 user_data 指向跨线程可访问的数据，且在 destroy 之后才释放。
unsafe impl Send for EventCallback {}
unsafe impl Sync for EventCallback {}

struct CallbackSink(EventCallback);

impl CallbackSink {
    fn emit<T: Serialize>(&self, kind: &'static str, data: T) {
        if let Some(func) = self.0.func {
            if let Ok(json) = serde_json::to_string(&EventEnvelope { kind, data }) {
                if let Ok(cstr) = CString::new(json) {
                    unsafe { func(cstr.as_ptr(), self.0.user_data) }
                }
            }
        }
    }
}

impl MobileEventSink for CallbackSink {
    fn on_candidates(&self, frame: CandidateFrame) {
        self.emit("candidates", CandidateUpdate::from(frame));
    }

    fn on_hide_candidates(&self) {
        self.emit("hide_candidates", serde_json::json!({}));
    }

    fn on_status(&self, status: CoreStatus) {
        self.emit("status", InputStatus::from(status));
    }

    fn on_toast(&self, text: String) {
        self.emit("toast", ToastData { text });
    }
}

// ---------------------------------------------------------------------------
// C ABI 辅助
// ---------------------------------------------------------------------------

fn to_c_json<T: Serialize>(value: T) -> *mut c_char {
    match serde_json::to_string(&value) {
        Ok(json) => match CString::new(json) {
            Ok(cstr) => cstr.into_raw(),
            Err(e) => error_json(format!("CString 含 NUL: {e}")),
        },
        Err(e) => error_json(format!("JSON 序列化失败: {e}")),
    }
}

fn error_json(msg: String) -> *mut c_char {
    let Ok(json) = serde_json::to_string(&ErrorData { error: msg }) else {
        return std::ptr::null_mut();
    };
    CString::new(json).map(|s| s.into_raw()).unwrap_or(std::ptr::null_mut())
}

unsafe fn cstr_to_string(p: *const c_char) -> Option<String> {
    if p.is_null() {
        return None;
    }
    CStr::from_ptr(p).to_str().ok().map(|s| s.to_string())
}

/// 把一个 `Arc<MobileCore>` 存成不透明句柄。
unsafe fn core_from_handle<'a>(handle: *mut c_void) -> Option<&'a Arc<MobileCore>> {
    if handle.is_null() {
        return None;
    }
    Some(&*(handle as *const Arc<MobileCore>))
}

/// 把 `config.set` 的字符串值转成强类型 ConfigValue（与 cfg 注册表校验配合）。
fn parse_config_value(raw: &str) -> ConfigValue {
    if raw == "true" {
        return ConfigValue::Bool(true);
    }
    if raw == "false" {
        return ConfigValue::Bool(false);
    }
    if let Ok(v) = raw.parse::<i64>() {
        return ConfigValue::Int(v);
    }
    if let Ok(v) = raw.parse::<f64>() {
        return ConfigValue::Float(v);
    }
    ConfigValue::Str(raw.to_string())
}

fn parse_command(cmd: &str) -> Option<MobileCommand> {
    match cmd {
        "English" => Some(MobileCommand::English),
        "TogglePunct" => Some(MobileCommand::TogglePunct),
        "ToggleWidth" => Some(MobileCommand::ToggleWidth),
        "ToggleS2t" => Some(MobileCommand::ToggleS2t),
        "ReloadConfig" => Some(MobileCommand::ReloadConfig),
        _ => {
            if let Some(v) = cmd.strip_prefix("SelectSchema:") {
                v.parse::<usize>().ok().map(MobileCommand::SelectSchema)
            } else if let Some(v) = cmd.strip_prefix("SetShuangpinLayout:") {
                Some(MobileCommand::SetShuangpinLayout(v.to_string()))
            } else {
                None
            }
        }
    }
}

static VERSION_CSTR: &[u8] = concat!("wind-harmony ", env!("CARGO_PKG_VERSION"), "\0").as_bytes();

// ---------------------------------------------------------------------------
// 导出的 C ABI（全部 catch_unwind，不向 C 侧抛 panic）
// ---------------------------------------------------------------------------

#[unsafe(no_mangle)]
pub unsafe extern "C" fn wind_harmony_version() -> *const c_char {
    VERSION_CSTR.as_ptr() as *const c_char
}

/// 释放由本库返回的 JSON 字符串。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn wind_harmony_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        drop(CString::from_raw(ptr));
    }
}

/// 构造核心句柄。
///
/// - `data_dir`: 出厂数据目录（`schemas/` 所在）
/// - `user_root`: 用户目录（config.toml、用户词库…）
/// - `local_root`: 本地目录（词库缓存与日志）
/// - `fallback_schema`: 首装兜底方案 id
/// - `cb` / `user_data`: 事件回调与透传指针；回调发生在核心泵线程，宿主须 post 到 UI 线程
#[unsafe(no_mangle)]
pub unsafe extern "C" fn wind_harmony_create(
    data_dir: *const c_char,
    user_root: *const c_char,
    local_root: *const c_char,
    fallback_schema: *const c_char,
    cb: HarmonyEventCallback,
    user_data: *mut c_void,
) -> *mut c_void {
    let result = catch_unwind(AssertUnwindSafe(|| {
        let (Some(data), Some(user), Some(local), Some(schema)) = (
            cstr_to_string(data_dir),
            cstr_to_string(user_root),
            cstr_to_string(local_root),
            cstr_to_string(fallback_schema),
        ) else {
            return std::ptr::null_mut();
        };
        let sink = Arc::new(CallbackSink(EventCallback { func: cb, user_data }));
        let core = MobileCore::new(Path::new(&data), Path::new(&user), Path::new(&local), &schema, sink);
        Box::into_raw(Box::new(core)) as *mut c_void
    }));
    result.unwrap_or(std::ptr::null_mut())
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn wind_harmony_destroy(handle: *mut c_void) {
    if !handle.is_null() {
        drop(Box::from_raw(handle as *mut Arc<MobileCore>));
    }
}

/// 按下键：vk 为 wind-keys VK 码，modifiers 见 wind_host::Modifiers。
/// 返回 KeyResult JSON。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn wind_harmony_key_down(
    handle: *mut c_void,
    vk: u32,
    modifiers: u32,
) -> *mut c_char {
    let result = catch_unwind(AssertUnwindSafe(|| {
        match core_from_handle(handle) {
            Some(core) => to_c_json(KeyResult::from(core.key_down(vk, modifiers))),
            None => error_json("null core handle".to_string()),
        }
    }));
    result.unwrap_or_else(|_| error_json("key_down panicked".to_string()))
}

/// 软键 / 物理键字符输入。`kind`: 0=Char 1=Space 2=Backspace 3=Enter 4=Keypad；
/// `ch` 为 Unicode 标量值（仅 Char/Keypad 用，0 表示无）；`source`: 0=Touch 1=Physical。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn wind_harmony_press(
    handle: *mut c_void,
    kind: u32,
    ch: u32,
    shifted: u8,
    source: u32,
) -> *mut c_char {
    let result = catch_unwind(AssertUnwindSafe(|| {
        let Some(core) = core_from_handle(handle) else {
            return error_json("null core handle".to_string());
        };
        let key = match kind {
            0 => match char::from_u32(ch) {
                Some(ch) => PressKey::Char { ch, shifted: shifted != 0 },
                None => return error_json(format!("invalid char scalar: {ch}")),
            },
            1 => PressKey::Space,
            2 => PressKey::Backspace,
            3 => PressKey::Enter,
            4 => match char::from_u32(ch) {
                Some(key) => PressKey::Keypad { key },
                None => return error_json(format!("invalid keypad scalar: {ch}")),
            },
            _ => return error_json(format!("unknown press kind: {kind}")),
        };
        let src = match source {
            0 => KeySource::Touch,
            1 => KeySource::Physical,
            _ => return error_json(format!("unknown key source: {source}")),
        };
        to_c_json(KeyResult::from(core.press(key, src)))
    }));
    result.unwrap_or_else(|_| error_json("press panicked".to_string()))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn wind_harmony_set_preceding_text(handle: *mut c_void, text: *const c_char) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if let (Some(core), Some(text)) = (core_from_handle(handle), cstr_to_string(text)) {
            core.set_preceding_text(text);
        }
    }));
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn wind_harmony_focus_gained(handle: *mut c_void) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if let Some(core) = core_from_handle(handle) {
            core.focus_gained();
        }
    }));
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn wind_harmony_focus_lost(handle: *mut c_void) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if let Some(core) = core_from_handle(handle) {
            core.focus_lost();
        }
    }));
}

/// 拉取候选窗口（`offset` / `limit` 为全量候选中的窗口）。纯读，不改状态。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn wind_harmony_candidates(
    handle: *mut c_void,
    offset: u32,
    limit: u32,
) -> *mut c_char {
    let result = catch_unwind(AssertUnwindSafe(|| {
        match core_from_handle(handle) {
            Some(core) => to_c_json(CandidateWindow::from(
                core.candidates_with_comments(offset as usize, limit as usize),
            )),
            None => error_json("null core handle".to_string()),
        }
    }));
    result.unwrap_or_else(|_| error_json("candidates panicked".to_string()))
}

/// 按绝对下标选词，返回 KeyResult JSON。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn wind_harmony_select_candidate(
    handle: *mut c_void,
    index: u32,
) -> *mut c_char {
    let result = catch_unwind(AssertUnwindSafe(|| {
        match core_from_handle(handle) {
            Some(core) => to_c_json(KeyResult::from(core.select_candidate(index as usize))),
            None => error_json("null core handle".to_string()),
        }
    }));
    result.unwrap_or_else(|_| error_json("select_candidate panicked".to_string()))
}

/// 执行 MobileCommand 字符串；未知命令返回错误 JSON。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn wind_harmony_run_command(
    handle: *mut c_void,
    command: *const c_char,
) -> *mut c_char {
    let result = catch_unwind(AssertUnwindSafe(|| {
        let Some(core) = core_from_handle(handle) else {
            return error_json("null core handle".to_string());
        };
        let Some(cmd) = cstr_to_string(command) else {
            return error_json("null command".to_string());
        };
        // 直通词条的 config.set 动作改走「只写盘 + 后台异步重载」：
        // 避免候选点击的 FFI 主线程被全量配置重载阻塞数秒，导致 IME 收起。
        if let Some(spec) = cmd.strip_prefix("ConfigSet:") {
            let Some((key, val)) = spec.split_once('=') else {
                return error_json(format!("ConfigSet 需要 key=value: {cmd}"));
            };
            return match core.config_set(key, parse_config_value(val)) {
                Ok(()) => to_c_json(serde_json::json!({ "ok": true })),
                Err(e) => error_json(e),
            };
        }
        // 方案级设置（如 engine.codetable.split_input / sentence_input）：
        // 走 MobileCore::set_schema_setting，落到 schema_overrides/flypy.toml 并使方案引擎失效。
        if let Some(spec) = cmd.strip_prefix("SchemaSet:") {
            let Some((key, val)) = spec.split_once('=') else {
                return error_json(format!("SchemaSet 需要 key=value: {cmd}"));
            };
            return match core.set_schema_setting("flypy", key, Some(val)) {
                Ok(()) => to_c_json(serde_json::json!({ "ok": true })),
                Err(e) => error_json(e),
            };
        }
        // 扩展词库开关（qmc/qmz/upz/ej/yh/xz 等）：走 MobileCore::set_schema_dict_enabled。
        if let Some(spec) = cmd.strip_prefix("SchemaDictSet:") {
            for item in spec.split(',') {
                let Some((id, state)) = item.split_once('=') else {
                    return error_json(format!("SchemaDictSet 需要 id=on|off: {item}"));
                };
                let on = match state {
                    "on" | "true" | "1" => true,
                    "off" | "false" | "0" => false,
                    _ => return error_json(format!("SchemaDictSet 非法状态: {item}")),
                };
                if let Err(e) = core.set_schema_dict_enabled("flypy", id, on) {
                    return error_json(e);
                }
            }
            return to_c_json(serde_json::json!({ "ok": true }));
        }
        // 词库设置页命令（Dict:<op> <json>）：复用 MobileCore 与桌面 dict.* 同一份实现，
        // 不改 wind-mobile；返回 JSON 文本，经已有 core.runCommand IPC 白名单送到设置页。
        if let Some(spec) = cmd.strip_prefix("Dict:") {
            return dispatch_dict_command(core, spec);
        }
        if cmd == "ConfigReloadAsync" {
            let core = Arc::clone(core);
            let spawned = std::thread::Builder::new()
                .name("flypy-cfg-reload".into())
                .stack_size(8 * 1024 * 1024)
                .spawn(move || {
                    let _ = catch_unwind(AssertUnwindSafe(|| {
                        core.run_command(MobileCommand::ReloadConfig);
                    }));
                });
            return match spawned {
                Ok(_) => to_c_json(serde_json::json!({ "ok": true })),
                Err(e) => error_json(format!("spawn reload failed: {e}")),
            };
        }
        match parse_command(&cmd) {
            Some(cmd) => {
                core.run_command(cmd);
                to_c_json(serde_json::json!({ "ok": true }))
            }
            None => error_json(format!("unknown command: {cmd}")),
        }
    }));
    result.unwrap_or_else(|_| error_json("run_command panicked".to_string()))
}

// ---------------------------------------------------------------------------
// 词库设置页命令（Dict:<op> <json>）
// ---------------------------------------------------------------------------

const DICT_SCHEMA: &str = "flypy";
/// 导入文本上限：IPC 单帧 60 KB 可分片，但过大文本易超时；1 MB 足够个人词库备份。
const DICT_IMPORT_MAX_BYTES: usize = 1024 * 1024;

fn dict_str<'a>(v: &'a serde_json::Value, key: &str, required: bool) -> Result<&'a str, String> {
    match v.get(key) {
        None | Some(serde_json::Value::Null) if !required => Ok(""),
        Some(s) => s.as_str().ok_or_else(|| format!("Dict 参数 {key} 应为字符串")),
        _ => Err(format!("Dict 缺少字符串参数 {key}")),
    }
}

fn dict_u32(v: &serde_json::Value, key: &str, default: u32) -> Result<u32, String> {
    match v.get(key) {
        None | Some(serde_json::Value::Null) => Ok(default),
        Some(x) => x
            .as_u64()
            .and_then(|n| u32::try_from(n).ok())
            .ok_or_else(|| format!("Dict 参数 {key} 应为非负整数")),
    }
}

fn dict_bool(v: &serde_json::Value, key: &str, default: bool) -> bool {
    v.get(key).and_then(|x| x.as_bool()).unwrap_or(default)
}

fn raw_c_json(text: String) -> *mut c_char {
    match CString::new(text) {
        Ok(s) => s.into_raw(),
        Err(e) => error_json(format!("CString 含 NUL: {e}")),
    }
}

fn dispatch_dict_command(core: &Arc<MobileCore>, spec: &str) -> *mut c_char {
    let (op, rest) = match spec.split_once(' ') {
        Some((op, rest)) => (op, rest.trim_start()),
        None => (spec, ""),
    };
    let args_json = if rest.is_empty() { "{}" } else { rest };
    let args: serde_json::Value = match serde_json::from_str::<serde_json::Value>(args_json) {
        Ok(v) if v.is_object() => v,
        _ => return error_json("Dict 参数不是合法 JSON 对象".to_string()),
    };
    let out: Result<serde_json::Value, String> = match op {
        "list" => {
            let query = dict_str(&args, "query", false);
            let offset = dict_u32(&args, "offset", 0);
            let limit = dict_u32(&args, "limit", 50);
            match (query, offset, limit) {
                (Ok(query), Ok(offset), Ok(limit)) => {
                    let page = core.user_words(DICT_SCHEMA, query, offset, limit.min(200));
                    Ok(serde_json::json!({
                        "total": page.total,
                        "items": page.items.iter().map(|w| serde_json::json!({
                            "code": w.code, "text": w.text, "weight": w.weight
                        })).collect::<Vec<_>>()
                    }))
                }
                (Err(e), _, _) | (_, Err(e), _) | (_, _, Err(e)) => Err(e),
            }
        }
        "add" => match (dict_str(&args, "code", true), dict_str(&args, "text", true)) {
            (Ok(code), Ok(text)) => core
                .user_word_add(DICT_SCHEMA, code, text)
                .map(|()| serde_json::json!({ "ok": true })),
            (Err(e), _) | (_, Err(e)) => Err(e),
        },
        "remove" => match (dict_str(&args, "code", true), dict_str(&args, "text", true)) {
            (Ok(code), Ok(text)) => core
                .user_word_remove(DICT_SCHEMA, code, text)
                .map(|()| serde_json::json!({ "ok": true })),
            (Err(e), _) | (_, Err(e)) => Err(e),
        },
        "clear" => core
            .user_words_clear(DICT_SCHEMA)
            .map(|n| serde_json::json!({ "removed": n })),
        "export" => core
            .dict_export(DICT_SCHEMA)
            .map(|content| serde_json::json!({ "content": content })),
        "import" => match dict_str(&args, "content", true) {
            Err(e) => Err(e),
            Ok(content) if content.len() > DICT_IMPORT_MAX_BYTES => {
                Err("词库文本超过 1 MB 上限，请拆分后导入".to_string())
            }
            Ok(content) => {
                let replace = dict_bool(&args, "replace", false);
                core.dict_import(DICT_SCHEMA, content, replace).map(|r| {
                    serde_json::json!({
                        "sections": r.sections.iter().map(|s| serde_json::json!({
                            "key": s.key,
                            "added": s.added,
                            "updated": s.updated,
                            "unchanged": s.unchanged,
                            "imported": s.imported,
                            "skipped": s.skipped,
                            "rejected": s.rejected,
                            "rejected_samples": s.rejected_samples,
                            "boundary_filled": s.boundary_filled,
                            "boundary_skipped": s.boundary_skipped,
                        })).collect::<Vec<_>>()
                    })
                })
            }
        },
        "stats" => match dict_u32(&args, "top_n", 20) {
            Err(e) => Err(e),
            Ok(top_n) => {
                let refresh = dict_bool(&args, "refresh", false);
                // dict_stats 的返回值本身已是核心 JSON 原文，直接透传不二次加引号。
                return match core.dict_stats(DICT_SCHEMA, top_n, refresh) {
                    Ok(json) => raw_c_json(json),
                    Err(e) => error_json(e),
                };
            }
        },
        "schemaDicts" => Ok(serde_json::json!({
            "items": core.schema_dicts(DICT_SCHEMA).iter().map(|d| serde_json::json!({
                "id": d.id, "label": d.label, "description": d.description, "enabled": d.enabled
            })).collect::<Vec<_>>()
        })),
        _ => Err(format!("unknown dict command: Dict:{op}")),
    };
    match out {
        Ok(v) => to_c_json(v),
        Err(e) => error_json(e),
    }
}

/// 四层合并后的配置快照（TOML 文本）。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn wind_harmony_config_snapshot(handle: *mut c_void) -> *mut c_char {
    let result = catch_unwind(AssertUnwindSafe(|| {
        match core_from_handle(handle) {
            Some(core) => match CString::new(core.config_snapshot()) {
                Ok(s) => s.into_raw(),
                Err(e) => error_json(format!("CString 含 NUL: {e}")),
            },
            None => error_json("null core handle".to_string()),
        }
    }));
    result.unwrap_or_else(|_| error_json("config_snapshot panicked".to_string()))
}

/// 设置清单解析用：TOML 文本 → JSON 文本（移植自 WindInputHarmony，MPL-2.0）。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn wind_harmony_toml_to_json(text: *const c_char) -> *mut c_char {
    let result = catch_unwind(AssertUnwindSafe(|| {
        let Some(input) = cstr_to_string(text) else {
            return error_json("null toml text".to_string());
        };
        match toml_text::toml_to_json(&input) {
            Ok(json) => match CString::new(json) {
                Ok(s) => s.into_raw(),
                Err(e) => error_json(format!("CString 含 NUL: {e}")),
            },
            Err(e) => error_json(e),
        }
    }));
    result.unwrap_or_else(|_| error_json("toml_to_json panicked".to_string()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn edit_op_projection() {
        let ops: Vec<EditOp> = vec![
            CoreEditOp::Commit("你好".into()),
            CoreEditOp::SetComposition { text: "nh".into(), caret: 2 },
            CoreEditOp::DeleteBackward { count: 1 },
            CoreEditOp::ReplaceBackward { count: 2, text: "好".into() },
            CoreEditOp::MoveCursor { delta: -1 },
        ]
        .into_iter()
        .map(EditOp::from)
        .collect();
        let json = serde_json::to_string(&ops).unwrap();
        assert!(json.contains(r#""kind":0"#));
        assert!(json.contains(r#""kind":4"#));
        assert!(json.contains(r#""delta":-1"#));
    }

    #[test]
    fn parse_commands() {
        assert!(matches!(parse_command("English"), Some(MobileCommand::English)));
        assert!(matches!(parse_command("SelectSchema:3"), Some(MobileCommand::SelectSchema(3))));
        assert!(matches!(
            parse_command("SetShuangpinLayout:flypy"),
            Some(MobileCommand::SetShuangpinLayout(ref s)) if s == "flypy"
        ));
        assert!(parse_command("NoSuchCommand").is_none());
    }

    #[test]
    fn toml_to_json_manifest_shape() {
        let json = toml_text::toml_to_json("[[page]]\nid = \"input\"\ntitle = \"输入\"\n").unwrap();
        let v: serde_json::Value = serde_json::from_str(&json).unwrap();
        assert_eq!(v["page"][0]["id"], "input");
        assert_eq!(v["page"][0]["title"], "输入");
        assert!(toml_text::toml_to_json("[[page]\nid=").is_err());
    }

    #[test]
    fn null_handle_returns_error_json() {
        unsafe {
            let p = wind_harmony_key_down(std::ptr::null_mut(), 0, 0);
            assert!(!p.is_null());
            let s = CStr::from_ptr(p).to_str().unwrap().to_string();
            wind_harmony_free_string(p);
            assert!(s.contains("null core handle"));
            wind_harmony_destroy(std::ptr::null_mut());
            wind_harmony_free_string(std::ptr::null_mut());
        }
    }
}

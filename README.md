# WindInput-HarmonyOS · 小鹤音形鸿蒙原生版

以 **独立仓** 形态复用 `flypyxh/WindInput` 主仓的 `wind-mobile` 门面与 Rust 核心（引擎、词库、配置、方案），不重写核心、不影响 Windows 主线。

## 已定口径（2026-12-27 大鹤拍板）

- 仓库：`flypyxh/WindInput-HarmonyOS`（路线 2，独立仓；与 `WindInputAndroid` 并列，依靠 path 依赖指向主仓）。
- 首版形态：**手机 + 平板**（`InputMethodExtensionAbility` / 软键盘 Panel）；2in1/PC 浮动候选窗（`wind-mobile` 的 `candidate-window` feature）留到第二阶段。
- 首版**不含 WebDAV 同步**：鸿蒙 IME 基础访问模式禁网络/剪贴板，完整体验模式 + AGC `data-group-id` 留待同步阶段。
- 参考仓 `flypyxh/shuangyu-ime-harmonyos` 仅作架构参考（ArkTS + C ABI + Node-API 分层），不复用其自研引擎代码。

## 第 0 步：可行性验证（当前阶段）

目标只有一个：把 `wind-mobile` 及其下游核心交叉编译到 `aarch64-unknown-linux-ohos` 与 `x86_64-unknown-linux-ohos`，提前暴露工具链与依赖链问题。通过后再写 `rust/wind-harmony` 绑定层与 ArkTS IME 壳。

工具链：
- `*-unknown-linux-ohos` 为 Rust Tier 2（with Host Tools），`rustup target add` 直接提供预编译 std。
- OHOS SDK/clang/sysroot 由 GitHub Actions 的 `ErBWs/setup-ohos@v2` 提供，无需本机安装 DevEco Studio。
- `.cargo/config.toml` 中的链接器包装脚本按 `$OHOS_NDK_HOME` 动态定位 clang 与 sysroot。

CI：`.github/workflows/ohos-rust-check.yml`（push main / workflow_dispatch 触发）。

## 目录规划

```
Cargo.toml                        # 本仓 workspace
.cargo/config.toml                # OHOS target 链接器
scripts/*-unknown-linux-ohos-clang.sh
rust/wind-harmony/                # 绑定层（第 0 步仅占位，后续 C ABI → Node-API → ArkTS）
.github/workflows/                # OHOS CI
```

## 本地验证（需先设置 OHOS_NDK_HOME）

```bash
rustup target add aarch64-unknown-linux-ohos x86_64-unknown-linux-ohos
export OHOS_NDK_HOME=/path/to/command-line-tools/sdk/default/openharmony
cargo check --target aarch64-unknown-linux-ohos -p wind-harmony
cargo check --target x86_64-unknown-linux-ohos -p wind-harmony
```

#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""从 PC 版 31_vt.dict.yaml 生成鸿蒙渠道版直通词库 + ArkTS 动作映射表。

规则：
1. 桌面宿主动作（wind.cli / setting.open / key.* / open("${APP_DIR}")）的全平台行标 desktop，
   避免鸿蒙候选窗出现「点了没反应」的死词条。
2. 能用鸿蒙原生通道实现的动作追加 harmonyos 行，载体为 config.set("harmony.vt", "<action>")，
   由 ArkTS WindCoreBridge 按 (code, text) 拦截后执行对应鸿蒙动作。
3. 鸿蒙独有动作（PC 词库无原行）由 HARMONY_ONLY 直接追加 platform=harmonyos 行。
4. PC 数据源不动；本脚本可直接在 CI "Bundle full data into rawfile" 步骤里运行。
"""
import json
import sys
from pathlib import Path

# (原候选文本, code) -> 鸿蒙动作列表
HARMONY = {
    # 方案级开关（SchemaSet:，需 wind-mobile CODETABLE_KEYS 白名单含 split_input / sentence_input）
    ("[切分模式]", "oqf"): ["SchemaSet:engine.codetable.split_input=true"],
    ("[关闭]", "oqf"): ["SchemaSet:engine.codetable.split_input=false"],
    ("[整句模式]", "ovj"): ["SchemaSet:engine.codetable.sentence_input=true", "SchemaDictSet:xz=on"],
    ("[关闭]", "ovj"): ["SchemaSet:engine.codetable.sentence_input=false", "SchemaDictSet:xz=off"],
    ("完美：切分+暗库", "owm"): [
        "ConfigSet:input.dual_lookup.enable=true",
        "SchemaSet:engine.codetable.split_input=true",
    ],
    # 扩展词库开关（SchemaDictSet:，走 MobileCore::set_schema_dict_enabled）
    ("[熟手]", "ojj"): ["SchemaDictSet:qmc=off,qmz=off,upz=off"],
    ("[常规]", "ojj"): ["SchemaDictSet:qmc=on,qmz=off,upz=off"],
    ("[初学]", "ojj"): ["SchemaDictSet:qmc=on,qmz=on,upz=on"],
    ("+<二简次选>", "oej"): ["SchemaDictSet:ej=on"],
    ("[关闭]", "oej"): ["SchemaDictSet:ej=off"],
    ("[关闭自用词库]", "ozy"): ["SchemaDictSet:yh=off"],
    ("[启用]", "ozy"): ["SchemaDictSet:yh=on"],
    # 异步重载（避免同步全量重载卡主线程收键盘）
    ("[重启服务]", "oiq"): ["ReloadAsync"],
    ("[重建缓存]", "oiq"): ["ReloadAsync"],
    # 静态网页 URL（ArkTS startAbility 拉浏览器）
    ("[小鹤入门]", "xhrm"): ["OpenUrl:https://flypy.cc/help"],
    ("[小鹤官网]", "xhgw"): ["OpenUrl:https://flypy.cc"],
    ("[小鹤网盘]", "xhwp"): ["OpenUrl:http://flypy.ysepan.com"],
    ("[入门]", "orm"): ["OpenUrl:https://flypy.cc/help/#/pc"],
    ("[拆分练习]", "oif"): ["OpenUrl:https://flypy.cc/if"],
    # 编码显示方式：wind-mobile 强制 candidate_top，改用 ArkTS 嵌入开关，不写 preedit_display
    ("[嵌入编码]", "oqr"): ["EmbedPreedit:true"],
    ("[传统]", "oqr"): ["EmbedPreedit:false"],
}

# 鸿蒙独有直通：PC 词库无对应原行，直接追加 platform=harmonyos 行
HARMONY_ONLY = {
    ("[固定候选]", "ohx"): ["FloatingCandidate:false"],
    ("[浮动候选]", "ohx"): ["FloatingCandidate:true"],
}

DESKTOP_MARKERS = (
    "wind.cli(", "setting.open(", "key.seq(", "key.tap(", "key.sleep(",
    'open("${APP_DIR}")', "sync.now(",
)

# 动态 URL 词条（{last(1)} 依赖核心最近上屏文本，鸿蒙侧暂无等价提取口）也排除
DYNAMIC_EXCLUDE = {("[字典]：{last(1)}", "ozd"), ("[查]：{last(1)}", "oix")}

# 鸿蒙已由专用档替代的 PC 原词条（其余与 HARMONY 同词面的原行在下面自动标 desktop）
DESKTOP_HIDE = {("[嵌入首选]", "oqr")}

# 鸿蒙侧调整码位：PC 主词库 [显示候选]/[盲打] 在 ohx，鸿蒙把 ohx 让给固定/浮动候选窗，
# 故原地复写为 omd（仅在打包 rawfile 的副本上改，PC 数据源不动）
HARMONY_RECODE = {
    ("[显示候选]", "ohx"): "omd",
    ("[盲打]", "ohx"): "omd",
}


def cc_text(expr: str) -> str | None:
    """取 $CC("...", ...) 的第一个字符串字面量（候选文本）。"""
    body = expr
    if body.startswith("$CC("):
        body = body[4:]
        if body.endswith(")"):
            body = body[:-1]
    if not body.startswith('"'):
        return None
    i = 1
    while i < len(body):
        if body[i] == "\\":
            i += 2
            continue
        if body[i] == '"':
            return json.loads(body[: i + 1])
        i += 1
    return None


def main() -> None:
    src = Path(sys.argv[1])
    out_vt = Path(sys.argv[2])
    out_map = Path(sys.argv[3])
    lines = src.read_text(encoding="utf-8").splitlines()
    result: list[str] = []
    marked = 0
    added = 0
    recoded = 0
    used: set[tuple[str, str]] = set()
    used_only: set[tuple[str, str]] = set()

    for line in lines:
        if not line.strip() or line.startswith(("#", "---", "...", "name:", "note:", "columns:", "  -")):
            result.append(line)
            continue
        parts = line.split("\t")
        expr = parts[0]
        code = parts[1].strip() if len(parts) > 1 else ""
        platform = parts[3].strip() if len(parts) > 3 else ""
        text = cc_text(expr)

        # 0) 鸿蒙侧码位调整（仅无平台标记的 PC 原行，原地幂等：已是 omd 的行不会命中）
        key = (text, code) if text is not None else None
        if not platform and key is not None and key in HARMONY_RECODE:
            while len(parts) < 2:
                parts.append("")
            parts[1] = HARMONY_RECODE[key]
            result.append("\t".join(parts))
            recoded += 1
            continue

        # 1) 全平台桌面宿主行 / 动态 URL 行 / 已有鸿蒙渠道替代的行 -> desktop
        #    否则原行与追加的 harmonyos 行在鸿蒙上同时命中，候选窗会出现重复词条。
        if not platform and (any(m in expr for m in DESKTOP_MARKERS) or
                             (text, code) in DYNAMIC_EXCLUDE or
                             (text, code) in DESKTOP_HIDE or
                             (text, code) in HARMONY):
            while len(parts) < 4:
                parts.append("")
            parts[3] = "desktop"
            result.append("\t".join(parts))
            marked += 1
        else:
            result.append(line)

        # 已有 harmonyos 行时记为已生成，保证原地幂等复跑不会误报未匹配
        if platform == "harmonyos" and key is not None and key in HARMONY:
            used.add(key)
        if platform == "harmonyos" and key is not None and key in HARMONY_ONLY:
            used_only.add(key)

        # 2) 可行的鸿蒙行（只在原 platform 为空 / all 时追加，避免重复候选）
        if not platform and key is not None and key in HARMONY and key not in used:
            used.add(key)
            acts = HARMONY[key]
            payload = ";".join(acts).replace('"', '\\"')
            body = f'config.set("harmony.vt", "{payload}")'
            result.append(f'$CC({json.dumps(key[0], ensure_ascii=False)}, {body})\t{code}\t\tharmonyos')
            added += 1

    # 3) 鸿蒙独有直通行（PC 词库无原行，原地幂等复跑时复用已有行）
    for key, acts in HARMONY_ONLY.items():
        if key in used_only:
            continue
        payload = ";".join(acts).replace('"', '\\"')
        body = f'config.set("harmony.vt", "{payload}")'
        result.append(f'$CC({json.dumps(key[0], ensure_ascii=False)}, {body})\t{key[1]}\t\tharmonyos')
        used_only.add(key)
        added += 1

    unused = set(HARMONY) - used
    if unused:
        raise SystemExit(f"未匹配的鸿蒙动作定义: {unused}")
    if set(DYNAMIC_EXCLUDE) & used:
        raise SystemExit("动态 URL 词条不应出现在鸿蒙动作表里")

    out_vt.write_text("\n".join(result) + "\n", encoding="utf-8")

    # ArkTS 映射表（按 code 聚合，(候选文本) -> 命令数组）
    all_defs = {**HARMONY, **HARMONY_ONLY}
    table: dict[str, dict[str, list[str]]] = {}
    for (text, code), acts in all_defs.items():
        table.setdefault(code, {})[text] = acts
    out = []
    for code in sorted(table):
        out.append(f"  '{code}': {{")
        for text, acts in sorted(table[code].items()):
            arr = ", ".join(json.dumps(a, ensure_ascii=False) for a in acts)
            out.append(f"    {json.dumps(text, ensure_ascii=False)}: [{arr}],")
        out.append("  },")
    out_map.write_text("\n".join(out) + "\n", encoding="utf-8")
    print(f"vt: {len(result)} lines (mark desktop={marked}, add harmonyos={added}, recode={recoded})")
    print(f"map: {len(table)} codes, {len(all_defs)} entries")


if __name__ == "__main__":
    main()

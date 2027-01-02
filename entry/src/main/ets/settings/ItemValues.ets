// 一行设置的值从哪读、往哪写（小鹤适配精剪版，源自清风 settings/ItemValues.ets）。
// 清风原版还带核心注册表类型分派（ConfigValue / ConfigException / configValueOf / rawConfigValue），
// 路线 A 不接核心 RPC，这些符号无调用方，已裁掉；行控件只认 ItemValues 接口与纯值转换函数。
// 原文件移植自 flypyxh/WindInputHarmony（MPL-2.0）。

import { SettingItem } from './SettingsManifest';

export interface ItemValues {
  /** 每次写入后自增，供界面重组 */
  version: number;
  available(item: SettingItem): boolean;
  visible(item: SettingItem, all: SettingItem[]): boolean;
  bool(item: SettingItem): boolean;
  int(item: SettingItem): number;
  text(item: SettingItem): string;
  choice(item: SettingItem): string;

  /** 行副标题（清单 summary） */
  summary(item: SettingItem): string | null;

  /** 写入。value 是 boolean / number / string；返回错误说明（成功为 null） */
  set(item: SettingItem, value: Object): string | null;

  /** items 里改过（与默认不同）的项：页面「恢复默认」据此计数 */
  customized(items: SettingItem[]): SettingItem[];

  /** 把 items 里改过的项恢复默认。返回错误说明（成功为 null） */
  reset(items: SettingItem[]): string | null;
}

/** 界面值是不是「真」：boolean true 或字符串 "true" */
export function isTrueValue(v: Object | null | undefined): boolean {
  if (typeof v === 'boolean') {
    return v as boolean;
  }
  if (typeof v === 'string') {
    return (v as string) === 'true';
  }
  return false;
}

/** Kotlin `toLong()`：非整数文本抛错 */
export function toLongStrict(s: string): number {
  if (!/^[+-]?\d+$/.test(s)) {
    throw new Error('不是整数：' + s);
  }
  return Number(s);
}

/** Kotlin `toIntOrNull()`：整数文本且在 Int 范围内，否则 null */
export function toIntOrNull(s: string): number | null {
  if (!/^[+-]?\d+$/.test(s)) {
    return null;
  }
  const n = Number(s);
  return n >= -2147483648 && n <= 2147483647 ? n : null;
}

/** 值转成字符串（数组按 Kotlin List 的 `[a, b]` 写法） */
export function valueToString(v: Object): string {
  if (Array.isArray(v)) {
    const parts: string[] = [];
    for (const x of v as Object[]) {
      parts.push(valueToString(x));
    }
    return '[' + parts.join(', ') + ']';
  }
  return v.toString();
}

/** 摊平后的配置值按设置项形态读出来 */
export class RawValue {
  static bool(v: Object | null | undefined): boolean {
    if (typeof v === 'boolean') {
      return v as boolean;
    }
    if (typeof v === 'string') {
      return (v as string) === 'true';
    }
    return false;
  }

  static int(v: Object | null | undefined): number {
    if (typeof v === 'number') {
      return Math.trunc(v as number);
    }
    if (typeof v === 'string') {
      const n = toIntOrNull(v as string);
      return n === null ? 0 : n;
    }
    return 0;
  }

  /** text 项的当前值：列表型配置拼成空格分隔的一行 */
  static text(v: Object | null | undefined): string {
    if (v === null || v === undefined) {
      return '';
    }
    if (Array.isArray(v)) {
      return joinValues(v as Object[], ' ');
    }
    return v.toString();
  }

  /** select 的当前值，与选项的 value 同形（字符串） */
  static choice(v: Object | null | undefined): string {
    if (v === null || v === undefined) {
      return '';
    }
    if (Array.isArray(v)) {
      return joinValues(v as Object[], ',');
    }
    return v.toString();
  }
}

function joinValues(list: Object[], sep: string): string {
  const parts: string[] = [];
  for (const x of list) {
    parts.push(valueToString(x));
  }
  return parts.join(sep);
}

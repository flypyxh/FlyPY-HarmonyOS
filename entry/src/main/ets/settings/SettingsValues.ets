// 设置页的值（小鹤适配版，替换清风 SettingsValues 的 ENGINE/ANDROID 双后端）。
//
// 路线 A 下两类来源都落在 FlypyPrefs 的同一份 preferences（flypy_function_state/switches）上：
// - ENGINE：需要输入法扩展在键盘面板出现时同步到核心的开关（s2t / 全角 / 标点 / 分输入 / 双查 / 功能级别）；
// - ANDROID：纯 UI 与个性化偏好（皮肤、日夜、音效、振动、动画、浮动候选窗、剪贴板自动收录）。
// 因此设置改动滞后一次生效，等 WindCoreBridge.syncSettingsOnResume() 同步；不引入跨进程 RPC。
//
// 清单项的值统一由 ItemValues 接口提供给清风行控件；version 递增触发界面重绘。

import { DEFAULT_SWITCHES, FlypyPrefs, isKnownSwitch } from './FlypyPrefs';
import { ItemValues, RawValue, isTrueValue, toLongStrict, valueToString } from './ItemValues';
import { SettingItem } from './SettingsManifest';

export class SettingsValues implements ItemValues {
  /** 值变化的版本号：写入后递增，界面据此重组 */
  version: number = 0;
  /** 电脑形态（deviceType 2in1）：desktop 项只在这时显示 */
  desktopForm: boolean = false;
  private prefs: FlypyPrefs;
  private cache: Map<string, Object> = new Map<string, Object>();
  private warn: ((msg: string) => void) | null = null;

  constructor(prefs: FlypyPrefs, warn: ((msg: string) => void) | null = null) {
    this.prefs = prefs;
    this.warn = warn;
  }

  /** 从 FlypyPrefs.readSwitches() 的全量值重建缓存，缺省项填 DEFAULT_SWITCHES */
  load(raw: Record<string, boolean | string>): void {
    this.cache.clear();
    const defaults = Object.keys(DEFAULT_SWITCHES);
    for (let i = 0; i < defaults.length; i++) {
      this.cache.set(defaults[i], DEFAULT_SWITCHES[defaults[i]]);
    }
    const keys = Object.keys(raw);
    for (let i = 0; i < keys.length; i++) {
      this.cache.set(keys[i], raw[keys[i]]);
    }
    this.version++;
  }

  touch(): void {
    this.version++;
  }

  private log(msg: string): void {
    if (this.warn !== null) {
      this.warn(msg);
    }
  }

  /** 这一项现在能不能显示：只在 SWITCH_KEYS 里的键才可显示，挡掉点了没反应的死开关 */
  available(item: SettingItem): boolean {
    if (!isKnownSwitch(item.key)) {
      this.log('设置清单里的键不在小鹤偏好表里：' + item.key);
      return false;
    }
    return true;
  }

  /** enabledWhen / desktop 条件：依赖的开关关着时收起本项，逐级判断避免环 */
  visible(item: SettingItem, all: SettingItem[]): boolean {
    return this.visibleAt(item, all, 0);
  }

  private visibleAt(item: SettingItem, all: SettingItem[], depth: number): boolean {
    if (item.desktop && !this.desktopForm) {
      return false;
    }
    const dep = item.enabledWhen;
    if (dep === null) {
      return true;
    }
    let depItem: SettingItem | null = null;
    for (const it of all) {
      if (it.key === dep) {
        depItem = it;
        break;
      }
    }
    if (depItem === null) {
      return true;
    }
    return this.bool(depItem) && (depth >= 8 || this.visibleAt(depItem, all, depth + 1));
  }

  private raw(item: SettingItem): Object | null {
    const v = this.cache.get(item.key);
    return v === undefined ? item.defaultValue : v;
  }

  bool(item: SettingItem): boolean {
    return RawValue.bool(this.raw(item));
  }

  int(item: SettingItem): number {
    return RawValue.int(this.raw(item));
  }

  /** text 项的当前值：列表型配置拼成空格分隔的一行 */
  text(item: SettingItem): string {
    return RawValue.text(this.raw(item));
  }

  /** select 的当前值，与选项的 value 同形（字符串） */
  choice(item: SettingItem): string {
    return RawValue.choice(this.raw(item));
  }

  summary(item: SettingItem): string | null {
    return item.summary;
  }

  /** 按清单元数据的默认值形态把界面值转成 preferences 里的 boolean / string */
  private typedValue(item: SettingItem, value: Object): boolean | string {
    const d = item.defaultValue;
    if (typeof d === 'boolean' || d === null) {
      return isTrueValue(value);
    }
    if (typeof d === 'number') {
      return String(toLongStrict(valueToString(value)));
    }
    return valueToString(value);
  }

  /** 写入。返回错误说明（成功为 null）；乐观更新缓存，preferences 异步落盘 */
  set(item: SettingItem, value: Object): string | null {
    const tv = this.typedValue(item, value);
    this.cache.set(item.key, tv);
    this.prefs.writeSwitch(item.key, tv).catch((e: Error): void => {
      this.log('写入 ' + item.key + ' 失败：' + e.message);
    });
    // 二选一：打开本项时先关掉另一项
    if (item.exclusiveWith !== null && isTrueValue(value)) {
      const partner = item.exclusiveWith;
      const partnerDefault = DEFAULT_SWITCHES[partner];
      const off: boolean | string = typeof partnerDefault === 'boolean' ? false : '';
      this.cache.set(partner, off);
      this.prefs.writeSwitch(partner, off).catch((e: Error): void => {
        this.log('写入 ' + partner + ' 失败：' + e.message);
      });
    }
    this.version++;
    return null;
  }

  customized(items: SettingItem[]): SettingItem[] {
    return items.filter((item: SettingItem) => {
      const cur = this.cache.get(item.key);
      if (cur === undefined) {
        return false;
      }
      const def = DEFAULT_SWITCHES[item.key];
      const raw: Object | null = def === undefined ? item.defaultValue : def;
      const dv: Object = raw === null ? '' : raw;
      return valueToString(cur) !== valueToString(dv);
    });
  }

  /** 恢复默认：把改过的项写回 DEFAULT_SWITCHES */
  reset(items: SettingItem[]): string | null {
    const changed = this.customized(items);
    for (const item of changed) {
      const def = DEFAULT_SWITCHES[item.key];
      const tv: boolean | string = typeof def === 'boolean' ? def :
        (def === undefined ? '' : valueToString(def));
      this.cache.set(item.key, tv);
      this.prefs.writeSwitch(item.key, tv).catch((e: Error): void => {
        this.log('恢复默认 ' + item.key + ' 失败：' + e.message);
      });
    }
    this.version++;
    return null;
  }
}

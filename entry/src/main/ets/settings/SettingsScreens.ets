// 设置页各屏的文案与取舍（小鹤适配精剪版，源自清风 settings/SettingsScreens.ets）。
// 裁掉清风核心专属的统计 / 方案 / 词库 / 同步 / 键位 / 恢复默认三档分支，
// 仅保留清风 UI 骨架实际调用的纯逻辑：首页分段、摘要、分组可见性、卡片分组与提示文案。
// 原文件移植自 flypyxh/WindInputHarmony（MPL-2.0）。

import { ItemValues } from './ItemValues';
import { SectionItems, SettingItem, SettingPage, SettingsManifestData } from './SettingsManifest';

// ── 首页 ───────────────────────────────────────────────────────

/** 首页分段（SEGMENT_TITLES）：段 id 与标题 */
export class SegmentTitle {
  id: string;
  title: string;

  constructor(id: string, title: string) {
    this.id = id;
    this.title = title;
  }
}

export const SEGMENT_TITLES: SegmentTitle[] = [
  new SegmentTitle('shared', '小鹤功能'),
  new SegmentTitle('tail', '其他'),
];

/** 某页前 4 个分组名（首页大多数行的摘要） */
export function sectionList(manifest: SettingsManifestData, pageId: string): string {
  return manifest.sectionsOf(pageId).map((s: SectionItems) => s.name).filter((n: string) => n.length > 0)
    .slice(0, 4).join(' · ');
}

/** 首页「开始使用」以外每一行摘要需要的运行时状态 */
export class HomeSummaryState {
  activeSchema: string | null = null;
  enabledSchemas: number = -1;
  slowSwitching: string | null = null;
  todayChars: number | null = null;
  versionName: string = '';
}

/** 首页每一行的摘要：关于页给出版本，其余列出前几张卡片的名字 */
export function pageSummary(manifest: SettingsManifestData, page: SettingPage, values: ItemValues,
  st: HomeSummaryState): string {
  if (page.id === 'about') {
    return '版本 ' + st.versionName;
  }
  return sectionList(manifest, page.id);
}

// ── 一级页与二级页 ─────────────────────────────────────────────

/** 一页里看得见的分组：项要能显示（键受支持、依赖开关开着），空组不列 */
export function visibleSections(manifest: SettingsManifestData, pageId: string, values: ItemValues): SectionItems[] {
  const out: SectionItems[] = [];
  for (const s of manifest.sectionsOf(pageId)) {
    const items = s.items.filter((it: SettingItem) => values.available(it) && values.visible(it, manifest.items));
    if (items.length > 0) {
      out.push(new SectionItems(s.name, items));
    }
  }
  return out;
}

/** 一组的全部清单项（不看依赖开关，看不看得见都算） */
export function sectionItems(manifest: SettingsManifestData, pageId: string, section: string): SettingItem[] {
  for (const s of manifest.sectionsOf(pageId)) {
    if (s.name === section) {
      return s.items;
    }
  }
  return [];
}

/**
 * 二级入口的摘要。组里打头是与组同名的总开关时写现在的状态：关着写「未开启」，
 * 开着列出打开了的子项；否则列出组里前三项标题。
 */
export function sectionSummary(name: string, items: SettingItem[], values: ItemValues): string {
  const first = items.length > 0 ? items[0] : null;
  if (first !== null && first.type === 'toggle' && first.title === name) {
    if (!values.bool(first)) {
      return '未开启';
    }
    const on = items.slice(1).filter((it: SettingItem) => it.type === 'toggle' && values.bool(it));
    if (on.length === 0) {
      return '已开启';
    }
    const head = on.slice(0, 3).map((it: SettingItem) => it.title).join(' · ');
    return on.length > 3 ? head + ' 等 ' + on.length + ' 项' : head;
  }
  return items.slice(0, 3).map((it: SettingItem) => it.title).join(' · ');
}

/** 一组按 card 再分卡，保持首次出现的顺序；null 卡名记为 '' */
export function groupByCard(items: SettingItem[]): SectionItems[] {
  const map = new Map<string, SettingItem[]>();
  for (const it of items) {
    const k = it.card ?? '';
    const list = map.get(k);
    if (list === undefined) {
      map.set(k, [it]);
    } else {
      list.push(it);
    }
  }
  const out: SectionItems[] = [];
  map.forEach((list: SettingItem[], k: string) => {
    out.push(new SectionItems(k, list));
  });
  return out;
}

/** 本页恢复默认时最多列出几项的名字 */
export const RESET_LIST_MAX: number = 5;

/** 标题栏「恢复默认」确认框的正文 */
export function pageResetText(changed: SettingItem[]): string {
  const names = changed.slice(0, RESET_LIST_MAX).map((it: SettingItem) => it.title).join('、') +
    (changed.length > RESET_LIST_MAX ? ' 等' : '');
  return '本页改过的 ' + changed.length + ' 项回到默认值：' + names + '。';
}

/** 滑块行右侧的当前值 */
export function intValueText(value: number, unit: string | null): string {
  return unit !== null ? value + ' ' + unit : value.toString();
}

// ── 应用市场 ───────────────────────────────────────────────────

/** 「在应用市场中查看」打开的本应用详情页 */
export const APP_MARKET_URI: string = 'store://appgallery.huawei.com/app/detail?id=cc.flypy.hime';

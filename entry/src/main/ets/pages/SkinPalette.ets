/**
 * 键盘「配色」层：只描述日夜色值与图片资源，不含任何布局或键位。
 * 纯 JSON 可序列化；图片用资源名字符串，渲染层统一解析为 $r('app.media.<name>')。
 * 前景/背景均为「图片优先、色值兜底」：image 非 null 时 color 自动不显。
 */

import { KeySlot } from './KeyboardLayout';

export interface Offset4 {
  top: number;
  bottom: number;
  left: number;
  right: number;
}

export interface ImageSpec {
  /** resources/base/media 下的资源名（不含扩展名） */
  name: string;
  /** 相对键帽边界的四向偏移 vp */
  offset: Offset4;
}

export interface PaintSpec {
  /** 色值；image 非 null 时不显 */
  color: string;
  /** 前景或背景图片；非 null 时覆盖 color */
  image: ImageSpec | null;
}

export interface KeySlotPaint {
  fg: PaintSpec;
  hintFg: PaintSpec;
  bg: PaintSpec;
  highlightBg: PaintSpec;
  pressedFg: PaintSpec;
  pressedBg: PaintSpec;
  /** 按下时键上方的动画/气泡图片，null 表示不用 */
  pressedOverlay: ImageSpec | null;
}

export interface KeyOverride {
  id: string;
  fg: PaintSpec | null;
  hintFg: PaintSpec | null;
  bg: PaintSpec | null;
  highlightBg: PaintSpec | null;
  pressedFg: PaintSpec | null;
  pressedBg: PaintSpec | null;
  pressedOverlay: ImageSpec | null;
}

export interface SlotMap {
  letter: KeySlotPaint;
  function: KeySlotPaint;
  space: KeySlotPaint;
  enter: KeySlotPaint;
  shift: KeySlotPaint;
  backspace: KeySlotPaint;
  symbol: KeySlotPaint;
  symbolPad: KeySlotPaint;
  num: KeySlotPaint;
}

export interface PaletteDef {
  id: string;
  dark: boolean;
  /** 三层键盘区背景：base 覆盖从头到尾，middle 状态栏可覆盖到底栏，top 字母区 */
  layerBase: PaintSpec;
  layerMiddle: PaintSpec;
  layerTop: PaintSpec;
  statusBg: PaintSpec;
  candidateBg: PaintSpec;
  candidateFirstBg: PaintSpec;
  candidateFg: PaintSpec;
  candidateFirstFg: PaintSpec;
  candidateHintFg: PaintSpec;
  preeditFg: PaintSpec;
  gestureBar: string;
  slots: SlotMap;
  /** 单键覆盖（含前景图片四向偏移的单独调整） */
  overrides: KeyOverride[];
}

function off(top: number, bottom: number, left: number, right: number): Offset4 {
  return { top: top, bottom: bottom, left: left, right: right };
}

function color(c: string): PaintSpec {
  return { color: c, image: null };
}

function image(name: string, o: Offset4): PaintSpec {
  return { color: '', image: { name: name, offset: o } };
}

function slot(
  fg: PaintSpec,
  hintFg: PaintSpec,
  bg: PaintSpec,
  pressedBg: PaintSpec
): KeySlotPaint {
  return {
    fg: fg,
    hintFg: hintFg,
    bg: bg,
    highlightBg: color(''),
    pressedFg: fg,
    pressedBg: pressedBg,
    pressedOverlay: null
  };
}

const ZERO: Offset4 = off(0, 0, 0, 0);

function emptyOverride(id: string): KeyOverride {
  return {
    id: id,
    fg: null,
    hintFg: null,
    bg: null,
    highlightBg: null,
    pressedFg: null,
    pressedBg: null,
    pressedOverlay: null
  };
}

export const DAY_PALETTE: PaletteDef = {
  id: 'danran_day',
  dark: false,
  // 键区保持淡蓝底；图标栏/候选栏用系统底栏同色中性灰，便于和键区区分
  layerBase: color('#E5EAF3'),
  layerMiddle: color('#E5EAF3'),
  layerTop: color('#E5EAF3'),
  statusBg: color('#E3E4E6'),
  candidateBg: color('#E3E4E6'),
  candidateFirstBg: color(''),
  candidateFg: color('#666666'),
  candidateFirstFg: color('#D75642'),
  candidateHintFg: color('#7B8987'),
  preeditFg: color('#7B8987'),
  gestureBar: '#B4BCC8',
  slots: {
    letter: slot(color('#1B2927'), color('#7B8987'), image('key', ZERO), image('key_ax', ZERO)),
    function: slot(color('#1B2927'), color('#7B8987'), image('gnb', ZERO), image('gnb_ax', ZERO)),
    space: slot(color('#1B2927'), color('#7B8987'), image('kgb', ZERO), image('kgb_ax', ZERO)),
    enter: slot(color('#FAFAFA'), color('#7B8987'), image('hcb', ZERO), image('hcb_ax', ZERO)),
    shift: slot(color('#1B2927'), color('#7B8987'), image('gnb', ZERO), image('gnb_ax', ZERO)),
    backspace: slot(color('#1B2927'), color('#7B8987'), image('gnb', ZERO), image('gnb_ax', ZERO)),
    symbol: slot(color('#1B2927'), color('#7B8987'), image('gnb', ZERO), image('gnb_ax', ZERO)),
    symbolPad: slot(color('#1B2927'), color('#7B8987'), image('bdb', ZERO), image('bdb_ax', ZERO)),
    num: slot(color('#1B2927'), color('#7B8987'), image('bdb', ZERO), image('bdb_ax', ZERO))
  },
  overrides: []
};

export const NIGHT_PALETTE: PaletteDef = {
  id: 'danran_night',
  dark: true,
  // 夜间键区深蓝黑；图标栏/候选栏用系统底栏同色中性深灰，与键区拉开层次
  layerBase: color('#141925'),
  layerMiddle: color('#141925'),
  layerTop: color('#141925'),
  statusBg: color('#242424'),
  candidateBg: color('#242424'),
  candidateFirstBg: color(''),
  candidateFg: color('#AAAAAA'),
  candidateFirstFg: color('#FFB5B0'),
  candidateHintFg: color('#BDBABE'),
  preeditFg: color('#888888'),
  gestureBar: '#3A3D40',
  slots: {
    // 夜间按下高亮图 *_ax_ye 已在资源中注册，此前 pressedBg 误写成常态图导致按下无反馈
    letter: slot(color('#FAFAFA'), color('#BDBABE'), image('bdb_ye', ZERO), image('bdb_ax_ye', ZERO)),
    function: slot(color('#FAFAFA'), color('#BDBABE'), image('gnb_ye', ZERO), image('gnb_ax_ye', ZERO)),
    space: slot(color('#FAFAFA'), color('#BDBABE'), image('kgb_ye', ZERO), image('kgb_ax_ye', ZERO)),
    enter: slot(color('#FAFAFA'), color('#BDBABE'), image('hcb_ye', ZERO), image('hcb_ye', ZERO)),
    shift: slot(color('#FAFAFA'), color('#BDBABE'), image('gnb_ye', ZERO), image('gnb_ax_ye', ZERO)),
    backspace: slot(color('#FAFAFA'), color('#BDBABE'), image('gnb_ye', ZERO), image('gnb_ax_ye', ZERO)),
    symbol: slot(color('#FAFAFA'), color('#BDBABE'), image('gnb_ye', ZERO), image('gnb_ax_ye', ZERO)),
    symbolPad: slot(color('#FAFAFA'), color('#BDBABE'), image('bdb_ye', ZERO), image('bdb_ax_ye', ZERO)),
    num: slot(color('#FAFAFA'), color('#BDBABE'), image('bdb_ye', ZERO), image('bdb_ax_ye', ZERO))
  },
  overrides: []
};

/** 顶栏与功能位图标按日夜成套映射，供渲染层解析。 */
export interface TopIcons {
  open: string;
  cn: string;
  en: string;
  clip: string;
  urf: string;
  day: string;
  hide: string;
  back: string;
  space: string;
  dy: string;
  caps: string;
  shiftEn: string;
  dx: string;
  hs: string;
  hc: string;
  esc: string;
}

export const DAY_ICONS: TopIcons = {
  open: 'vt_open',
  cn: 'vt_cn',
  en: 'vt_en',
  clip: 'vt_clip',
  urf: 'vt_urf',
  day: 'vt_day',
  hide: 'vt_hide',
  back: 'tb_fh',
  space: '',
  dy: 'tb_dy',
  caps: 'tb_caps',
  shiftEn: 'tb_en',
  dx: 'tb_dx',
  hs: 'tb_hs',
  hc: 'tb_hc',
  esc: 'tb_esc'
};

export const NIGHT_ICONS: TopIcons = {
  open: 'vt_open_ye',
  cn: 'vt_cn_ye',
  en: 'vt_en_ye',
  clip: 'vt_clip_ye',
  urf: 'vt_urf_ye',
  day: 'vt_day_ye',
  hide: 'vt_hide_ye',
  back: 'tb_fh_ye',
  space: '',
  dy: 'tb_dy_ye',
  caps: 'tb_caps_ye',
  shiftEn: 'tb_en_ye',
  dx: 'tb_dx_ye',
  hs: 'tb_hs_ye',
  hc: 'tb_hc_ye',
  esc: 'tb_esc_ye'
};

/** 顶栏功能位：顺序即显示顺序，增减只改本数组；icon 为空时按 label 显示文字。 */
export interface TopBarItem {
  id: string;
  label: string;
  icon: string;
}

/** hide/open 是右端固定按钮位，不在此增减列表内，由渲染层推到最右侧对齐系统底栏。 */
export const TOP_BAR_ITEMS: TopBarItem[] = [
  { id: 'menu', label: '☰', icon: '' },
  { id: 'cn', label: '中', icon: 'cn' },
  { id: 'clip', label: '剪', icon: 'clip' },
  { id: 'day', label: '夜', icon: 'day' }
];

export const TOP_EXPAND_ITEM: TopBarItem = {
  id: 'open', label: '展开', icon: 'open'
};

/** 辅键盘右上返回（↗）与平板底栏返回（↖）两个不同图形位。 */
export const BACK_ICON_DAY: string = 'tb_fh';
export const BACK_ICON_NIGHT: string = 'tb_fh_ye';
export const BOTTOM_BACK_ICON_DAY: string = 'vt_back';
export const BOTTOM_BACK_ICON_NIGHT: string = 'vt_back_ye';

/** 按图标键取日夜资源名；空串表示无图，走文字兜底。 */
export function iconOf(icons: TopIcons, key: string): string {
  switch (key) {
    case 'cn': return icons.cn;
    case 'en': return icons.en;
    case 'clip': return icons.clip;
    case 'urf': return icons.urf;
    case 'day': return icons.day;
    case 'hide': return icons.hide;
    case 'open': return icons.open;
    case 'back': return icons.back;
    case 'space': return icons.space;
    case 'dy': return icons.dy;
    case 'caps': return icons.caps;
    case 'shiftEn': return icons.shiftEn;
    case 'dx': return icons.dx;
    case 'hs': return icons.hs;
    case 'hc': return icons.hc;
    case 'esc': return icons.esc;
    default: return '';
  }
}

function slotOf(p: PaletteDef, slotKey: KeySlot): KeySlotPaint {
  switch (slotKey) {
    case 'letter': return p.slots.letter;
    case 'function': return p.slots.function;
    case 'space': return p.slots.space;
    case 'enter': return p.slots.enter;
    case 'shift': return p.slots.shift;
    case 'backspace': return p.slots.backspace;
    case 'symbol': return p.slots.symbol;
    case 'symbolPad': return p.slots.symbolPad;
    case 'num': return p.slots.num;
    default: return p.slots.letter;
  }
}

export function resolveSlot(p: PaletteDef, id: string, slotKey: KeySlot): KeySlotPaint {
  for (let i = 0; i < p.overrides.length; i++) {
    const ov = p.overrides[i];
    if (ov.id === id) {
      const base = slotOf(p, slotKey);
      return {
        fg: ov.fg === null ? base.fg : ov.fg,
        hintFg: ov.hintFg === null ? base.hintFg : ov.hintFg,
        bg: ov.bg === null ? base.bg : ov.bg,
        highlightBg: ov.highlightBg === null ? base.highlightBg : ov.highlightBg,
        pressedFg: ov.pressedFg === null ? base.pressedFg : ov.pressedFg,
        pressedBg: ov.pressedBg === null ? base.pressedBg : ov.pressedBg,
        pressedOverlay: ov.pressedOverlay === null ? base.pressedOverlay : ov.pressedOverlay
      };
    }
  }
  return slotOf(p, slotKey);
}

export function makeOverride(id: string): KeyOverride {
  return emptyOverride(id);
}

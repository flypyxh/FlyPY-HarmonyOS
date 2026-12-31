/**
 * 键盘「架构」层：只描述分区、布局、按键功能与语义槽位，不含任何色值或图片。
 * 纯 JSON 可序列化数据；换配色不需要改本文件。
 */

export type KeySlot =
  | 'letter'
  | 'function'
  | 'space'
  | 'enter'
  | 'shift'
  | 'backspace'
  | 'symbol'
  | 'symbolPad'
  | 'num';

export type GestureKind =
  | 'char'
  /** 固定字符直通上屏，不进 core 智能标点 */
  | 'rawChar'
  /** 辅键盘/表情符号上屏（点击回主键盘、长按或上滑锁定本页） */
  | 'symbolChar'
  /** 成对符号一次上屏、光标居中（点击回主键盘、长按或上滑锁定本页） */
  | 'pair'
  | 'punct'
  | 'code'
  | 'candidate'
  /** 直接按候选原生序号上屏（0=首选，1=次选） */
  | 'candidatePick'
  | 'layer'
  /** 由主键盘下滑进入辅键盘，value=层 id */
  | 'symbolLayer'
  | 'shift'
  | 'theme'
  | 'candidateMode'
  | 'preeditMode'
  | 'expand'
  | 'editor'
  | 'undoCommit'
  | 'repeatCommit'
  | 'deleteLine'
  | 'restoreLine'
  | 'swipeDelete'
  | 'restoreDelete'
  | 'moveCursor'
  | 'toggleChinese'
  /** 便捷功能引导入口占位（金额计算/日期等后续接） */
  | 'convenience'
  /** 功能键盘页 4×4 菜单项，value=功能名 */
  | 'func'
  /** 打开自有剪贴板历史面板 */
  | 'clipboard'
  | 'none';

export interface GestureAction {
  kind: GestureKind;
  /** 字符、命令字、层名、编辑动作名、候选序号、光标步长等 */
  value: string;
  /** punct 有候选时的阈值（2=句号需≥2候选选次选，3=逗号需≥3候选选三选） */
  alt: number;
}

export interface KeyActions {
  tap?: GestureAction;
  doubleTap?: GestureAction;
  swipeUp?: GestureAction;
  longPress?: GestureAction;
  swipeDown?: GestureAction;
  swipeLeft?: GestureAction;
  swipeRight?: GestureAction;
}

export interface KeyDef {
  id: string;
  slot: KeySlot;
  /** 行内宽度权重（layoutWeight） */
  weight: number;
  label: string;
  hint: string;
  actions: KeyActions;
}

export interface RowDef {
  leadWeight: number;
  tailWeight: number;
  keys: KeyDef[];
}

export interface LayoutDef {
  id: string;
  topHeight: number;
  rowHeight: number;
  letterRows: RowDef[];
  letterRowsEn: RowDef[];
  numRows: RowDef[];
  zhSymbolRows: RowDef[];
  enSymbolRows: RowDef[];
  emojiRows: RowDef[];
  specialRows: RowDef[];
  functionRows: RowDef[];
  bottomVisibleOnPhone: boolean;
}

function act(kind: GestureKind, value: string, alt: number): GestureAction {
  return { kind: kind, value: value, alt: alt };
}

function letterKey(ch: string, hint: string, down: GestureAction | undefined): KeyDef {
  return {
    id: 'k_' + ch,
    slot: 'letter',
    weight: 10,
    label: ch,
    hint: hint,
    actions: {
      tap: act('char', ch, 0),
      swipeUp: act('rawChar', hint, 0),
      longPress: act('rawChar', hint, 0),
      swipeDown: down
    }
  };
}

const R1: string[] = ['q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p'];
const R2: string[] = ['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l'];
const R3: string[] = ['z', 'x', 'c', 'v', 'b', 'n', 'm'];
const H1: string[] = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0'];
/** 中文上档：全选 + 混合中英文标点 */
const H2_CN: string[] = ['☑', '*', '/', '；', '！', '-', '#', '+', '@'];
const H3_CN: string[] = ['Ψ', '✁', '❐', '▣', '_', '、', '：'];
/** 英文上档：全英文标点，Z 为单纯反引号 */
const H2_EN: string[] = ['☑', '*', '/', ';', '!', '-', '#', '+', '@'];
const H3_EN: string[] = ['`', '✁', '❐', '▣', '_', '\\', ':'];

/**
 * 字母键下滑符号预设（默认）：仅作为自定义符号的预置值，以后由设置界面可调。
 * 已定义的下滑功能键（shift/回删/空格/回车/Z 的 Tab/X 剪贴/C 中文符号/V 英文符号/B 表情/N 特殊）
 * 不在此表覆盖；主键盘默认不显示这些下滑符号提示，另设可显键盘时再展示。
 */
const SWIPE_DOWN_CN: string[][] = [
  ['k_q', '['], ['k_w', ']'], ['k_e', '%'], ['k_r', '&'], ['k_t', '<'],
  ['k_y', '>'], ['k_u', '"'], ['k_i', "'"], ['k_o', '('], ['k_p', ')'],
  ['k_a', '——'], ['k_s', '……'], ['k_d', '$'], ['k_f', '《'], ['k_g', '》'],
  ['k_h', '“'], ['k_j', '”'], ['k_k', '（'], ['k_l', '）'], ['k_m', '→']
];
const SWIPE_DOWN_EN: string[][] = [
  ['k_q', '['], ['k_w', ']'], ['k_e', '%'], ['k_r', '&'], ['k_t', '<'],
  ['k_y', '>'], ['k_u', '"'], ['k_i', "'"], ['k_o', '('], ['k_p', ')'],
  ['k_a', '—'], ['k_s', '…'], ['k_d', '$'], ['k_f', '¥'], ['k_g', '~'],
  ['k_h', '{'], ['k_j', '}'], ['k_k', '^'], ['k_l', '|'], ['k_m', '→']
];

/** 仅给未定义 swipeDown 的字母键补默认下滑符号，不覆盖已定义的功能键 */
function applyDefaultSwipeDown(keys: KeyDef[], zh: boolean): void {
  const table: string[][] = zh ? SWIPE_DOWN_CN : SWIPE_DOWN_EN;
  for (let i = 0; i < keys.length; i++) {
    const key = keys[i];
    if (key.actions.swipeDown !== undefined) {
      continue;
    }
    for (let j = 0; j < table.length; j++) {
      if (table[j][0] === key.id) {
        key.actions.swipeDown = act('rawChar', table[j][1], 0);
        break;
      }
    }
  }
}

function buildLetterRows(zh: boolean): RowDef[] {
  const h2: string[] = zh ? H2_CN : H2_EN;
  const h3: string[] = zh ? H3_CN : H3_EN;
  const r1: KeyDef[] = [];
  for (let i = 0; i < R1.length; i++) {
    r1.push(letterKey(R1[i], H1[i], undefined));
  }
  const r2: KeyDef[] = [];
  for (let i = 0; i < R2.length; i++) {
    r2.push(letterKey(R2[i], h2[i], undefined));
  }
  for (let i = 0; i < r2.length; i++) {
    const id = r2[i].id;
    if (id === 'k_a') {
      r2[i].actions.swipeUp = act('editor', 'SELECT_ALL', 0);
      r2[i].actions.longPress = act('editor', 'SELECT_ALL', 0);
    }
  }
  const r3: KeyDef[] = [];
  r3.push({
    id: 'shift',
    slot: 'shift',
    weight: 14,
    label: '⇧',
    hint: '',
    actions: {
      tap: act('shift', '', 0),
      swipeUp: act('candidateMode', 'toggleFloating', 0),
      longPress: act('theme', 'toggle', 0),
      swipeDown: act('editor', 'SELECT_LINE', 0)
    }
  });
  for (let i = 0; i < R3.length; i++) {
    let down: GestureAction | undefined = undefined;
    if (R3[i] === 'x') {
      down = act('symbolLayer', 'clip', 0);
    } else if (R3[i] === 'c') {
      down = act('symbolLayer', 'zhSymbol', 0);
    } else if (R3[i] === 'v') {
      down = act('symbolLayer', 'enSymbol', 0);
    } else if (R3[i] === 'b') {
      down = act('symbolLayer', 'emoji', 0);
    } else if (R3[i] === 'n') {
      down = act('symbolLayer', 'special', 0);
    }
    r3.push(letterKey(R3[i], h3[i], down));
  }
  for (let i = 0; i < r3.length; i++) {
    const id = r3[i].id;
    if (id === 'k_z') {
      if (zh) {
        // 中文 Ψ 通配符：送反引号进编码窗，由回车上屏
        r3[i].actions.swipeUp = act('char', '`', 0);
        r3[i].actions.longPress = act('char', '`', 0);
      }
      r3[i].actions.swipeDown = act('editor', 'TAB', 0);
    } else if (id === 'k_x') {
      r3[i].actions.swipeUp = act('editor', 'CUT', 0);
      r3[i].actions.longPress = act('editor', 'CUT', 0);
    } else if (id === 'k_c') {
      r3[i].actions.swipeUp = act('editor', 'COPY', 0);
      r3[i].actions.longPress = act('editor', 'COPY', 0);
    } else if (id === 'k_v') {
      r3[i].actions.swipeUp = act('editor', 'PASTE', 0);
      r3[i].actions.longPress = act('editor', 'PASTE', 0);
    }
  }
  r3.push({
    id: 'backspace',
    slot: 'backspace',
    weight: 14,
    label: '⌫',
    hint: '',
    actions: {
      tap: act('code', 'backspace', 0),
      swipeUp: act('undoCommit', '', 0),
      longPress: act('code', 'repeatBackspace', 0),
      swipeDown: act('deleteLine', '', 0),
      swipeLeft: act('swipeDelete', '', 0),
      swipeRight: act('restoreDelete', '', 0)
    }
  });
  applyDefaultSwipeDown(r1, zh);
  applyDefaultSwipeDown(r2, zh);
  applyDefaultSwipeDown(r3, zh);
  return [
    { leadWeight: 0, tailWeight: 0, keys: r1 },
    { leadWeight: 5, tailWeight: 5, keys: r2 },
    { leadWeight: 0, tailWeight: 0, keys: r3 },
    {
      leadWeight: 0,
      tailWeight: 0,
      keys: [
        {
          id: 'num',
          slot: 'function',
          weight: 16,
          label: 'ϟ12',
          hint: '',
          actions: {
            tap: act('layer', 'num', 0),
            longPress: act('layer', 'function', 0)
          }
        },
        {
          id: 'period',
          slot: 'symbol',
          weight: 16,
          label: zh ? '。' : '.',
          hint: zh ? '？' : '?',
          actions: {
            tap: act('punct', '.', 1),
            swipeUp: act('rawChar', zh ? '？' : '?', 0),
            longPress: act('rawChar', zh ? '？' : '?', 0)
          }
        },
        {
          id: 'space',
          slot: 'space',
          weight: 36,
          label: zh ? '中文' : 'En',
          hint: '',
          actions: {
            tap: act('code', 'space', 0),
            swipeUp: act('expand', '', 0),
            longPress: act('toggleChinese', '', 0),
            swipeLeft: act('moveCursor', '-1', 0),
            swipeRight: act('moveCursor', '1', 0)
          }
        },
        {
          id: 'comma',
          slot: 'symbol',
          weight: 16,
          label: zh ? '，' : ',',
          hint: '=',
          actions: {
            tap: act('punct', ',', 2),
            // 中文逗号上滑 = 便捷引导入口；英文逗号上滑出等号；长按出等号
            swipeUp: zh ? act('convenience', '', 0) : act('rawChar', '=', 0),
            longPress: act('rawChar', '=', 0)
          }
        },
        {
          id: 'enter',
          slot: 'enter',
          weight: 16,
          label: '↵',
          hint: '',
          actions: {
            tap: act('code', 'enter', 0),
            swipeUp: act('repeatCommit', '', 0),
            longPress: act('char', '\n', 0),
            swipeDown: act('restoreLine', '', 0)
          }
        }
      ]
    }
  ];
}

function buildNumRows(): RowDef[] {
  const defs: string[][] = [
    ['+', '1', '2', '3', '返回'],
    ['-', '4', '5', '6', '=?'],
    ['*', '7', '8', '9', ''],
    ['/', ',', '0', '.', '']
  ];
  const hints: string[][] = [
    ['@', '', '', '', ''],
    ['%', '', '', '', ''],
    ['#', '', '', '', ''],
    [':', '¥', '$', '€', '']
  ];
  const out: RowDef[] = [];
  for (let r = 0; r < defs.length; r++) {
    const keys: KeyDef[] = [];
    for (let c = 0; c < defs[r].length; c++) {
      const main = defs[r][c];
      const hint = hints[r][c];
      if (c === 4 && r === 2) {
        keys.push({
          id: 'num_backspace',
          slot: 'backspace',
          weight: 20,
          label: '⌫',
          hint: hint,
          actions: {
            tap: act('code', 'backspace', 0),
            swipeUp: act('undoCommit', '', 0),
            longPress: act('code', 'repeatBackspace', 0),
            swipeDown: act('deleteLine', '', 0),
            swipeLeft: act('swipeDelete', '', 0),
            swipeRight: act('restoreDelete', '', 0)
          }
        });
      } else if (c === 4 && r === 3) {
        keys.push({
          id: 'num_enter',
          slot: 'enter',
          weight: 20,
          label: '↵',
          hint: hint,
          actions: {
            tap: act('code', 'enter', 0),
            swipeUp: act('repeatCommit', '', 0),
            longPress: act('char', '\n', 0),
            swipeDown: act('restoreLine', '', 0)
          }
        });
      } else if (c === 4 && r === 0) {
        keys.push({
          id: 'num_close',
          slot: 'function',
          weight: 20,
          label: main,
          hint: hint,
          actions: { tap: act('layer', 'letter', 0) }
        });
      } else if (c === 4 && r === 1) {
        keys.push({
          id: 'num_dy',
          slot: 'function',
          weight: 20,
          label: main,
          hint: hint,
          actions: {
            tap: act('convenience', '', 0),
            doubleTap: act('rawChar', '=', 0)
          }
        });
      } else {
        const numActions: KeyActions = { tap: act('char', main, 0) };
        if (hint.length > 0) {
          // 数字键上档符号：上滑与长按直通上屏（与主键盘字母键上档一致）
          numActions.swipeUp = act('rawChar', hint, 0);
          numActions.longPress = act('rawChar', hint, 0);
        }
        keys.push({
          id: 'num_' + r + '_' + c,
          slot: 'num',
          weight: 20,
          label: main,
          hint: hint,
          actions: numActions
        });
      }
    }
    out.push({ leadWeight: 0, tailWeight: 0, keys: keys });
  }
  return out;
}

const CN_SYMBOL_ROWS: string[][] = [
  ['＃', '＆', '￥', '……', '——', '·', '返回'],
  ['＊', '%', '＜', '＞', '〔〕', '“”', '‘’'],
  ['【】', '｛｝', '「」', '『』', '（）', '《》', '〈〉'],
  ['＝', '＋', '－', '×', '÷', '～', '回删']
];
const CN_PAIRS: string[] = [
  '〔〕', '“”', '‘’', '【】', '｛｝', '「」', '『』', '（）', '《》', '〈〉'
];
const EN_SYMBOL_ROWS: string[][] = [
  ['#', '&', '$', '`', '^', '—', '返回'],
  ['_', '%', '<', '>', '"', "'", '|'],
  ['{', '}', '[', ']', '(', ')', '\\'],
  ['¢', '฿', '£', '€', '¥', '~', '回删']
];
const EMOJI_ROWS: string[][] = [
  ['😍', '😘', '🥰', '🤣', '😭', '😂', '返回'],
  ['😏', '😣', '🙄', '🤔', '😊', '🤭', '😱'],
  ['🌧', '🌹', '🍺️', '🍚', '🍉', '🎂', '💣'],
  ['🙏', '👏', '🖕', '🤟', '👌', '👍', '回删']
];
const SPECIAL_ROWS: string[][] = [
  ['☰', '☐', '⌫', '⤶', '⤴', '⤵', '返回'],
  ['⎵', '☑', '✁', '❐', '▣', '⏍', 'Ψ'],
  ['⌒', '☩', 'ϟ', '✧', '↶', '↷', '◑'],
  ['♪', '♫', '♬', '❅', '✓', '✗', '回删']
];
/** 功能键盘页 4×4：符号在上、文字在下；symbol 填默认态，运行时按功能状态动态替换 */
interface FunctionDef {
  label: string;
  symbol: string;
  action: string;
}
const FUNCTION_ROWS: FunctionDef[][] = [
  [
    { label: '音效', symbol: '❅', action: 'sound' },
    { label: '简繁', symbol: '·汉·', action: 's2t' },
    { label: '键盘', symbol: '日', action: 'keyboard' },
    { label: '', symbol: '↗', action: 'back' }
  ],
  [
    { label: '震动', symbol: '#', action: 'vibrate' },
    { label: '全半', symbol: '◐', action: 'width' },
    { label: '皮肤', symbol: '▣', action: 'skin' },
    { label: '初学', symbol: '❅', action: 'beginner' }
  ],
  [
    { label: '动画', symbol: '●', action: 'animation' },
    { label: '中英', symbol: '，。', action: 'chinese' },
    { label: '切分', symbol: '❅', action: 'split' },
    { label: '常规', symbol: '❅', action: 'normal' }
  ],
  [
    { label: '设置', symbol: '⚙', action: 'settings' },
    { label: '候选', symbol: '□', action: 'candidate' },
    { label: '暗库', symbol: '◇', action: 'darkLib' },
    { label: '熟手', symbol: '❅', action: 'expert' }
  ]
];

function buildSymbolRows(defs: string[][], prefix: string, pairs: string[]): RowDef[] {
  const out: RowDef[] = [];
  for (let r = 0; r < defs.length; r++) {
    const keys: KeyDef[] = [];
    for (let c = 0; c < defs[r].length; c++) {
      const label = defs[r][c];
      const id = prefix + '_' + r + '_' + c;
      if (label === '返回') {
        keys.push({
          id: id,
          slot: 'function',
          weight: 20,
          label: label,
          hint: '',
          actions: { tap: act('layer', 'letter', 0) }
        });
      } else if (label === '回删') {
        keys.push({
          id: id,
          slot: 'backspace',
          weight: 20,
          label: label,
          hint: '',
          actions: {
            tap: act('code', 'backspace', 0),
            swipeUp: act('undoCommit', '', 0),
            longPress: act('code', 'repeatBackspace', 0),
            swipeDown: act('deleteLine', '', 0),
            swipeLeft: act('swipeDelete', '', 0),
            swipeRight: act('restoreDelete', '', 0)
          }
        });
      } else {
        let kind: GestureKind = 'symbolChar';
        for (let p = 0; p < pairs.length; p++) {
          if (pairs[p] === label) {
            kind = 'pair';
            break;
          }
        }
        keys.push({
          id: id,
          slot: 'symbolPad',
          weight: 20,
          label: label,
          hint: '',
          actions: {
            tap: act(kind, label, 0),
            swipeUp: act(kind, label, 0),
            longPress: act(kind, label, 0)
          }
        });
      }
    }
    out.push({ leadWeight: 0, tailWeight: 0, keys: keys });
  }
  return out;
}

/** 功能键盘页 4×4：符号在上、文字在下；symbol 填默认态，运行时按功能状态动态替换。
 *  列宽口径：5 个空白列与 4 个功能列交替排布（空白 12% ×5 + 功能 10% ×4 = 100%），
 *  两端及功能列之间均等留白，空白列透明且不响应点击。 */
/** 功能键盘 4 列功能每列占 12.5%、5 列空白每列占 10%（均放大 2 倍取整数权重：25 / 20，比例不变）。 */
function buildFunctionRows(): RowDef[] {
  const out: RowDef[] = [];
  for (let r = 0; r < FUNCTION_ROWS.length; r++) {
    const keys: KeyDef[] = [];
    for (let c = 0; c <= FUNCTION_ROWS[r].length; c++) {
      keys.push({
        id: 'func_gap_' + r.toString() + '_' + c.toString(),
        slot: 'function',
        weight: 20,
        label: '',
        hint: '',
        actions: {}
      });
      if (c < FUNCTION_ROWS[r].length) {
        const def = FUNCTION_ROWS[r][c];
        const isBack = def.action === 'back';
        keys.push({
          id: 'func_' + r.toString() + '_' + c.toString(),
          slot: isBack ? 'function' : 'symbol',
          weight: 25,
          label: def.label,
          hint: def.symbol,
          actions: { tap: act('func', def.action, 0) }
        });
      }
    }
    out.push({ leadWeight: 0, tailWeight: 0, keys: keys });
  }
  return out;
}

export const DEFAULT_LAYOUT: LayoutDef = {
  id: 'default_xh',
  topHeight: 44,
  rowHeight: 54,
  letterRows: buildLetterRows(true),
  letterRowsEn: buildLetterRows(false),
  numRows: buildNumRows(),
  zhSymbolRows: buildSymbolRows(CN_SYMBOL_ROWS, 'zhs', CN_PAIRS),
  enSymbolRows: buildSymbolRows(EN_SYMBOL_ROWS, 'ens', []),
  emojiRows: buildSymbolRows(EMOJI_ROWS, 'emo', []),
  specialRows: buildSymbolRows(SPECIAL_ROWS, 'spc', []),
  functionRows: buildFunctionRows(),
  bottomVisibleOnPhone: false
};

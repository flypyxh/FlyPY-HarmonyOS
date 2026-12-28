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
  | 'symbol';

export type GestureKind =
  | 'char'
  | 'punct'
  | 'code'
  | 'candidate'
  | 'layer'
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
  | 'none';

export interface GestureAction {
  kind: GestureKind;
  /** 字符、命令字、层名、编辑动作名、候选序号、光标步长等 */
  value: string;
  /** punct 有候选时的候选序号（0=次选，1=三选） */
  alt: number;
}

export interface KeyActions {
  tap?: GestureAction;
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
  numRows: RowDef[];
  bottomVisibleOnPhone: boolean;
}

function act(kind: GestureKind, value: string, alt: number): GestureAction {
  return { kind: kind, value: value, alt: alt };
}

function letterKey(ch: string, hint: string): KeyDef {
  return {
    id: 'k_' + ch,
    slot: 'letter',
    weight: 10,
    label: ch,
    hint: hint,
    actions: {
      tap: act('char', ch, 0),
      swipeUp: act('char', hint, 0),
      longPress: act('char', hint, 0)
    }
  };
}

const R1: string[] = ['q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p'];
const R2: string[] = ['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l'];
const R3: string[] = ['z', 'x', 'c', 'v', 'b', 'n', 'm'];
const H1: string[] = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0'];
const H2: string[] = ['☑', '*', '/', ';', '!', '-', '#', '+', '@'];
const H3: string[] = ['♀', '✂', '□', '▫', '_', '\\', ':'];

function buildLetterRows(): RowDef[] {
  const r1: KeyDef[] = [];
  for (let i = 0; i < R1.length; i++) {
    r1.push(letterKey(R1[i], H1[i]));
  }
  const r2: KeyDef[] = [];
  for (let i = 0; i < R2.length; i++) {
    r2.push(letterKey(R2[i], H2[i]));
  }
  for (let i = 0; i < r2.length; i++) {
    const id = r2[i].id;
    if (id === 'k_a') {
      r2[i].actions.swipeUp = act('editor', 'SELECT_ALL', 0);
      r2[i].actions.longPress = act('editor', 'SELECT_ALL', 0);
    } else if (id === 'k_x') {
      r2[i].actions.swipeUp = act('editor', 'CUT', 0);
      r2[i].actions.longPress = act('editor', 'CUT', 0);
    } else if (id === 'k_c') {
      r2[i].actions.swipeUp = act('editor', 'COPY', 0);
      r2[i].actions.longPress = act('editor', 'COPY', 0);
    } else if (id === 'k_v') {
      r2[i].actions.swipeUp = act('editor', 'PASTE', 0);
      r2[i].actions.longPress = act('editor', 'PASTE', 0);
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
    r3.push(letterKey(R3[i], H3[i]));
  }
  for (let i = 0; i < r3.length; i++) {
    if (r3[i].id === 'k_z') {
      r3[i].actions.swipeUp = act('char', '`', 0);
      r3[i].actions.longPress = act('char', '`', 0);
      r3[i].actions.swipeDown = act('editor', 'TAB', 0);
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
          weight: 14,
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
          weight: 14,
          label: '。',
          hint: '?',
          actions: {
            tap: act('punct', '.', 1),
            swipeDown: act('editor', 'CUT', 0)
          }
        },
        {
          id: 'space',
          slot: 'space',
          weight: 44,
          label: '中文',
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
          weight: 14,
          label: '，',
          hint: '=',
          actions: {
            tap: act('punct', ',', 2),
            swipeDown: act('editor', 'COPY', 0)
          }
        },
        {
          id: 'enter',
          slot: 'enter',
          weight: 14,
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
    ['+', '1', '2', '3', '↖'],
    ['-', '4', '5', '6', '='],
    ['*', '7', '8', '9', ''],
    ['/', ',', '0', '.', '']
  ];
  const hints: string[][] = [
    ['@', '', '', '', '▣'],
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
          actions: { tap: act('code', 'backspace', 0) }
        });
      } else if (c === 4 && r === 3) {
        keys.push({
          id: 'num_enter',
          slot: 'enter',
          weight: 20,
          label: '↵',
          hint: hint,
          actions: { tap: act('code', 'enter', 0) }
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
      } else {
        keys.push({
          id: 'num_' + r + '_' + c,
          slot: 'num',
          weight: 20,
          label: main,
          hint: hint,
          actions: { tap: act('char', main, 0) }
        });
      }
    }
    out.push({ leadWeight: 0, tailWeight: 0, keys: keys });
  }
  return out;
}

export const DEFAULT_LAYOUT: LayoutDef = {
  id: 'default_xh',
  topHeight: 40,
  rowHeight: 54,
  letterRows: buildLetterRows(),
  numRows: buildNumRows(),
  bottomVisibleOnPhone: false
};

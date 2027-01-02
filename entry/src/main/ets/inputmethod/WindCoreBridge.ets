import nativeBridge, {
  HarmonyCore,
  KeyResult,
  CandidateWindow,
  CandidateUpdate,
  InputStatus,
  EditOp
} from 'libwind_harmony_napi.so';
import { inputMethod, inputMethodEngine, InputMethodExtensionContext } from '@kit.IMEKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { Context, Want } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { preferences, unifiedDataChannel, uniformTypeDescriptor } from '@kit.ArkData';
import { pasteboard } from '@kit.BasicServicesKit';
import { FlypyRpcServer } from '../ipc/FlypyRpcServer';

const CLIP_STORE_NAME: string = 'flypy_clipboard';
const CLIP_STORE_KEY: string = 'clipboard_items';
const CLIP_MAX_ITEMS: number = 20;
const FUNC_STORE_NAME: string = 'flypy_function_state';
const FUNC_STATE_KEY: string = 'switches';

export interface FlypyFrame {
  preedit: string;
  modeLabel: string;
  composing: boolean;
  hasCandidates: boolean;
  page: number;
  totalPages: number;
}

export interface FlypyCandidateItem {
  text: string;
  index: number;
  comment: string;
}

export interface FloatingWindowMetrics {
  w: number;
  h: number;
  vertical: boolean;
}

/** 估算文本在给定字号下的 vp 宽度：ASCII 按窄字符，全角/中文按等宽 */
function estimateTextVp(text: string, fontSize: number): number {
  let w: number = 0;
  for (let i = 0; i < text.length; i++) {
    const code: number = text.charCodeAt(i);
    if (code < 128) {
      w += (code >= 65 && code <= 90) ? fontSize * 0.70 : fontSize * 0.56;
    } else if (code > 0xFFFF) {
      w += fontSize * 1.1;
    } else {
      w += fontSize;
    }
  }
  return w;
}

/** 单条候选在浮窗中的横向占位 vp：序号 12vp + 词条 18vp + 注释 12vp */
function estimateItemVp(item: FlypyCandidateItem): number {
  const seq: number = estimateTextVp((item.index + 1).toString(), 12) + 3;
  const body: number = estimateTextVp(item.text, 18);
  const comment: number = item.comment.length > 0 ? estimateTextVp(item.comment, 12) + 3 : 0;
  return seq + body + comment;
}

/** 浮动候选窗尺寸：宽度随候选实际内容伸缩；横排两候选留 16vp 间距，超过两个改竖排 */
export function floatingWindowMetrics(
  density: number,
  candidates: FlypyCandidateItem[],
  preedit: string = '',
  embed: boolean = false,
  guide: boolean = false
): FloatingWindowMetrics {
  const count: number = candidates.length;
  const vertical: boolean = count > 2;
  const gapVp: number = 16;
  const padVp: number = 18;
  const shown: FlypyCandidateItem[] = candidates.slice(0, vertical ? 5 : 2);
  const preeditVp: number = (!embed && (preedit.length > 0 || guide))
    ? estimateTextVp(preedit.length > 0 ? preedit : (guide ? "'" : ''), 15) + 16 : 0;
  let contentVp: number = 0;
  if (vertical) {
    let maxItem: number = 0;
    for (let i = 0; i < shown.length; i++) {
      maxItem = Math.max(maxItem, estimateItemVp(shown[i]));
    }
    contentVp = Math.max(maxItem, preeditVp);
  } else {
    let sum: number = 0;
    for (let i = 0; i < shown.length; i++) {
      sum += estimateItemVp(shown[i]);
    }
    if (shown.length > 1) {
      sum += gapVp * (shown.length - 1);
    }
    if (guide && count === 0) {
      sum = Math.max(sum, estimateTextVp('1=', 18) + 12);
    }
    contentVp = sum + preeditVp + (preeditVp > 0 ? 6 : 0);
  }
  const w: number = Math.round(Math.max(96, Math.min(320, contentVp + padVp)) * density);
  const lines: number = Math.min(count, 5);
  // 行步进 32vp = 候选字行高约 25 + 行内上下 padding 2×2 + 行底 margin 2；横排单行 38vp。
  const h: number = Math.round((vertical
    ? (preeditVp > 0 ? 25 : 4) + lines * 32 + 4
    : 38) * density);
  return { w: w, h: h, vertical: vertical };
}

interface CoreEvent {
  type: string;
  data: Object;
}

interface ToastData {
  text: string;
}

interface LineInfo {
  idx: number;
  start: number;
  end: number;
  beforeInLine: string;
  afterInLine: string;
}

const EMPTY_FRAME: FlypyFrame = {
  preedit: '',
  modeLabel: '',
  composing: false,
  hasCandidates: false,
  page: 1,
  totalPages: 1
};

/**
 * 31_vt.dict.yaml 中纯 config.set 词条（11 码 / 23 条）。
 * 走「写盘 + 后台异步重载」，避免选词时同步全量重载把 IME 主线程卡住并收起键盘。
 * 键为编码，值为「候选文本 → key=value 动作列表」。
 */
const VT_CONFIG_ACTIONS: Record<string, Record<string, string[]>> = {
  'oak': {
    "[启用暗库]": ["input.dual_lookup.enable=true"],
    "[关闭]": ["input.dual_lookup.enable=false"],
  },
  'odp': {
    "[四码后顶]": ["schema.codetable.auto_commit_at_full=false"],
    "[自动上屏]": ["schema.codetable.auto_commit_at_full=true"],
  },
  'ofb': {
    "[浮标]": ["ui.status.enabled=true"],
    "[不显]": ["ui.status.enabled=false"],
  },
  'omd': {
    "[显示候选]": ["ui.candidate.hide_window=false"],
    "[盲打]": ["ui.candidate.hide_window=true"],
  },
  'ohz': {
    "[候选字号]": ["ui.candidate.font_size=0.0"],
    "[20]": ["ui.candidate.font_size=20.0"],
    "[22]": ["ui.candidate.font_size=22.0"],
  },
  'oiz': {
    "[万能键查字]": ["schema.codetable.wildcard_single_only=true", "ui.candidate.grid_categories="],
    "[+词]": ["schema.codetable.wildcard_single_only=false", "ui.candidate.grid_categories=all, single, phrase"],
  },
  'olx': {
    "[启用联想]": ["input.dual_lookup.assoc_pos=1"],
    "[关闭]": ["input.dual_lookup.assoc_pos=0"],
  },
  'oqm': {
    "[四码空码清]": ["schema.codetable.clear_on_empty_max=true"],
    "[不清]": ["schema.codetable.clear_on_empty_max=false"],
  },
  'osz': {
    "[数字标点]": ["input.punct.smart_after_digit=true"],
    "[关闭]": ["input.punct.smart_after_digit=false"],
  },
  'ovk': {
    "[展开行2]": ["ui.candidate.grid_expand=true", "ui.candidate.grid_rows=2"],
    "[4]": ["ui.candidate.grid_expand=true", "ui.candidate.grid_rows=4"],
  },
  'ovn': {
    "[智能标点]": ["input.symbol.smart_mode=true"],
    "[关闭]": ["input.symbol.smart_mode=false"],
  },
};

function vtConfigActions(code: string, text: string): string[] {
  const byText: Record<string, string[]> | undefined = VT_CONFIG_ACTIONS[code];
  if (byText === undefined) {
    return [];
  }
  const found: string[] | undefined = byText[text];
  return found === undefined ? [] : found;
}

/**
 * 31_vt.dict.yaml 中 platform=harmonyos 的鸿蒙渠道动作（23 条 / 14 码）。
 * 由 gen_harmony_vt.py 从 vt 定义自动生成，与词库严格一一对应。
 */
const VT_HARMONY_ACTIONS: Record<string, Record<string, string[]>> = {
  'oej': {
    "+<二简次选>": ["SchemaDictSet:ej=on"],
    "[关闭]": ["SchemaDictSet:ej=off"],
  },
  'ohx': {
    "[固定候选]": ["FloatingCandidate:false"],
    "[浮动候选]": ["FloatingCandidate:true"],
  },
  'oif': {
    "[拆分练习]": ["OpenUrl:https://flypy.cc/if"],
  },
  'oiq': {
    "[重启服务]": ["ReloadAsync"],
    "[重建缓存]": ["ReloadAsync"],
  },
  'ojj': {
    "[初学]": ["SchemaDictSet:qmc=on,qmz=on,upz=on"],
    "[常规]": ["SchemaDictSet:qmc=on,qmz=off,upz=off"],
    "[熟手]": ["SchemaDictSet:qmc=off,qmz=off,upz=off"],
  },
  'oqf': {
    "[关闭]": ["SchemaSet:engine.codetable.split_input=false"],
    "[切分模式]": ["SchemaSet:engine.codetable.split_input=true"],
  },
  'oqr': {
    "[传统]": ["EmbedPreedit:false"],
    "[嵌入编码]": ["EmbedPreedit:true"],
  },
  'orm': {
    "[入门]": ["OpenUrl:https://flypy.cc/help/#/pc"],
  },
  'ovj': {
    "[关闭]": ["SchemaSet:engine.codetable.sentence_input=false", "SchemaDictSet:xz=off"],
    "[整句模式]": ["SchemaSet:engine.codetable.sentence_input=true", "SchemaDictSet:xz=on"],
  },
  'owm': {
    "完美：切分+暗库": ["ConfigSet:input.dual_lookup.enable=true", "SchemaSet:engine.codetable.split_input=true"],
  },
  'ozy': {
    "[关闭自用词库]": ["SchemaDictSet:yh=off"],
    "[启用]": ["SchemaDictSet:yh=on"],
  },
  'xhgw': {
    "[小鹤官网]": ["OpenUrl:https://flypy.cc"],
  },
  'xhrm': {
    "[小鹤入门]": ["OpenUrl:https://flypy.cc/help"],
  },
  'xhwp': {
    "[小鹤网盘]": ["OpenUrl:http://flypy.ysepan.com"],
  },
};

function vtHarmonyActions(code: string, text: string): string[] {
  const byText: Record<string, string[]> | undefined = VT_HARMONY_ACTIONS[code];
  if (byText === undefined) {
    return [];
  }
  const found: string[] | undefined = byText[text];
  return found === undefined ? [] : found;
}

/** 直通码若只有唯一候选且该候选只有单一 OpenUrl 动作，返回其 URL；否则返回空串。
 *  用于核心 config.set("harmony.vt") 未登记时的宿主兜底（xhrm/xhgw/xhwp/orm/oif）。 */
function harmonySingleOpenUrl(code: string): string {
  const byText: Record<string, string[]> | undefined = VT_HARMONY_ACTIONS[code];
  if (byText === undefined) {
    return '';
  }
  const texts: string[] = Object.keys(byText);
  if (texts.length !== 1) {
    return '';
  }
  const actions: string[] | undefined = byText[texts[0]];
  if (actions === undefined || actions.length !== 1 || !actions[0].startsWith('OpenUrl:')) {
    return '';
  }
  return actions[0].slice('OpenUrl:'.length);
}

/** 仅当词面在整张鸿蒙动作表中全局唯一时按文本兜底，避免 frame.preedit 异常时误命中 [关闭] 等通用词面。 */
function vtHarmonyActionsUniqueByText(text: string): string[] {
  const codes: string[] = Object.keys(VT_HARMONY_ACTIONS);
  let hit: string[] | undefined;
  for (let i = 0; i < codes.length; i++) {
    const found: string[] | undefined = VT_HARMONY_ACTIONS[codes[i]][text];
    if (found !== undefined) {
      if (hit !== undefined) {
        return [];
      }
      hit = found;
    }
  }
  return hit === undefined ? [] : hit;
}

/** 唯一负责把 native C ABI 与 IMEKit InputClient 连接起来的桥接层。 */
export class WindCoreBridge {
  private static readonly INSTANCE: WindCoreBridge = new WindCoreBridge();
  private static floatingPanel?: inputMethodEngine.Panel;
  private static keyboardController?: inputMethodEngine.KeyboardController;
  private static keyboardHeightHook?: (floating: boolean) => void;

  static setKeyboardHeightHook(hook: ((floating: boolean) => void) | undefined): void {
    WindCoreBridge.keyboardHeightHook = hook;
  }

  static applyKeyboardHeight(floating: boolean): void {
    if (WindCoreBridge.keyboardHeightHook !== undefined) {
      WindCoreBridge.keyboardHeightHook(floating);
    }
  }

  static setFloatingPanel(panel: inputMethodEngine.Panel | undefined): void {
    WindCoreBridge.floatingPanel = panel;
  }

  static getFloatingPanel(): inputMethodEngine.Panel | undefined {
    return WindCoreBridge.floatingPanel;
  }

  static setKeyboardController(controller: inputMethodEngine.KeyboardController | undefined): void {
    WindCoreBridge.keyboardController = controller;
  }

  /** 输入法侧隐藏软键盘：优先 onInputStart 给的 KeyboardController.hide()，兜底普通侧 hideSoftKeyboard */
  static hideKeyboard(): Promise<void> {
    const controller = WindCoreBridge.keyboardController;
    if (controller !== undefined) {
      return controller.hide().catch((): Promise<void> =>
        inputMethod.getController().hideSoftKeyboard());
    }
    return inputMethod.getController().hideSoftKeyboard();
  }
  private core?: HarmonyCore;
  private appContext?: InputMethodExtensionContext;
  private client?: inputMethodEngine.InputClient;
  private pendingClient?: inputMethodEngine.InputClient;
  private initializing: boolean = false;
  private previewActive: boolean = false;
  private reloadTimer: number = -1;
  /** 手势/反馈用：最近一次上屏文本与被删文本缓冲 */
  private lastCommit: string = '';
  private deletedText: string = '';
  private deletedLineText: string = '';
  /** 自有剪贴板历史（preferences 本地持久化；系统复制内容按变更计数自动补采） */
  private clipPrefs?: preferences.Preferences;
  private clipItems: string[] = [];
  /** 系统剪贴板变更计数，-1 表示本轮尚未采样，避免重复读剪贴板与重复收录 */
  private lastClipChangeCount: number = -1;
  /** 功能页开关状态的本地持久化，进程重建后恢复图标，防止与磁盘配置不一致 */
  private funcPrefs?: preferences.Preferences;
  private funcStateInited: boolean = false;
  private funcStatePromise?: Promise<void>;
  /** 核心当前编码与待补执行的鸿蒙直通码（核心 config.set("harmony.vt") 未登记时宿主兜底） */
  private lastCodeBuffer: string = '';
  private pendingVtCode: string = '';
  /** 最近一次选区范围（KeyboardDelegate.selectionChange 同步），供 COPY 后折叠光标 */
  private selectionBegin: number = 0;
  private selectionEnd: number = 0;

  /** 尽早恢复功能态（不等待核心创建），让键盘面板首帧就拿到正确的浮动态/图标态 */
  restoreFuncStateEarly(context: Context): Promise<void> {
    if (this.funcStatePromise === undefined) {
      this.funcStatePromise = this.initFuncState(context);
    }
    return this.funcStatePromise;
  }

  waitFuncState(): Promise<void> {
    return this.funcStatePromise === undefined ? Promise.resolve() : this.funcStatePromise;
  }

  static getInstance(): WindCoreBridge {
    return WindCoreBridge.INSTANCE;
  }

  /** 供 IPC 服务端读取当前核心句柄（核心构造期间为 undefined） */
  coreHandle(): HarmonyCore | undefined {
    return this.core;
  }

  /**
   * 直通动作（oqf/ovj/owm 等 SchemaSet/ConfigSet 类）执行期间的一次性视觉抑制。
   * 核心重载会发 hide_candidates，安卓版对此只在 UI 层清空候选条、不收起键盘；
   * 鸿蒙浮动候选窗若跟着 panel.hide()→show()，就会出现「隐藏再弹起」的抽搐。
   * 本标志仅在直通动作窗口内抑制核心迟到事件（含 hide_candidates），
   * 候选视觉由 applyHarmonyActions 主动清空，核心编码与配置重载照常执行。
   */
  private static directHold: boolean = false;

  static isDirectHold(): boolean {
    return WindCoreBridge.directHold;
  }

  init(filesDir: string, cacheDir: string, context?: Context): void {
    if (this.core !== undefined || this.initializing) {
      return;
    }
    this.initializing = true;
    if (context !== undefined) {
      this.appContext = context as InputMethodExtensionContext;
    }
    FlypyRpcServer.get().start(
      (): HarmonyCore | undefined => this.coreHandle(),
      (): Promise<void> => this.syncSettingsOnResume()
    );
    AppStorage.setOrCreate<FlypyFrame>('flypy_frame', EMPTY_FRAME);
    AppStorage.setOrCreate<FlypyCandidateItem[]>('flypy_candidates', []);
    AppStorage.setOrCreate<boolean>('flypy_chinese', true);
    AppStorage.setOrCreate<string[]>('flypy_clipboard_items', []);
    const startCore = (): void => {
      const created = nativeBridge.createCore(
        filesDir + '/data',
        filesDir + '/user',
        cacheDir,
        'flypy',
        (json: string): void => {
          this.onEvent(json);
        }
      ) as Object;
      if (typeof created === 'string') {
        console.error(`[FlyPY] createCore failed: ${created as string}`);
        this.initializing = false;
        return;
      }
      this.core = created as HarmonyCore;
      console.warn('[FlyPY] core created');
      try {
        console.info(`[FlyPY] config head=${nativeBridge.configSnapshot(this.core).slice(0, 220)}`);
      } catch (_err) {
        // 诊断快照失败不影响输入
      }
      this.initializing = false;
      if (context !== undefined) {
        this.initClipboard(context);
        this.initFuncState(context);
      }
      if (this.pendingClient !== undefined) {
        const pending = this.pendingClient;
        this.pendingClient = undefined;
        this.bindInputClient(pending);
      }
    };
    if (context === undefined) {
      startCore();
      return;
    }
    this.ensureBundledData(filesDir, context)
      .then((): void => { startCore(); })
      .catch((err: Object): void => {
        console.error(`[FlyPY] ensureBundledData failed: ${JSON.stringify(err)}`);
        startCore();
      });
  }

  /** 按 rawfile 清单把全量随包数据释放并校验到应用沙箱 data 目录。 */
  private async ensureBundledData(filesDir: string, context: Context): Promise<void> {
    console.info(`[FlyPY] ensureBundledData start filesDir=${filesDir}`);
    const listBytes = await this.readRawFile(context, 'data_filelist.txt');
    const listText = new util.TextDecoder('utf-8').decode(listBytes);
    const files: string[] = listText.split('\n').map((s: string): string => s.trim())
      .filter((s: string): boolean => s.length > 0 && s.startsWith('data/'));
    if (files.length === 0) {
      throw new Error('empty data_filelist.txt');
    }
    console.info(`[FlyPY] data_filelist entries=${files.length}`);
    const ensured = new Set<string>();
    this.ensureDirCached(filesDir, ensured);
    let refreshed = 0;
    for (let i = 0; i < files.length; i++) {
      const rel = files[i];
      const parts: string[] = rel.split('/');
      let dir = filesDir;
      for (let j = 0; j < parts.length - 1; j++) {
        dir = dir + '/' + parts[j];
        this.ensureDirCached(dir, ensured);
      }
      const bytes = await this.readRawFile(context, rel);
      // 复制为恰好 byteLength 的新缓冲，避免把 Uint8Array 底层多余字节写进配置文件。
      const exact = new Uint8Array(bytes);
      const buf = exact.buffer as ArrayBuffer;
      const dst = filesDir + '/' + rel;
      let need = true;
      try {
        need = fileIo.statSync(dst).size !== buf.byteLength;
      } catch (_err) {
        need = true;
      }
      if (need) {
        const fo = fileIo.openSync(dst,
          fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY);
        try {
          fileIo.writeSync(fo.fd, buf);
        } finally {
          fileIo.closeSync(fo.fd);
        }
        refreshed++;
      }
      if (need || i < 3 || i === files.length - 1) {
        console.info(`[FlyPY] data ${rel} size=${buf.byteLength} refreshed=${need ? 1 : 0}`);
      }
    }
    // 打印真实落盘清单与主码表文件头，核对其余词库是否齐全、wdat 是否为 WDAT/0x80000006。
    try {
      const dictDir = filesDir + '/data/schemas/flypy';
      const names = fileIo.listFileSync(dictDir);
      console.info(`[FlyPY] dict landing files=${names.length} names=${names.join(',')}`);
      const wdat = dictDir + '/00_xh.wdat';
      const fo = fileIo.openSync(wdat, fileIo.OpenMode.READ_ONLY);
      try {
        const head = new ArrayBuffer(8);
        fileIo.readSync(fo.fd, head, { offset: 0, length: 8 });
        const bytes = new Uint8Array(head);
        const magic = String.fromCharCode(bytes[0], bytes[1], bytes[2], bytes[3]);
        const flags = (bytes[4] | (bytes[5] << 8) | (bytes[6] << 16) | (bytes[7] << 24)) >>> 0;
        console.info(`[FlyPY] wdat head=${magic} flags=0x${flags.toString(16)} size=${fileIo.statSync(wdat).size}`);
      } finally {
        fileIo.closeSync(fo.fd);
      }
    } catch (err) {
      console.error(`[FlyPY] dict inspect failed: ${JSON.stringify(err)}`);
    }
    const marker = filesDir + '/data/.bundled_v3';
    const mf = fileIo.openSync(marker,
      fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY);
    try {
      fileIo.writeSync(mf.fd, new Uint8Array([1]).buffer as ArrayBuffer);
    } finally {
      fileIo.closeSync(mf.fd);
    }
    console.info(`[FlyPY] bundled data ready (${files.length} files, refreshed ${refreshed})`);
  }

  private async readRawFile(context: Context, rel: string): Promise<Uint8Array> {
    const paths: string[] = [rel, 'resources/rawfile/' + rel];
    let lastErr: string = 'none';
    for (let i = 0; i < paths.length; i++) {
      const p = paths[i];
      try {
        const data = await context.resourceManager.getRawFileContent(p);
        console.info(`[FlyPY] rawfile ok path=${p} len=${data.length}`);
        return data;
      } catch (err) {
        lastErr = `${p}: ${JSON.stringify(err)}`;
        console.error(`[FlyPY] rawfile fail ${lastErr}`);
      }
    }
    try {
      const data = await context.getApplicationContext().resourceManager.getRawFileContent(rel);
      console.info(`[FlyPY] rawfile appContext ok len=${data.length}`);
      return data;
    } catch (err) {
      console.error(`[FlyPY] rawfile appContext fail: ${JSON.stringify(err)}`);
    }
    throw new Error(`rawfile missing ${lastErr}`);
  }

  /**
   * 递归建目录并校验。注意 fileIo.accessSync 在目录缺失时可能只返回 false 而不抛异常，
   * 因此不能靠它决定是否创建，否则后续 openSync 会直接 13900002(ENOENT)。
   */
  private ensureDir(path: string): void {
    this.ensureDirCached(path, new Set<string>());
  }

  private ensureDirCached(path: string, ensured: Set<string>): void {
    if (ensured.has(path)) {
      return;
    }
    try {
      fileIo.mkdirSync(path, true);
    } catch (_err) {
      // 目录已存在时忽略
    }
    try {
      const st = fileIo.statSync(path);
      console.info(`[FlyPY] dir ${path} isDir=${st.isDirectory()}`);
      ensured.add(path);
    } catch (err) {
      console.error(`[FlyPY] dir missing ${path}: ${JSON.stringify(err)}`);
    }
  }

  bindInputClient(client: inputMethodEngine.InputClient): void {
    if (this.core === undefined) {
      this.pendingClient = client;
      return;
    }
    this.client = client;
    // 每次输入会话开始都从共享 preferences 同步设置页改动，
    // 避免键盘进程常驻期间仅靠 KeyboardPanel.aboutToAppear 一次同步导致状态滞留
    this.waitFuncState().then((): void => {
      this.syncSettingsOnResume();
    });
    this.captureSystemClipboard('focus');
    nativeBridge.focusGained(this.core);
    client.getForward(64).then((text: string): void => {
      nativeBridge.setPrecedingText(this.core, text);
    }).catch((): void => {
      nativeBridge.setPrecedingText(this.core, '');
    });
  }

  unbindInputClient(): void {
    if (this.core !== undefined) {
      nativeBridge.focusLost(this.core);
    }
    this.clearPreview();
    this.client = undefined;
    this.pendingClient = undefined;
    AppStorage.setOrCreate<FlypyFrame>('flypy_frame', EMPTY_FRAME);
    AppStorage.setOrCreate<FlypyCandidateItem[]>('flypy_candidates', []);
    AppStorage.setOrCreate<boolean>('flypy_convenience_guide', false);
  }

  /** 清除鸿蒙预上屏区域，避免拼音编码残留在编辑框中。 */
  private clearPreview(): void {
    if (!this.previewActive || this.client === undefined) {
      return;
    }
    this.previewActive = false;
    try {
      this.client.setPreviewText('', { start: -1, end: -1 })
        .catch((err: Object): void => {
          console.error(`[FlyPY] clearPreview failed: ${JSON.stringify(err)}`);
        });
    } catch (err) {
      console.error(`[FlyPY] clearPreview threw: ${JSON.stringify(err)}`);
    }
  }

  private onEvent(json: string): void {
    try {
      const env = JSON.parse(json) as CoreEvent;
      if (env.type === 'candidates') {
        const data = env.data as CandidateUpdate;
        // 直通动作窗口内核心可能异步补发旧编码的 candidates（如重载前的 preedit=oq/o），
        // 不能让它解除 directHold，也不能把残影编码写回 UI；否则紧随其后的 hide_candidates
        // 会照常收起浮窗，表现为键盘「收敛再弹出」。窗口到期后由 setTimeout 解除抑制。
        if (WindCoreBridge.directHold) {
          console.info(`[FlyPY] candidates suppressed during direct action preedit=${data.preedit} has=${data.has_candidates}`);
          return;
        }
        // 新编码/候选到达说明用户已开始下一轮输入，解除直通抑制并正常刷新
        if (data.preedit.length > 0 || data.has_candidates) {
          WindCoreBridge.directHold = false;
        }
        AppStorage.setOrCreate<FlypyFrame>('flypy_frame', {
          preedit: data.preedit,
          modeLabel: data.mode_label,
          composing: data.composing,
          hasCandidates: data.has_candidates,
          page: data.page,
          totalPages: data.total_pages
        });
        console.info(`[FlyPY] frame preedit=${data.preedit} has=${data.has_candidates} composing=${data.composing}`);
        this.refreshCandidates();
      } else if (env.type === 'hide_candidates') {
        // 直通动作触发的核心重载会额外发一次 hide_candidates；对齐安卓候选栏常驻，不收起浮窗
        if (WindCoreBridge.directHold) {
          console.info('[FlyPY] hide_candidates suppressed during direct action');
          return;
        }
        // 便捷引导态下核心送 ' 后无候选会立刻发 hide_candidates；
        // 此时顶栏的 "' / 1.=" 是 ArkTS 侧合成的引导提示，不能被这条事件清掉。
        const guide: boolean = AppStorage.get<boolean>('flypy_convenience_guide') === true;
        const curFrame = AppStorage.get<FlypyFrame>('flypy_frame');
        const curCands = AppStorage.get<FlypyCandidateItem[]>('flypy_candidates');
        // 引导刚进入时核心会送 SetComposition "'"（单引号占位），同样属于空引导编码，
        // 否则这一帧 hide_candidates 会把 flypy_convenience_guide 误清，导致引导态连续字母
        // 与 shift 清屏图标都失效。
        const emptyGuide: boolean = guide && curFrame !== undefined &&
          (curFrame.preedit.length === 0 || curFrame.preedit === "'") &&
          curCands !== undefined && curCands.length === 0;
        // 便捷引导中间编码（如 'aof 暂未出候选）时核心仍持有编码，不能把 UI 编码和引导态一起清掉，
        // 否则后续打 e 接不上核心的 'aofe，打不出「鳌」；本帧只清候选列表。
        const guideComposing: boolean = guide && curFrame !== undefined &&
          curFrame.preedit.startsWith("'");
        console.info(`[FlyPY] hide_candidates guide=${guide} keepGuide=${emptyGuide} guideComposing=${guideComposing}`);
        if (guideComposing) {
          AppStorage.setOrCreate<FlypyCandidateItem[]>('flypy_candidates', []);
          return;
        }
        if (!emptyGuide) {
          AppStorage.setOrCreate<FlypyFrame>('flypy_frame', EMPTY_FRAME);
          AppStorage.setOrCreate<FlypyCandidateItem[]>('flypy_candidates', []);
          AppStorage.setOrCreate<boolean>('flypy_convenience_guide', false);
        }
      } else if (env.type === 'status') {
        const status = env.data as InputStatus;
        AppStorage.setOrCreate<boolean>('flypy_chinese', status.chinese_mode);
        AppStorage.setOrCreate<boolean>('flypy_s2t_on', status.s2t_enabled);
        AppStorage.setOrCreate<boolean>('flypy_full_width', status.full_width);
        AppStorage.setOrCreate<boolean>('flypy_chinese_punct', status.chinese_punct);
        console.info(`[FlyPY] status: icon=${status.icon_label} zh=${status.chinese_mode} ` +
          `s2t=${status.s2t_enabled} full=${status.full_width} punct=${status.chinese_punct}`);
      } else if (env.type === 'toast') {
        const toast = env.data as ToastData;
        console.info(`[FlyPY] toast: ${toast.text}`);
        // 核心 config.set("harmony.vt", ...) 报「未登记的配置键」时按刚消费的直通码补开网页
        if (toast.text.includes('未登记的配置键') && this.pendingVtCode.length > 0) {
          const code: string = this.pendingVtCode;
          this.pendingVtCode = '';
          const url: string = harmonySingleOpenUrl(code);
          if (url.length > 0) {
            console.warn(`[FlyPY] harmony vt fallback by code=${code}`);
            this.openUrl(url);
          }
        }
      }
    } catch (err) {
      console.error(`[FlyPY] onEvent failed: ${JSON.stringify(err)}`);
    }
  }

  private refreshCandidates(): void {
    if (this.core === undefined) {
      return;
    }
    try {
      const win: CandidateWindow =
        JSON.parse(nativeBridge.candidates(this.core, 0, 32)) as CandidateWindow;
      const items: FlypyCandidateItem[] = [];
      for (let i = 0; i < win.items.length; i++) {
        const comment: string = i < win.comments.length ? win.comments[i] : '';
        items.push({ text: win.items[i], index: win.offset + i, comment: comment });
      }
      AppStorage.setOrCreate<FlypyCandidateItem[]>('flypy_candidates', items);
      const top: string[] = [];
      for (let i = 0; i < items.length && i < 3; i++) {
        top.push(items[i].text + (items[i].comment.length > 0 ? '(' + items[i].comment + ')' : ''));
      }
      console.info(`[FlyPY] candidates total=${win.total} top=[${top.join(',')}]`);
    } catch (err) {
      console.error(`[FlyPY] refreshCandidates failed: ${JSON.stringify(err)}`);
    }
  }

  private applyResult(json: string, kind?: number, ch?: number, shifted?: number): void {
    if (this.client === undefined) {
      return;
    }
    const beforeCode: string = this.lastCodeBuffer;
    this.pendingVtCode = '';
    try {
      const result = JSON.parse(json) as KeyResult;
      const ops: EditOp[] = result.ops;
      console.info(`[FlyPY] result consumed=${result.consumed} ops=${ops.length} raw=${json}`);
      for (let i = 0; i < ops.length; i++) {
        const op: EditOp = ops[i];
        this.applyOp(op);
      }
      // 便捷引导态下连续输入字母（如 'a → 'aa）若核心暂未出候选，只会发 hide_candidates 而不发
      // candidates，frame.preedit 会停在上一次有候选的编码；SetComposition 的 text 即核心当前完整编码，
      // 在此同步，保证浮窗编码区随每次击键连续刷新（支持引导态连续出字母）。
      if (AppStorage.get<boolean>('flypy_convenience_guide') === true) {
        for (let i = 0; i < ops.length; i++) {
          if (ops[i].kind === 1 && ops[i].text.startsWith("'")) {
            const cur = AppStorage.get<FlypyFrame>('flypy_frame');
            const base = cur === undefined ? EMPTY_FRAME : cur;
            const updated: FlypyFrame = {
              preedit: ops[i].text,
              modeLabel: base.modeLabel,
              composing: true,
              hasCandidates: base.hasCandidates,
              page: base.page,
              totalPages: base.totalPages
            };
            AppStorage.setOrCreate<FlypyFrame>('flypy_frame', updated);
            console.info(`[FlyPY] guide preedit sync=${ops[i].text}`);
            break;
          }
        }
      }
      // 便捷引导态下核心一旦 Commit(kind=0，如计算结果/金额大写/日期上屏)，说明本轮编码已消费；
      // 必须立即结束引导并清空帧与候选，否则随后 hide_candidates 会被 guideComposing 守卫误判为
      // 「中间帧无候选」，留下 '1+2 编码与引导占位导致候选窗无法复原。
      let committed: boolean = false;
      for (let i = 0; i < ops.length; i++) {
        if (ops[i].kind === 0 && ops[i].text.length > 0) {
          committed = true;
          break;
        }
      }
      if (committed && AppStorage.get<boolean>('flypy_convenience_guide') === true) {
        console.info('[FlyPY] convenience guide finished on commit');
        AppStorage.setOrCreate<FlypyFrame>('flypy_frame', EMPTY_FRAME);
        AppStorage.setOrCreate<FlypyCandidateItem[]>('flypy_candidates', []);
        AppStorage.setOrCreate<boolean>('flypy_convenience_guide', false);
      }
      // 核心声明未消费且未给编辑指令（英文模式/未绑定键直通）：由宿主原样上屏。
      if (!result.consumed && ops.length === 0 && kind !== undefined) {
        this.applyPassthrough(kind, ch === undefined ? 0 : ch, shifted === undefined ? 0 : shifted);
      }
      // 记录本键刚消费完的直通码（如 xhrm/xhgw），供核心报「未登记的配置键」时宿主补执行
      if (result.consumed && this.lastCodeBuffer.length === 0 &&
        (kind === 0 || kind === 4) && ch !== undefined) {
        const typed: string = (beforeCode + String.fromCodePoint(ch)).replace(/^'/, '');
        // 仅补执行单一 OpenUrl 直通码（xhrm/xhgw/xhwp/orm/oif），避免多选配置码误执行首项
        if (harmonySingleOpenUrl(typed).length > 0) {
          this.pendingVtCode = typed;
          console.info(`[FlyPY] harmony vt code consumed=${typed}`);
        }
      }
    } catch (err) {
      const e = err as Error;
      console.error(`[FlyPY] applyResult failed: ${e.message}; raw=${json}`);
    }
  }

  private applyPassthrough(kind: number, ch: number, shifted: number): void {
    const client = this.client;
    if (client === undefined) {
      return;
    }
    // 英文直通态核心不会推 candidates 事件，主动清掉上一次中文编码残影；
    // 仅在当前确实有编码/候选时写 AppStorage，避免连续直通删字时反复重绘闪屏。
    const curFrame = AppStorage.get<FlypyFrame>('flypy_frame');
    const curCands = AppStorage.get<FlypyCandidateItem[]>('flypy_candidates');
    const frameDirty = curFrame !== undefined && (curFrame.preedit.length > 0 || curFrame.hasCandidates);
    const candsDirty = curCands !== undefined && curCands.length > 0;
    const guideDirty = AppStorage.get<boolean>('flypy_convenience_guide') === true;
    if (frameDirty || candsDirty || guideDirty) {
      AppStorage.setOrCreate<FlypyFrame>('flypy_frame', EMPTY_FRAME);
      AppStorage.setOrCreate<FlypyCandidateItem[]>('flypy_candidates', []);
      AppStorage.setOrCreate<boolean>('flypy_convenience_guide', false);
    }
    if (kind === 0 || kind === 4) {
      if (ch === 0) {
        return;
      }
      this.clearPreview();
      let text: string = String.fromCodePoint(ch);
      if (shifted !== 0 && text.length === 1) {
        text = text.toUpperCase();
      }
      this.lastCommit = text;
      client.insertText(text);
    } else if (kind === 1) {
      this.clearPreview();
      this.lastCommit = ' ';
      client.insertText(' ');
    } else if (kind === 2) {
      this.clearPreview();
      this.deletedText = '';
      client.deleteForward(1);
      console.info('[FlyPY] passthrough deleteForward(1) sent');
    } else if (kind === 3) {
      this.clearPreview();
      this.lastCommit = '\n';
      client.insertText('\n');
    }
  }

  private applyOp(op: EditOp): void {
    const client = this.client;
    if (client === undefined) {
      return;
    }
    switch (op.kind) {
      case 0: // Commit
        this.clearPreview();
        this.lastCommit = op.text;
        client.insertText(op.text);
        break;
      case 1: { // SetComposition：嵌入编码才送输入窗预上屏，默认非嵌入只由候选栏显示
        this.lastCodeBuffer = op.text;
        const embed = AppStorage.get<boolean>('flypy_embed_preedit') === true;
        if (!embed || op.text.length === 0) {
          this.clearPreview();
          break;
        }
        client.setPreviewText(op.text, { start: -1, end: -1 })
          .then((): void => { this.previewActive = true; })
          .catch((err: Object): void => {
            console.error(`[FlyPY] setPreviewText failed: ${JSON.stringify(err)}`);
          });
        break;
      }
      case 2: // DeleteBackward：鸿蒙 InputClient.deleteForward 才是删除光标前文本（退格）
        this.clearPreview();
        client.deleteForward(op.count);
        console.info(`[FlyPY] deleteForward(${op.count}) sent`);
        break;
      case 3: // ReplaceBackward
        this.clearPreview();
        client.deleteForward(op.count);
        client.insertText(op.text);
        break;
      case 4: { // MoveCursor
        const dir = op.delta < 0
          ? inputMethodEngine.Direction.CURSOR_LEFT
          : inputMethodEngine.Direction.CURSOR_RIGHT;
        const times = Math.abs(op.delta);
        for (let i = 0; i < times; i++) {
          client.moveCursor(dir);
        }
        break;
      }
      default:
        break;
    }
  }

  /** kind: 0=Char 1=Space 2=Backspace 3=Enter 4=Keypad；source: 0=Touch 1=Physical */
  press(kind: number, ch: number, shifted: number, source: number): void {
    if (this.core === undefined) {
      return;
    }
    this.applyResult(nativeBridge.press(this.core, kind, ch, shifted, source), kind, ch, shifted);
  }

  /**
   * 候选点击前置分发：由 UI 直接传入当前编码与候选词面，命中鸿蒙直通动作时执行并返回 true。
   * 不依赖 selectCandidate() 内对 AppStorage 的二次查找，避免取空时落到核心执行
   * 词库 $CC 的 config.set("harmony.vt", ...) 而报「未登记的配置键」。
   */
  dispatchHarmonyCandidate(code: string, text: string, preeditLength: number): boolean {
    if (this.core === undefined) {
      return false;
    }
    const cfgActions: string[] = vtConfigActions(code, text);
    if (cfgActions.length > 0) {
      for (let i = 0; i < cfgActions.length; i++) {
        this.runCommandResult('ConfigSet:' + cfgActions[i]);
        if (cfgActions[i] === 'input.dual_lookup.enable=true') {
          AppStorage.setOrCreate<boolean>('flypy_dual_lookup_on', true);
          this.saveFunctionState('flypy_dual_lookup_on', true);
        } else if (cfgActions[i] === 'input.dual_lookup.enable=false') {
          AppStorage.setOrCreate<boolean>('flypy_dual_lookup_on', false);
          this.saveFunctionState('flypy_dual_lookup_on', false);
        }
      }
      this.clearCode(preeditLength);
      this.runCommandResult('ConfigReloadAsync');
      console.info(`[FlyPY] config.set async applied: ${cfgActions.join('; ')}`);
      return true;
    }
    let harmonyActions: string[] = vtHarmonyActions(code, text);
    if (harmonyActions.length === 0) {
      harmonyActions = vtHarmonyActionsUniqueByText(text);
    }
    if (harmonyActions.length === 0) {
      return false;
    }
    this.applyHarmonyActions(harmonyActions, preeditLength);
    return true;
  }

  /** 浮动候选窗形态统一入口：同步 AppStorage 并持久化，切应用/切输入法回来后保持设定 */
  setFloatingMode(on: boolean): void {
    AppStorage.setOrCreate<boolean>('flypy_floating', on);
    if (on) {
      AppStorage.setOrCreate<boolean>('flypy_candidate_expanded', false);
    }
    this.saveFunctionState('flypy_floating', on);
    WindCoreBridge.applyKeyboardHeight(on);
  }

  /** 执行鸿蒙渠道直通动作（SchemaSet/ConfigSet/SchemaDictSet/EmbedPreedit/FloatingCandidate/OpenUrl/ReloadAsync）。 */
  private applyHarmonyActions(actions: string[], preeditLength: number): void {
    let needReload: boolean = false;
    WindCoreBridge.directHold = true;
    for (let i = 0; i < actions.length; i++) {
      const act: string = actions[i];
      if (act.startsWith('OpenUrl:')) {
        this.openUrl(act.slice('OpenUrl:'.length));
      } else if (act.startsWith('EmbedPreedit:')) {
        const embed = act === 'EmbedPreedit:true';
        AppStorage.setOrCreate<boolean>('flypy_embed_preedit', embed);
        this.saveFunctionState('flypy_embed_preedit', embed);
        this.clearPreview();
      } else if (act.startsWith('FloatingCandidate:')) {
        this.setFloatingMode(act === 'FloatingCandidate:true');
      } else if (act === 'ReloadAsync') {
        needReload = true;
      } else {
        const res: string = this.runCommandResult(act);
        console.info(`[FlyPY] vt command ${act} -> ${res}`);
        // 组合直通（如 owm 完美：切分+暗库）同步功能页图标态，避免核心已生效但符号仍显关闭
        if (act === 'ConfigSet:input.dual_lookup.enable=true' ||
            act === 'ConfigSet:input.dual_lookup.enable=false') {
          const on: boolean = act.endsWith('=true');
          AppStorage.setOrCreate<boolean>('flypy_dual_lookup_on', on);
          this.saveFunctionState('flypy_dual_lookup_on', on);
        } else if (act === 'SchemaSet:engine.codetable.split_input=true' ||
                   act === 'SchemaSet:engine.codetable.split_input=false') {
          const on: boolean = act.endsWith('=true');
          AppStorage.setOrCreate<boolean>('flypy_split_on', on);
          this.saveFunctionState('flypy_split_on', on);
        }
        // SchemaDictSet 已在核心侧 live 翻转扩展层（set_dict_enabled_live）；
        // SchemaSet:engine.codetable.split_input 已由核心 live 生效并返回 {"ok":true}（oqf 切分开关），
        // 均无需 ConfigReloadAsync。真机上 ConfigReloadAsync 的后台线程 flypy-cfg-reloa 会
        // SIGSEGV 导致 IME 扩展进程被杀重启、键盘会话收敛再弹出，务必避开这类 live 项。
        // 其余写盘类动作仍需重载刷新引擎/ConfigBundle。
        const isLiveAction: boolean =
          act.startsWith('SchemaDictSet:') ||
          act === 'SchemaSet:engine.codetable.split_input=true' ||
          act === 'SchemaSet:engine.codetable.split_input=false';
        if (!isLiveAction) {
          needReload = true;
        }
      }
    }
    // 直通动作生效后核心编码照常消费，并主动清掉本轮编码与候选显示（候选即时清屏）；
    // 随后核心迟到的 candidates/hide_candidates 仍由 directHold 抑制，
    // FloatingCandidate.syncPanel 也不收浮窗，因此不会出现「收敛再弹出」抽搐。
    this.clearCode(preeditLength, false);
    if (needReload) {
      this.runCommandResult('ConfigReloadAsync');
    }
    setTimeout((): void => {
      WindCoreBridge.directHold = false;
    }, 900);
    console.info(`[FlyPY] harmony vt applied: ${actions.join('; ')} reload=${needReload}`);
  }

  selectCandidate(index: number): void {
    if (this.core === undefined) {
      return;
    }
    const frame: FlypyFrame | undefined = AppStorage.get<FlypyFrame>('flypy_frame');
    const cands: FlypyCandidateItem[] | undefined = AppStorage.get<FlypyCandidateItem[]>('flypy_candidates');
    const picked: FlypyCandidateItem | undefined = cands === undefined
      ? undefined
      : cands.find((item: FlypyCandidateItem): boolean => item.index === index);
    console.info(`[FlyPY] selectCandidate index=${index} preedit=${frame === undefined ? '<none>' : frame.preedit} text=${picked === undefined ? '<none>' : picked.text}`);
    if (frame !== undefined && picked !== undefined) {
      if (this.dispatchHarmonyCandidate(frame.preedit, picked.text, frame.preedit.length)) {
        return;
      }
    }
    this.applyResult(nativeBridge.selectCandidate(this.core, index));
  }

  runCommand(cmd: string): void {
    if (this.core === undefined) {
      return;
    }
    nativeBridge.runCommand(this.core, cmd);
  }

  /** 功能页连续写盘后合并为 1 次延迟异步重载，避免多次全量重建把 IME 进程压垮 */
  scheduleReloadConfig(): void {
    if (this.core === undefined) {
      return;
    }
    if (this.reloadTimer >= 0) {
      clearTimeout(this.reloadTimer);
    }
    this.reloadTimer = setTimeout((): void => {
      this.reloadTimer = -1;
      console.info(`[FlyPY] delayed reload -> ${this.runCommandResult('ConfigReloadAsync')}`);
    }, 1500);
  }

  /** 候选展开页按偏移翻页读取；返回的 index 为全局候选序号，可直接用于 selectCandidate */
  loadCandidatesAt(offset: number, count: number): FlypyCandidateItem[] {
    if (this.core === undefined || offset < 0 || count <= 0) {
      return [];
    }
    try {
      const win: CandidateWindow =
        JSON.parse(nativeBridge.candidates(this.core, offset, count)) as CandidateWindow;
      const items: FlypyCandidateItem[] = [];
      for (let i = 0; i < win.items.length; i++) {
        const comment: string = i < win.comments.length ? win.comments[i] : '';
        items.push({ text: win.items[i], index: win.offset + i, comment: comment });
      }
      AppStorage.setOrCreate<FlypyCandidateItem[]>('flypy_candidates', items);
      return items;
    } catch (err) {
      console.error(`[FlyPY] loadCandidatesAt failed: ${JSON.stringify(err)}`);
      return [];
    }
  }

  /** 双向中英切换：English 切英文，SelectSchema:0 重选中文方案归位。 */
  toggleChinese(): void {
    const stored = AppStorage.get<boolean>('flypy_chinese');
    const zh = stored === undefined ? true : stored;
    if (zh) {
      this.runCommand('English');
      AppStorage.setOrCreate<boolean>('flypy_chinese', false);
      AppStorage.setOrCreate<FlypyFrame>('flypy_frame', EMPTY_FRAME);
      AppStorage.setOrCreate<FlypyCandidateItem[]>('flypy_candidates', []);
      console.info('[FlyPY] toggle -> English');
    } else {
      this.runCommand('SelectSchema:0');
      AppStorage.setOrCreate<boolean>('flypy_chinese', true);
      console.info('[FlyPY] toggle -> Chinese');
    }
  }

  /**
   * 清码：输入编码后未上屏时，清空候选窗并让核心回到未输入态。
   * 走核心退码推进状态，但不执行核心返回的 DeleteBackward/ReplaceBackward，
   * 避免误删编辑框里已上屏的文本。
   */
  clearCode(preeditLen: number, keepCandidates: boolean = false): void {
    if (this.core !== undefined) {
      const maxSteps = Math.max(preeditLen, 1) + 2;
      for (let i = 0; i < maxSteps; i++) {
        const json: string = nativeBridge.press(this.core, 2, 0, 0, 0) as string;
        try {
          const result = JSON.parse(json) as KeyResult;
          let wantsEditorDelete = false;
          for (let j = 0; j < result.ops.length; j++) {
            if (result.ops[j].kind === 2 || result.ops[j].kind === 3) {
              wantsEditorDelete = true;
              break;
            }
          }
          // 核心已清空编码：直通未消费，或开始要求删除已上屏文本，立即停手
          if (wantsEditorDelete || (!result.consumed && result.ops.length === 0)) {
            break;
          }
        } catch (_err) {
          break;
        }
      }
    }
    if (!keepCandidates) {
      this.clearPreview();
      AppStorage.setOrCreate<FlypyFrame>('flypy_frame', EMPTY_FRAME);
      AppStorage.setOrCreate<FlypyCandidateItem[]>('flypy_candidates', []);
      AppStorage.setOrCreate<boolean>('flypy_convenience_guide', false);
    }
    console.info(`[FlyPY] clearCode -> core cleared, editor untouched, keepCandidates=${keepCandidates}`);
  }

  /** 中文态 shift 锁定大写时：字母直接上屏大写，不进编码 */
  insertTextRaw(text: string): void {
    if (this.client === undefined) {
      return;
    }
    this.lastCommit = text;
    console.info(`[FlyPY] insertTextRaw text=${text}`);
    this.client.insertText(text);
  }

  /** 光标前一个字符的 UTF-16 码元；读不到返回 0。鸿蒙 getForward 为光标前文本 */
  lastCharBeforeCursor(): number {
    if (this.client === undefined) {
      return 0;
    }
    try {
      const before: string = this.client.getForwardSync(1);
      if (before.length === 0) {
        return 0;
      }
      return before.charCodeAt(before.length - 1);
    } catch (_err) {
      return 0;
    }
  }

  /** 数字后半角句点直出（对齐桌面 smart_after_digit）；直出后同步核心光标前文，联想不断档 */
  commitDigitDot(): void {
    this.insertTextRaw('.');
    if (this.core === undefined || this.client === undefined) {
      return;
    }
    try {
      nativeBridge.setPrecedingText(this.core, this.client.getForwardSync(64));
    } catch (_err) {
      // 同步查询不可用时保留核心已有前文
    }
  }

  /** 智能标点 press2：删掉刚上屏的中文标点，替换为英文标点（清风 smart_method=delete_replace） */
  replaceText(count: number, text: string): void {
    const client = this.client;
    if (client === undefined || count <= 0) {
      return;
    }
    client.deleteForward(count);
    this.lastCommit = text;
    client.insertText(text);
  }

  /** 次选 / 三选：position 0=次选(1)，1=三选(2) */
  selectCandidateAt(position: number): void {
    this.selectCandidate(position + 1);
  }

  /** 鸿蒙渠道 open()：显式 viewData action 直达默认浏览器，避免 AppSelector 触发后台启动拒绝。 */
  private openUrl(url: string): void {
    const ctx: InputMethodExtensionContext | undefined = this.appContext;
    if (ctx === undefined) {
      console.error(`[FlyPY] openUrl: no context for ${url}`);
      return;
    }
    const want: Want = { action: 'ohos.want.action.viewData', uri: url };
    ctx.startAbility(want).then(() => {
      console.info(`[FlyPY] openUrl ok: ${url}`);
    }).catch((err: BusinessError) => {
      console.error(`[FlyPY] openUrl failed: ${url} code=${err.code} msg=${err.message}`);
    });
  }

  /** 从功能键盘「设置」键拉起独立设置页（EntryAbility） */
  openSettingsPage(): void {
    const ctx: InputMethodExtensionContext | undefined = this.appContext;
    if (ctx === undefined) {
      console.error('[FlyPY] openSettingsPage: no context');
      return;
    }
    const want: Want = { bundleName: 'cc.flypy.hime', abilityName: 'EntryAbility' };
    ctx.startAbility(want).then(() => {
      console.info('[FlyPY] openSettingsPage ok');
    }).catch((err: BusinessError) => {
      console.error(`[FlyPY] openSettingsPage failed code=${err.code} msg=${err.message}`);
    });
  }

  /** 设置页写入 preferences 后，在键盘面板出现时同步差异到 AppStorage 与核心，保证跨进程一致 */
  async syncSettingsOnResume(): Promise<void> {
    if (this.appContext === undefined) {
      return;
    }
    await this.waitFuncState();
    try {
      const funcPrefs = await preferences.getPreferences(this.appContext as Context, { name: FUNC_STORE_NAME });
      const raw = await funcPrefs.get(FUNC_STATE_KEY, '{}') as string;
      const st = JSON.parse(raw) as Record<string, boolean | string>;
      const cmds: string[] = [];
      const s2t = st['flypy_s2t_on'];
      if (typeof s2t === 'boolean' && (AppStorage.get<boolean>('flypy_s2t_on') ?? false) !== s2t) {
        AppStorage.setOrCreate<boolean>('flypy_s2t_on', s2t);
        cmds.push('ToggleS2t');
      }
      const width = st['flypy_full_width'];
      if (typeof width === 'boolean' && (AppStorage.get<boolean>('flypy_full_width') ?? false) !== width) {
        AppStorage.setOrCreate<boolean>('flypy_full_width', width);
        cmds.push('ToggleWidth');
      }
      const punct = st['flypy_chinese_punct'];
      if (typeof punct === 'boolean' && (AppStorage.get<boolean>('flypy_chinese_punct') ?? true) !== punct) {
        AppStorage.setOrCreate<boolean>('flypy_chinese_punct', punct);
        cmds.push('TogglePunct');
      }
      const split = st['flypy_split_on'];
      if (typeof split === 'boolean' && (AppStorage.get<boolean>('flypy_split_on') ?? false) !== split) {
        AppStorage.setOrCreate<boolean>('flypy_split_on', split);
        cmds.push('SchemaSet:engine.codetable.split_input=' + split);
      }
      const dual = st['flypy_dual_lookup_on'];
      if (typeof dual === 'boolean' && (AppStorage.get<boolean>('flypy_dual_lookup_on') ?? true) !== dual) {
        AppStorage.setOrCreate<boolean>('flypy_dual_lookup_on', dual);
        cmds.push('ConfigSet:input.dual_lookup.enable=' + dual);
      }
      const level = st['flypy_func_level'];
      if (typeof level === 'string' && (AppStorage.get<string>('flypy_func_level') ?? 'beginner') !== level) {
        AppStorage.setOrCreate<string>('flypy_func_level', level);
        if (level === 'beginner') {
          cmds.push('SchemaDictSet:qmc=on,qmz=on,upz=on');
        } else if (level === 'normal') {
          cmds.push('SchemaDictSet:qmc=on,qmz=off,upz=off');
        } else if (level === 'expert') {
          cmds.push('SchemaDictSet:qmc=off,qmz=off,upz=off');
        }
      }
      const skin = st['flypy_skin_id'];
      if ((skin === 'danran' || skin === 'xh') && AppStorage.get<string>('flypy_skin_id') !== skin) {
        AppStorage.setOrCreate<string>('flypy_skin_id', skin);
      }
      const theme = st['flypy_theme_mode'];
      if ((theme === 'day' || theme === 'night' || theme === 'auto') &&
          AppStorage.get<string>('flypy_theme_mode') !== theme) {
        AppStorage.setOrCreate<string>('flypy_theme_mode', theme);
      }
      const uiKeys: string[] = [
        'flypy_sound_on', 'flypy_vibrate_on', 'flypy_pop_on', 'flypy_clip_auto_on',
        'flypy_swipe_hints', 'flypy_space_swipe_cursor'
      ];
      for (let i = 0; i < uiKeys.length; i++) {
        const v = st[uiKeys[i]];
        if (typeof v === 'boolean') {
          AppStorage.setOrCreate<boolean>(uiKeys[i], v);
        }
      }
      const layoutKeys: string[] = ['flypy_row_height', 'flypy_side_gap', 'flypy_long_press_delay'];
      for (let i = 0; i < layoutKeys.length; i++) {
        const v = st[layoutKeys[i]];
        if (typeof v === 'string' && v.length > 0) {
          AppStorage.setOrCreate<string>(layoutKeys[i], v);
        }
      }
      const floating = st['flypy_floating'];
      if (typeof floating === 'boolean' &&
          (AppStorage.get<boolean>('flypy_floating') ?? false) !== floating) {
        this.setFloatingMode(floating);
      }
      for (let i = 0; i < cmds.length; i++) {
        console.info(`[FlyPY] settings sync -> ${this.runCommandResult(cmds[i])}`);
      }
      const clipPrefs = await preferences.getPreferences(this.appContext as Context, { name: CLIP_STORE_NAME });
      const clipRaw = await clipPrefs.get(CLIP_STORE_KEY, '[]') as string;
      const parsed = JSON.parse(clipRaw) as string[];
      const clean: string[] = [];
      for (let i = 0; i < parsed.length && clean.length < CLIP_MAX_ITEMS; i++) {
        if (typeof parsed[i] === 'string' && parsed[i].length > 0) {
          clean.push(parsed[i]);
        }
      }
      this.clipItems = clean;
      AppStorage.setOrCreate<string[]>('flypy_clipboard_items', clean.slice());
      console.info(`[FlyPY] settings sync done cmds=${cmds.length} clip=${clean.length}`);
    } catch (err) {
      console.error(`[FlyPY] settings sync failed: ${JSON.stringify(err)}`);
    }
  }

  /** 直通命令实测入口：返回 core 原始结果字符串 */
  runCommandResult(cmd: string): string {
    if (this.core === undefined) {
      return 'core not ready';
    }
    return nativeBridge.runCommand(this.core, cmd) as string;
  }

  /** 编辑框扩展动作：SELECT_ALL / CUT / COPY / PASTE / TAB / SELECT_LINE */
  editorAction(action: string): void {
    const client = this.client;
    if (client === undefined) {
      return;
    }
    try {
      if (action === 'TAB') {
        this.lastCommit = '\t';
        client.insertText('\t');
        return;
      }
      if (action === 'SELECT_LINE') {
        this.selectCurrentLine();
        return;
      }
      if (action === 'PASTE') {
        this.pasteFromSystemPasteboard(client);
        return;
      }
      let ext: inputMethodEngine.ExtendAction = inputMethodEngine.ExtendAction.SELECT_ALL;
      if (action === 'CUT') {
        ext = inputMethodEngine.ExtendAction.CUT;
      } else if (action === 'COPY') {
        ext = inputMethodEngine.ExtendAction.COPY;
      }
      client.sendExtendAction(ext, (err: BusinessError): void => {
        if (err) {
          console.error(`[FlyPY] extendAction ${action} failed: ${JSON.stringify(err)}`);
        } else {
          console.info(`[FlyPY] extendAction ${action} ok`);
          // 宿主复制落盘后再折叠选区，避免打断正在进行的复制
          if (action === 'COPY') {
            setTimeout((): void => {
              this.collapseSelectionAfterCopy(client);
            }, 150);
          }
        }
      });
    } catch (err) {
      console.error(`[FlyPY] editorAction ${action} threw: ${JSON.stringify(err)}`);
    }
  }

  /** 同步当前选区范围（由 KeyboardDelegate.selectionChange 调用） */
  updateSelectionRange(begin: number, end: number): void {
    this.selectionBegin = begin;
    this.selectionEnd = end;
  }

  /** COPY 成功后把选区折叠到末尾，避免编辑框一直保持选中高亮 */
  private collapseSelectionAfterCopy(client: inputMethodEngine.InputClient): void {
    const begin: number = this.selectionBegin;
    const end: number = this.selectionEnd;
    console.info(`[FlyPY] copy collapseSelection range=[${begin},${end}]`);
    if (end > begin && begin >= 0) {
      try {
        client.selectByRangeSync({ start: end, end: end });
        console.info(`[FlyPY] copy collapseSelection [${begin},${end}] -> ${end}`);
        return;
      } catch (err) {
        console.warn(`[FlyPY] collapseSelection sync unavailable: ${JSON.stringify(err)}`);
      }
    }
    // 卓易通 MT 管理器等编辑框不上报 selectionChange 或未实现 selectByRangeSync，
    // 此时光标右移一步通常可脱离选中态，且不依赖文本查询。
    try {
      client.moveCursor(inputMethodEngine.Direction.CURSOR_RIGHT);
      console.info(`[FlyPY] copy collapseSelection by moveCursor RIGHT range=[${begin},${end}]`);
    } catch (err2) {
      console.warn(`[FlyPY] collapseSelection by moveCursor failed: ${JSON.stringify(err2)}`);
      if (end > begin && begin >= 0) {
        client.selectByRange({ start: end, end: end }).catch((err3: BusinessError): void => {
          console.error(`[FlyPY] collapseSelection async failed: ${JSON.stringify(err3)}`);
        });
      }
    }
  }

  /** 长按 v 粘贴：优先由输入法用已授权 READ_PASTEBOARD 自读系统剪贴板纯文本插入；否则回退宿主扩展动作 */
  /** 从 HTML 提取可见纯文本 */
  private stripHtmlText(html: string): string {
    return html
      .replace(/<style[\s\S]*?<\/style>/gi, '')
      .replace(/<script[\s\S]*?<\/script>/gi, '')
      .replace(/<[^>]+>/g, '')
      .replace(/&nbsp;/g, ' ')
      .replace(/&amp;/g, '&')
      .replace(/&lt;/g, '<')
      .replace(/&gt;/g, '>')
      .replace(/\r\n/g, '\n')
      .trim();
  }

  /** 读取系统剪贴板纯文本：先旧 PasteData，再 API12+ UDMF 统一数据，便于定位格式与权限 */
  private readClipboardPlainText(): string {
    try {
      const sp: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
      if (!sp.hasDataSync()) {
        console.info('[FlyPY] pasteFromPasteboard hasData=false');
        return '';
      }
      // 通道 1：旧 PasteData 结构
      const data: pasteboard.PasteData = sp.getDataSync();
      const count: number = data.getRecordCount();
      const mimeList: string[] = [];
      for (let i = 0; i < count; i++) {
        const rec: pasteboard.PasteDataRecord = data.getRecord(i);
        mimeList.push(rec.mimeType);
        if (rec.mimeType === pasteboard.MIMETYPE_TEXT_PLAIN) {
          const text: string = rec.plainText;
          if (text.length > 0) {
            console.info(`[FlyPY] pasteFromPasteboard by PasteData.plainText len=${text.length}`);
            return text;
          }
        }
      }
      if (data.hasType(pasteboard.MIMETYPE_TEXT_PLAIN)) {
        const primary: string = data.getPrimaryText();
        if (primary.length > 0) {
          console.info(`[FlyPY] pasteFromPasteboard by PasteData.primaryText len=${primary.length}`);
          return primary;
        }
      }
      console.warn(`[FlyPY] pasteFromPasteboard PasteData records=${count} mime=[${mimeList.join(',')}]`);
      // 通道 2：API12+ UDMF 统一数据（备忘录等新型编辑控件写入的格式）
      const ud: unifiedDataChannel.UnifiedData = sp.getUnifiedDataSync();
      const records: Array<unifiedDataChannel.UnifiedRecord> = ud.getRecords();
      const udTypes: string[] = [];
      for (let i = 0; i < records.length; i++) {
        const rec: unifiedDataChannel.UnifiedRecord = records[i];
        const t: string = rec.getType();
        udTypes.push(t);
        if (t === uniformTypeDescriptor.UniformDataType.PLAIN_TEXT) {
          const plain: string = (rec as unifiedDataChannel.PlainText).textContent;
          if (plain.length > 0) {
            console.info(`[FlyPY] pasteFromPasteboard by UDMF.PLAIN_TEXT len=${plain.length}`);
            return plain;
          }
        } else if (t === uniformTypeDescriptor.UniformDataType.HTML) {
          const htmlRec: unifiedDataChannel.HTML = rec as unifiedDataChannel.HTML;
          const plainPart: string = htmlRec.plainContent ?? '';
          const stripped: string = plainPart.length > 0
            ? plainPart : this.stripHtmlText(htmlRec.htmlContent);
          if (stripped.length > 0) {
            console.info(`[FlyPY] pasteFromPasteboard by UDMF.HTML len=${stripped.length}`);
            return stripped;
          }
        }
      }
      console.warn(`[FlyPY] pasteFromPasteboard UDMF records=${records.length} types=[${udTypes.join(',')}]`);
      return '';
    } catch (err) {
      console.warn(`[FlyPY] pasteFromPasteboard threw: ${JSON.stringify(err)}, fallback extendAction`);
      return '';
    }
  }

  private pasteFromSystemPasteboard(client: inputMethodEngine.InputClient): void {
    const text: string = this.readClipboardPlainText();
    if (text.length > 0) {
      this.lastCommit = text;
      client.insertText(text);
      console.info(`[FlyPY] pasteFromPasteboard ok len=${text.length}`);
      return;
    }
    console.warn('[FlyPY] pasteFromPasteboard no plain text, fallback extendAction');
    client.sendExtendAction(inputMethodEngine.ExtendAction.PASTE, (err: BusinessError): void => {
      if (err) {
        console.error(`[FlyPY] extendAction PASTE failed: ${JSON.stringify(err)}`);
      } else {
        console.info(`[FlyPY] extendAction PASTE ok`);
      }
    });
  }

  /** 给异步 IPC 加超时保护，避免三方编辑控件未实现回调时永久挂起 */
  private async ipcString(tag: string, p: Promise<string>, ms: number): Promise<string> {
    let timer: number = -1;
    const timeout: Promise<string> = new Promise<string>((
      _resolve: (value: string) => void, reject: (reason?: Object) => void
    ): void => {
      timer = setTimeout((): void => {
        reject(new Error(`${tag} ipc timeout ${ms}ms`));
      }, ms);
    });
    try {
      return await Promise.race<string>([p, timeout]);
    } finally {
      if (timer >= 0) {
        clearTimeout(timer);
      }
    }
  }

  private async ipcNumber(tag: string, p: Promise<number>, ms: number): Promise<number> {
    let timer: number = -1;
    const timeout: Promise<number> = new Promise<number>((
      _resolve: (value: number) => void, reject: (reason?: Object) => void
    ): void => {
      timer = setTimeout((): void => {
        reject(new Error(`${tag} ipc timeout ${ms}ms`));
      }, ms);
    });
    try {
      return await Promise.race<number>([p, timeout]);
    } finally {
      if (timer >= 0) {
        clearTimeout(timer);
      }
    }
  }

  /** 计算光标所在行的 [行首, 行尾] 全文绝对索引（不含换行符）；同步接口不可用时降级为带超时的异步 IPC */
  private async currentLineInfo(client: inputMethodEngine.InputClient): Promise<LineInfo> {
    const QUERY_LEN: number = 256;
    const IPC_TIMEOUT_MS: number = 800;
    // 部分三方编辑控件（如卓易通 MT 管理器）未实现 *Sync 同步查询，返回 12800003；
    // 异步 IPC 也可能无回调，故每一步都加超时与分步日志，避免静默挂起。
    let before: string = '';
    try {
      before = client.getForwardSync(QUERY_LEN);
      console.info(`[FlyPY] lineInfo getForwardSync ok len=${before.length}`);
    } catch (err) {
      console.warn(`[FlyPY] getForwardSync unavailable: ${JSON.stringify(err)}, try async`);
      try {
        before = await this.ipcString('getForward', client.getForward(QUERY_LEN), IPC_TIMEOUT_MS);
        console.info(`[FlyPY] lineInfo getForward async ok len=${before.length}`);
      } catch (err2) {
        console.error(`[FlyPY] lineInfo getForward failed: ${JSON.stringify(err2)}`);
        throw new Error('getForward async failed');
      }
    }
    let after: string = '';
    try {
      after = client.getBackwardSync(QUERY_LEN);
      console.info(`[FlyPY] lineInfo getBackwardSync ok len=${after.length}`);
    } catch (err) {
      console.warn(`[FlyPY] getBackwardSync unavailable: ${JSON.stringify(err)}, try async`);
      try {
        after = await this.ipcString('getBackward', client.getBackward(QUERY_LEN), IPC_TIMEOUT_MS);
        console.info(`[FlyPY] lineInfo getBackward async ok len=${after.length}`);
      } catch (err2) {
        console.error(`[FlyPY] lineInfo getBackward failed: ${JSON.stringify(err2)}`);
        throw new Error('getBackward async failed');
      }
    }
    let idx: number = -1;
    try {
      idx = client.getTextIndexAtCursorSync();
    } catch (err) {
      console.warn(`[FlyPY] getTextIndexAtCursorSync unavailable, try async`);
      try {
        idx = await this.ipcNumber('getTextIndexAtCursor', client.getTextIndexAtCursor(), IPC_TIMEOUT_MS);
      } catch (err2) {
        console.warn(`[FlyPY] getTextIndexAtCursor async unavailable; fallback to forward length`);
        if (before.length >= QUERY_LEN) {
          throw new Error('cursor index unavailable and forward truncated');
        }
        idx = before.length;
      }
    }
    const preNl: number = before.lastIndexOf('\n');
    const beforeInLine: string = before.slice(preNl + 1);
    const nextNl: number = after.indexOf('\n');
    const afterInLine: string = nextNl < 0 ? after : after.slice(0, nextNl);
    const info: LineInfo = {
      idx: idx,
      start: idx - beforeInLine.length,
      end: idx + afterInLine.length,
      beforeInLine: beforeInLine,
      afterInLine: afterInLine
    };
    return info;
  }

  /** 选中光标所在行（不含换行），用于 shift 下滑：不落到 SELECT_ALL */
  private async selectCurrentLine(): Promise<void> {
    const client = this.client;
    if (client === undefined) {
      return;
    }
    try {
      const info: LineInfo = await this.currentLineInfo(client);
      if (info.end <= info.start) {
        return;
      }
      try {
        client.selectByRangeSync({ start: info.start, end: info.end });
      } catch (err) {
        console.warn(`[FlyPY] selectByRangeSync unavailable: ${JSON.stringify(err)}, try async`);
        await client.selectByRange({ start: info.start, end: info.end });
      }
      console.info(`[FlyPY] selectCurrentLine [${info.start},${info.end}] cursor=${info.idx}`);
    } catch (err) {
      // 编辑框不支持行查询时不做 SELECT_ALL 全选，避免误伤全文
      console.error(`[FlyPY] selectCurrentLine unavailable: ${JSON.stringify(err)}`);
    }
  }

  /** 光标步进移动（空格左右端起滑） */
  moveCursorBy(delta: number): void {
    const client = this.client;
    if (client === undefined || delta === 0) {
      return;
    }
    const dir = delta < 0
      ? inputMethodEngine.Direction.CURSOR_LEFT
      : inputMethodEngine.Direction.CURSOR_RIGHT;
    const times = Math.abs(delta);
    for (let i = 0; i < times; i++) {
      client.moveCursor(dir);
    }
  }

  /** 撤销：有未上屏编码/候选时先清空候选窗并归零核心，否则撤销最近一次上屏 */
  undoLastCommit(): void {
    const frame = AppStorage.get<FlypyFrame>('flypy_frame');
    const cands = AppStorage.get<FlypyCandidateItem[]>('flypy_candidates');
    const preeditLen: number = frame === undefined ? 0 : frame.preedit.length;
    const hasComposing: boolean =
      (frame !== undefined && (frame.preedit.length > 0 || frame.hasCandidates)) ||
      (cands !== undefined && cands.length > 0);
    if (hasComposing) {
      this.clearCode(preeditLen);
      return;
    }
    const client = this.client;
    if (client === undefined || this.lastCommit.length === 0) {
      return;
    }
    this.deletedText = this.lastCommit;
    this.lastCommit = '';
    client.deleteForward(this.deletedText.length);
  }

  /** 恢复最近一次撤销 / 左滑删除的内容 */
  restoreDeleted(): void {
    const client = this.client;
    if (client === undefined || this.deletedText.length === 0) {
      return;
    }
    this.lastCommit = this.deletedText;
    client.insertText(this.deletedText);
    this.deletedText = '';
  }

  /** 上滑回车：有候选时把当前首选上屏并重复一次（如 kj → 看看），否则重复最近一次上屏文本 */
  repeatLastCommit(): void {
    const client = this.client;
    const cands = AppStorage.get<FlypyCandidateItem[]>('flypy_candidates');
    if (cands !== undefined && cands.length > 0) {
      const prev: string = this.lastCommit;
      this.lastCommit = '';
      this.selectCandidate(cands[0].index);
      const committed: string = this.lastCommit;
      if (committed.length > 0 && client !== undefined) {
        client.insertText(committed);
      } else if (committed.length === 0) {
        this.lastCommit = prev;
      }
      return;
    }
    if (client === undefined || this.lastCommit.length === 0) {
      return;
    }
    client.insertText(this.lastCommit);
  }

  /** 删除光标所在整行（行首到行尾，不含换行）并缓存，供回车下滑恢复 */
  async deleteCurrentLine(): Promise<void> {
    const client = this.client;
    if (client === undefined) {
      return;
    }
    try {
      const frame = AppStorage.get<FlypyFrame>('flypy_frame');
      if (frame !== undefined && frame.preedit.length > 0) {
        this.clearCode(frame.preedit.length);
      }
      const info: LineInfo = await this.currentLineInfo(client);
      const line: string = info.beforeInLine + info.afterInLine;
      if (line.length === 0) {
        return;
      }
      this.deletedLineText = line;
      if (info.afterInLine.length > 0) {
        try {
          client.deleteBackwardSync(info.afterInLine.length);
        } catch (err) {
          console.warn(`[FlyPY] deleteBackwardSync unavailable: ${JSON.stringify(err)}, try async`);
          await client.deleteBackward(info.afterInLine.length);
        }
      }
      if (info.beforeInLine.length > 0) {
        try {
          client.deleteForwardSync(info.beforeInLine.length);
        } catch (err) {
          console.warn(`[FlyPY] deleteForwardSync unavailable: ${JSON.stringify(err)}, try async`);
          await client.deleteForward(info.beforeInLine.length);
        }
      }
      console.info(`[FlyPY] deleteCurrentLine len=${line.length} before=${info.beforeInLine.length} after=${info.afterInLine.length}`);
    } catch (err) {
      console.error(`[FlyPY] deleteCurrentLine threw: ${JSON.stringify(err)}, fallback single delete`);
      try {
        client.deleteForward(1).catch((err2: BusinessError): void => {
          console.error(`[FlyPY] deleteCurrentLine fallback failed: ${JSON.stringify(err2)}`);
        });
        console.warn('[FlyPY] deleteCurrentLine fallback deleteForward(1) sent');
      } catch (err3) {
        console.error(`[FlyPY] deleteCurrentLine fallback threw: ${JSON.stringify(err3)}`);
      }
    }
  }

  /** 恢复被删行 */
  restoreDeletedLine(): void {
    const client = this.client;
    if (client === undefined || this.deletedLineText.length === 0) {
      return;
    }
    this.lastCommit = this.deletedLineText;
    client.insertText(this.deletedLineText);
    this.deletedLineText = '';
  }

  /** 左滑一步删除并缓存；不松手右滑可恢复 */
  swipeDeleteOne(): void {
    const client = this.client;
    if (client === undefined) {
      return;
    }
    try {
      const idx: number = client.getTextIndexAtCursorSync();
      client.getForward(128).then((text: string): void => {
        const before = text.slice(0, Math.min(idx, text.length));
        const ch = before.length > 0 ? before.slice(before.length - 1) : '';
        this.deletedText = ch + this.deletedText;
        client.deleteForward(1);
      }).catch((): void => {
        client.deleteForward(1);
      });
    } catch (_err) {
      client.deleteForward(1);
    }
  }

  /** 加载自有剪贴板历史；不读系统剪贴板，无受限权限依赖。 */
  private async initClipboard(context: Context): Promise<void> {
    try {
      this.clipPrefs = await preferences.getPreferences(context, { name: CLIP_STORE_NAME });
      const raw = await this.clipPrefs.get(CLIP_STORE_KEY, '[]') as string;
      const parsed = JSON.parse(raw) as string[];
      const clean: string[] = [];
      for (let i = 0; i < parsed.length && clean.length < CLIP_MAX_ITEMS; i++) {
        if (typeof parsed[i] === 'string' && parsed[i].length > 0) {
          clean.push(parsed[i]);
        }
      }
      this.clipItems = clean;
    } catch (err) {
      console.error(`[FlyPY] initClipboard failed: ${JSON.stringify(err)}`);
      this.clipItems = [];
    }
    AppStorage.setOrCreate<string[]>('flypy_clipboard_items', this.clipItems.slice());
    this.captureSystemClipboard('init');
  }

  /**
   * 按系统剪贴板变更计数补采纯文本到自有历史列表。
   * getChangeCount 无需受限权限；仅在计数变化时读一次系统剪贴板（已授权 READ_PASTEBOARD）。
   * 触发点：进程启动、输入焦点绑定、下滑 x 打开剪贴板面板。
   */
  captureSystemClipboard(reason: string): void {
    // 设置页「自动收录系统剪贴板」开关：关闭后停止自动采集（面板内手工「存入」仍可用）
    const autoOn: boolean = AppStorage.get<boolean>('flypy_clip_auto_on') ?? true;
    if (!autoOn) {
      return;
    }
    let changeCount: number = -1;
    // 打开面板属于用户主动读取，强制采一次（addClipboardItem 自带去重置顶）；
    // 启动/聚焦按变更计数节流，避免每次聚焦都读剪贴板。
    if (reason !== 'open') {
      try {
        changeCount = pasteboard.getSystemPasteboard().getChangeCount();
      } catch (err) {
        console.warn(`[FlyPY] clipboard getChangeCount failed reason=${reason}: ${JSON.stringify(err)}`);
        return;
      }
      if (changeCount === this.lastClipChangeCount) {
        return;
      }
      this.lastClipChangeCount = changeCount;
    }
    const text: string = this.readClipboardPlainText();
    if (text.length === 0) {
      console.info(`[FlyPY] clipboard capture empty reason=${reason} changeCount=${changeCount}`);
      return;
    }
    this.addClipboardItem(text)
      .then((): void => {
        console.info(`[FlyPY] clipboard captured reason=${reason} changeCount=${changeCount} len=${text.length}`);
      })
      .catch((err: Object): void => {
        console.error(`[FlyPY] clipboard auto addClipboardItem failed: ${JSON.stringify(err)}`);
      });
  }

  private async flushClipboard(): Promise<void> {
    AppStorage.setOrCreate<string[]>('flypy_clipboard_items', this.clipItems.slice());
    if (this.clipPrefs === undefined) {
      return;
    }
    try {
      await this.clipPrefs.put(CLIP_STORE_KEY, JSON.stringify(this.clipItems));
      await this.clipPrefs.flush();
    } catch (err) {
      console.error(`[FlyPY] flushClipboard failed: ${JSON.stringify(err)}`);
    }
  }

  clipboardItems(): string[] {
    return this.clipItems.slice();
  }

  /** 进程启动时恢复功能页开关展示状态（不写核心配置，核心真值以磁盘为准） */
  private async initFuncState(context: Context): Promise<void> {
    if (this.funcStateInited) {
      return;
    }
    this.funcStateInited = true;
    try {
      this.funcPrefs = await preferences.getPreferences(context, { name: FUNC_STORE_NAME });
      const raw = await this.funcPrefs.get(FUNC_STATE_KEY, '{}') as string;
      const st = JSON.parse(raw) as Record<string, boolean | string>;
      const boolKeys: string[] = [
        'flypy_s2t_on', 'flypy_full_width', 'flypy_chinese_punct',
        'flypy_split_on', 'flypy_dual_lookup_on', 'flypy_floating',
        'flypy_sound_on', 'flypy_vibrate_on', 'flypy_pop_on',
        'flypy_clip_auto_on', 'flypy_swipe_hints', 'flypy_space_swipe_cursor', 'flypy_embed_preedit'
      ];
      for (let i = 0; i < boolKeys.length; i++) {
        const v = st[boolKeys[i]];
        if (typeof v === 'boolean') {
          AppStorage.setOrCreate<boolean>(boolKeys[i], v);
        }
      }
      if (typeof st['flypy_func_level'] === 'string') {
        AppStorage.setOrCreate<string>('flypy_func_level', st['flypy_func_level'] as string);
      }
      // 手动锁定的日夜模式需要跨输入法进程重建恢复，否则 onCreate 重置 auto 后会被系统色拉回夜间
      if (typeof st['flypy_theme_mode'] === 'string') {
        const mode: string = st['flypy_theme_mode'] as string;
        if (mode === 'day' || mode === 'night' || mode === 'auto') {
          AppStorage.setOrCreate<string>('flypy_theme_mode', mode);
        }
      }
      if (typeof st['flypy_skin_id'] === 'string') {
        const skin: string = st['flypy_skin_id'] as string;
        if (skin === 'danran' || skin === 'xh') {
          AppStorage.setOrCreate<string>('flypy_skin_id', skin);
        }
      }
      const numKeys: string[] = ['flypy_row_height', 'flypy_side_gap', 'flypy_long_press_delay'];
      for (let i = 0; i < numKeys.length; i++) {
        const v = st[numKeys[i]];
        if (typeof v === 'string' && v.length > 0) {
          AppStorage.setOrCreate<string>(numKeys[i], v);
        }
      }
      WindCoreBridge.applyKeyboardHeight(AppStorage.get<boolean>('flypy_floating') === true);
      console.info(`[FlyPY] func state restored: ${raw}`);
    } catch (err) {
      console.error(`[FlyPY] initFuncState failed: ${JSON.stringify(err)}`);
    } finally {
      // 无论恢复成功与否都放行键盘面板首帧，避免 waitFuncState 永久挂起
      AppStorage.setOrCreate<boolean>('flypy_func_ready', true);
    }
  }

  async saveFunctionState(key: string, value: boolean | string): Promise<void> {
    const prefs = this.funcPrefs;
    if (prefs === undefined) {
      return;
    }
    try {
      const raw = await prefs.get(FUNC_STATE_KEY, '{}') as string;
      const st = JSON.parse(raw) as Record<string, boolean | string>;
      st[key] = value;
      await prefs.put(FUNC_STATE_KEY, JSON.stringify(st));
      await prefs.flush();
    } catch (err) {
      console.error(`[FlyPY] saveFunctionState failed: ${JSON.stringify(err)}`);
    }
  }

  /** 新增条目：同内容去重并置顶，最多 20 条按时间淘汰。 */
  async addClipboardItem(text: string): Promise<void> {
    const t = text.trim();
    if (t.length === 0) {
      return;
    }
    const next: string[] = [t];
    for (let i = 0; i < this.clipItems.length && next.length < CLIP_MAX_ITEMS; i++) {
      if (this.clipItems[i] !== t) {
        next.push(this.clipItems[i]);
      }
    }
    this.clipItems = next;
    await this.flushClipboard();
  }

  async deleteClipboardItem(index: number): Promise<void> {
    if (index < 0 || index >= this.clipItems.length) {
      return;
    }
    const next: string[] = [];
    for (let i = 0; i < this.clipItems.length; i++) {
      if (i !== index) {
        next.push(this.clipItems[i]);
      }
    }
    this.clipItems = next;
    await this.flushClipboard();
  }

  async clearClipboardItems(): Promise<void> {
    this.clipItems = [];
    await this.flushClipboard();
  }

  /** 剪贴板条目上屏：先清编码残影，再直通插入文本。 */
  insertClipboardText(text: string): void {
    this.clearPreview();
    AppStorage.setOrCreate<FlypyFrame>('flypy_frame', EMPTY_FRAME);
    AppStorage.setOrCreate<FlypyCandidateItem[]>('flypy_candidates', []);
    this.insertTextRaw(text);
  }

  version(): string {
    return nativeBridge.version();
  }
}

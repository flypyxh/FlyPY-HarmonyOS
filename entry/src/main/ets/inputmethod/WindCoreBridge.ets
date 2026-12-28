import nativeBridge, {
  HarmonyCore,
  KeyResult,
  CandidateWindow,
  CandidateUpdate,
  InputStatus,
  EditOp
} from 'libwind_harmony_napi.so';
import { inputMethodEngine } from '@kit.IMEKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { Context } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { preferences } from '@kit.ArkData';

const CLIP_STORE_NAME: string = 'flypy_clipboard';
const CLIP_STORE_KEY: string = 'clipboard_items';
const CLIP_MAX_ITEMS: number = 20;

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

/** 唯一负责把 native C ABI 与 IMEKit InputClient 连接起来的桥接层。 */
export class WindCoreBridge {
  private static readonly INSTANCE: WindCoreBridge = new WindCoreBridge();
  private static floatingPanel?: inputMethodEngine.Panel;

  static setFloatingPanel(panel: inputMethodEngine.Panel | undefined): void {
    WindCoreBridge.floatingPanel = panel;
  }

  static getFloatingPanel(): inputMethodEngine.Panel | undefined {
    return WindCoreBridge.floatingPanel;
  }
  private core?: HarmonyCore;
  private client?: inputMethodEngine.InputClient;
  private pendingClient?: inputMethodEngine.InputClient;
  private initializing: boolean = false;
  private previewActive: boolean = false;
  /** 手势/反馈用：最近一次上屏文本与被删文本缓冲 */
  private lastCommit: string = '';
  private deletedText: string = '';
  private deletedLineText: string = '';
  /** 自有剪贴板历史（preferences 本地持久化，无受限权限） */
  private clipPrefs?: preferences.Preferences;
  private clipItems: string[] = [];

  static getInstance(): WindCoreBridge {
    return WindCoreBridge.INSTANCE;
  }

  init(filesDir: string, cacheDir: string, context?: Context): void {
    if (this.core !== undefined || this.initializing) {
      return;
    }
    this.initializing = true;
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
        AppStorage.setOrCreate<FlypyFrame>('flypy_frame', EMPTY_FRAME);
        AppStorage.setOrCreate<FlypyCandidateItem[]>('flypy_candidates', []);
      } else if (env.type === 'status') {
        const status = env.data as InputStatus;
        AppStorage.setOrCreate<boolean>('flypy_chinese', status.chinese_mode);
        console.info(`[FlyPY] status: icon=${status.icon_label} zh=${status.chinese_mode}`);
      } else if (env.type === 'toast') {
        const toast = env.data as ToastData;
        console.info(`[FlyPY] toast: ${toast.text}`);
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
    try {
      const result = JSON.parse(json) as KeyResult;
      const ops: EditOp[] = result.ops;
      console.info(`[FlyPY] result consumed=${result.consumed} ops=${ops.length} raw=${json}`);
      for (let i = 0; i < ops.length; i++) {
        const op: EditOp = ops[i];
        this.applyOp(op);
      }
      // 核心声明未消费且未给编辑指令（英文模式/未绑定键直通）：由宿主原样上屏。
      if (!result.consumed && ops.length === 0 && kind !== undefined) {
        this.applyPassthrough(kind, ch === undefined ? 0 : ch, shifted === undefined ? 0 : shifted);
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
    if (frameDirty || candsDirty) {
      AppStorage.setOrCreate<FlypyFrame>('flypy_frame', EMPTY_FRAME);
      AppStorage.setOrCreate<FlypyCandidateItem[]>('flypy_candidates', []);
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

  selectCandidate(index: number): void {
    if (this.core === undefined) {
      return;
    }
    this.applyResult(nativeBridge.selectCandidate(this.core, index));
  }

  runCommand(cmd: string): void {
    if (this.core === undefined) {
      return;
    }
    nativeBridge.runCommand(this.core, cmd);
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
  clearCode(preeditLen: number): void {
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
    this.clearPreview();
    AppStorage.setOrCreate<FlypyFrame>('flypy_frame', EMPTY_FRAME);
    AppStorage.setOrCreate<FlypyCandidateItem[]>('flypy_candidates', []);
    console.info('[FlyPY] clearCode -> core cleared, editor untouched');
  }

  /** 中文态 shift 锁定大写时：字母直接上屏大写，不进编码 */
  insertTextRaw(text: string): void {
    if (this.client === undefined) {
      return;
    }
    this.lastCommit = text;
    this.client.insertText(text);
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
      let ext: inputMethodEngine.ExtendAction = inputMethodEngine.ExtendAction.SELECT_ALL;
      if (action === 'CUT') {
        ext = inputMethodEngine.ExtendAction.CUT;
      } else if (action === 'COPY') {
        ext = inputMethodEngine.ExtendAction.COPY;
      } else if (action === 'PASTE') {
        ext = inputMethodEngine.ExtendAction.PASTE;
      }
      client.sendExtendAction(ext, (err: BusinessError): void => {
        if (err) {
          console.error(`[FlyPY] extendAction ${action} failed: ${JSON.stringify(err)}`);
        } else {
          console.info(`[FlyPY] extendAction ${action} ok`);
        }
      });
    } catch (err) {
      console.error(`[FlyPY] editorAction ${action} threw: ${JSON.stringify(err)}`);
    }
  }

  /** 计算光标所在行的 [行首, 行尾] 全文绝对索引（不含换行符） */
  private currentLineInfo(client: inputMethodEngine.InputClient): LineInfo {
    const idx: number = client.getTextIndexAtCursorSync();
    const before: string = client.getForwardSync(2048);
    const after: string = client.getBackwardSync(2048);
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
  selectCurrentLine(): void {
    const client = this.client;
    if (client === undefined) {
      return;
    }
    try {
      const info: LineInfo = this.currentLineInfo(client);
      if (info.end <= info.start) {
        return;
      }
      client.selectByRangeSync({ start: info.start, end: info.end });
      console.info(`[FlyPY] selectCurrentLine [${info.start},${info.end}] cursor=${info.idx}`);
    } catch (err) {
      console.error(`[FlyPY] selectCurrentLine threw: ${JSON.stringify(err)}`);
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
  deleteCurrentLine(): void {
    const client = this.client;
    if (client === undefined) {
      return;
    }
    try {
      const frame = AppStorage.get<FlypyFrame>('flypy_frame');
      if (frame !== undefined && frame.preedit.length > 0) {
        this.clearCode(frame.preedit.length);
      }
      const info: LineInfo = this.currentLineInfo(client);
      const line: string = info.beforeInLine + info.afterInLine;
      if (line.length === 0) {
        return;
      }
      this.deletedLineText = line;
      if (info.afterInLine.length > 0) {
        client.deleteBackwardSync(info.afterInLine.length);
      }
      if (info.beforeInLine.length > 0) {
        client.deleteForwardSync(info.beforeInLine.length);
      }
      console.info(`[FlyPY] deleteCurrentLine len=${line.length} before=${info.beforeInLine.length} after=${info.afterInLine.length}`);
    } catch (err) {
      console.error(`[FlyPY] deleteCurrentLine threw: ${JSON.stringify(err)}`);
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

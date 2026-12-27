import nativeBridge, {
  HarmonyCore,
  KeyResult,
  CandidateWindow,
  CandidateUpdate,
  InputStatus,
  EditOp
} from 'libwind_harmony_napi.so';
import { inputMethodEngine } from '@kit.IMEKit';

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
}

interface CoreEvent {
  type: string;
  data: Object;
}

interface ToastData {
  text: string;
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
  private core?: HarmonyCore;
  private client?: inputMethodEngine.InputClient;

  static getInstance(): WindCoreBridge {
    return WindCoreBridge.INSTANCE;
  }

  init(filesDir: string, cacheDir: string): void {
    if (this.core !== undefined) {
      return;
    }
    AppStorage.setOrCreate<FlypyFrame>('flypy_frame', EMPTY_FRAME);
    AppStorage.setOrCreate<FlypyCandidateItem[]>('flypy_candidates', []);
    this.core = nativeBridge.createCore(
      filesDir + '/data',
      filesDir + '/user',
      cacheDir,
      'flypy',
      (json: string): void => {
        this.onEvent(json);
      }
    );
  }

  bindInputClient(client: inputMethodEngine.InputClient): void {
    if (this.core === undefined) {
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
    this.client = undefined;
    AppStorage.setOrCreate<FlypyFrame>('flypy_frame', EMPTY_FRAME);
    AppStorage.setOrCreate<FlypyCandidateItem[]>('flypy_candidates', []);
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
        this.refreshCandidates();
      } else if (env.type === 'hide_candidates') {
        AppStorage.setOrCreate<FlypyFrame>('flypy_frame', EMPTY_FRAME);
        AppStorage.setOrCreate<FlypyCandidateItem[]>('flypy_candidates', []);
      } else if (env.type === 'status') {
        const status = env.data as InputStatus;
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
      const win = JSON.parse(nativeBridge.candidates(this.core, 0, 32)) as CandidateWindow;
      const items: FlypyCandidateItem[] = [];
      for (let i = 0; i < win.items.length; i++) {
        items.push({ text: win.items[i], index: win.offset + i });
      }
      AppStorage.setOrCreate<FlypyCandidateItem[]>('flypy_candidates', items);
    } catch (err) {
      console.error(`[FlyPY] refreshCandidates failed: ${JSON.stringify(err)}`);
    }
  }

  private applyResult(json: string): void {
    if (this.client === undefined) {
      return;
    }
    try {
      const result = JSON.parse(json) as KeyResult;
      const ops: EditOp[] = result.ops;
      for (let i = 0; i < ops.length; i++) {
        const op: EditOp = ops[i];
        this.applyOp(op);
      }
    } catch (err) {
      console.error(`[FlyPY] applyResult failed: ${JSON.stringify(err)}`);
    }
  }

  private applyOp(op: EditOp): void {
    const client = this.client;
    if (client === undefined) {
      return;
    }
    switch (op.kind) {
      case 0: // Commit
        client.insertText(op.text);
        break;
      case 1: // SetComposition
        client.setPreviewText(op.text, { start: -1, end: -1 });
        break;
      case 2: // DeleteBackward
        client.deleteBackward(op.count);
        break;
      case 3: // ReplaceBackward
        client.deleteBackward(op.count);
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
    this.applyResult(nativeBridge.press(this.core, kind, ch, shifted, source));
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

  version(): string {
    return nativeBridge.version();
  }
}

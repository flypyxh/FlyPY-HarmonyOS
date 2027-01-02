// 设置 App 的会话（小鹤适配版：清风 UI 骨架 + 小鹤 preferences 后端 + IPC 通道）。
// - 清单来自 rawfile/data/settings_manifest.toml（经 tomlToJson 解析）；
// - 设置值来自 FlypyPrefs（flypy_function_state/switches），与输入法扩展共享；
// - IPC 在线时写入后触发输入法进程 runtime.syncSettings 即时同步；离线时由
//   WindCoreBridge.syncSettingsOnResume() 在下次弹键盘时兜底同步。
// 小鹤适配：保留清风 SettingsSession 的界面契约（state / values / nav / toast / ItemWriter）。
import { bundleManager, common, Want } from '@kit.AbilityKit';
import { inputMethod } from '@kit.IMEKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import nativeBridge from 'libwind_harmony_napi.so';
import { TomlTable } from '../../common/Toml';
import { FlypyPrefs } from '../FlypyPrefs';
import { ImeSetup, imeSetupOf } from '../SettingsActivity';
import { SettingItem, SettingsManifestData, parseManifest } from '../SettingsManifest';
import { HomeSummaryState } from '../SettingsScreens';
import { SettingsValues } from '../SettingsValues';
import { FlypyRpcClient, ImeProcessState } from '../../ipc/FlypyRpcClient';
import { ImeStatus, M_SYNC_SETTINGS } from '../../ipc/FlypyRpcMethods';

const DOMAIN = 0x0057;
const TAG = 'FlypySettings';
const BUNDLE = 'cc.flypy.hime';
const MANIFEST_PATH = 'data/settings_manifest.toml';

export function slog(msg: string): void {
  hilog.info(DOMAIN, TAG, '%{public}s', msg);
}

export function parseToml(text: string): TomlTable {
  return JSON.parse(nativeBridge.tomlToJson(text)) as TomlTable;
}

/** 输入法进程的连接状态（界面用）：路线 A 仅用 CONNECTING / READY / FAILED 提示加载态 */
export enum ImeLink {
  CONNECTING,
  READY,
  NOT_CURRENT,
  FAILED,
}

/** 设置页要随之重绘的状态 */
@Observed
export class SettingsState {
  /** 值变了递增（写入、重拉、恢复默认后），各行读它重算 */
  version: number = 0;
  setup: ImeSetup = ImeSetup.ENABLE;
  link: ImeLink = ImeLink.CONNECTING;
  /** 偏好值已读到：此前设置项不显示 */
  loaded: boolean = false;
  activeSchema: string | null = '小鹤音形';
  enabledSchemas: number = 1;
  slowSwitching: string | null = null;
  todayChars: number | null = null;
  /** 输入法进程 IPC 探活结果；null 表示尚未连通或进程不在 */
  imeStatus: ImeStatus | null = null;
}

/** 行控件的写入口 */
export interface ItemWriter {
  /** 写入（乐观，后台提交）；失败经提示报出 */
  write(item: SettingItem, value: Object): void;

  /** 写入并等提交做完，返回错误说明（文本框「保存」用，错误贴在框下） */
  commit(item: SettingItem, value: Object): Promise<string | null>;
}

export class SettingsSession implements ItemWriter {
  private static inst: SettingsSession | null = null;
  readonly prefs: FlypyPrefs = FlypyPrefs.getInstance();
  readonly state: SettingsState = new SettingsState();
  manifest: SettingsManifestData = new SettingsManifestData([], []);
  readonly values: SettingsValues;
  versionName: string = '';
  ctx: common.UIAbilityContext | null = null;
  /** 设置页的导航栈（Navigation 用） */
  readonly nav: NavPathStack = new NavPathStack();
  /** 提示口：界面挂上 promptAction */
  toast: (msg: string) => void = (msg: string): void => slog('toast ' + msg);
  private connecting: Promise<void> | null = null;

  static get(): SettingsSession {
    if (SettingsSession.inst === null) {
      SettingsSession.inst = new SettingsSession();
    }
    return SettingsSession.inst;
  }

  private constructor() {
    this.values = new SettingsValues(this.prefs, (m: string): void => slog(m));
    // 电脑形态才列 desktop 项
    this.values.desktopForm = (deviceInfo.deviceType ?? '') === '2in1';
  }

  /** 进入设置时调一次：清单、版本号 */
  init(ctx: common.UIAbilityContext): void {
    const again = this.ctx !== null;
    // 应用退出后在同一进程里再打开，上下文是新的
    this.ctx = ctx;
    if (again) {
      return;
    }
    try {
      const bytes = ctx.resourceManager.getRawFileContentSync(MANIFEST_PATH);
      this.manifest = parseManifest(parseToml(util.TextDecoder.create('utf-8').decodeToString(bytes)));
    } catch (e) {
      // 清单坏了退回空清单（只剩代码画的页）
      hilog.error(DOMAIN, TAG, '读设置清单失败：%{public}s', (e as Error).message);
    }
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      this.versionName = info.versionName;
    } catch (e) {
      this.versionName = '';
    }
  }

  bump(): void {
    this.state.version++;
  }

  homeSummary(): HomeSummaryState {
    const h = new HomeSummaryState();
    h.activeSchema = this.state.activeSchema;
    h.enabledSchemas = this.state.enabledSchemas;
    h.slowSwitching = this.state.slowSwitching;
    h.todayChars = this.state.todayChars;
    h.versionName = this.versionName;
    return h;
  }

  // ── 输入法启用状态 ──────────────────────────────────────────

  /** 重查「开始使用」的状态（回到本页时：去系统设置启用后返回、切换框关掉后） */
  async refreshSetup(): Promise<void> {
    let current = false;
    let enabled = false;
    try {
      current = inputMethod.getCurrentInputMethod().name === BUNDLE;
    } catch (e) {
      current = false;
    }
    try {
      const st = await inputMethod.getSetting().getInputMethodState();
      enabled = st !== inputMethod.EnabledState.DISABLED;
    } catch (e) {
      // 查询失败（老系统）：退回启用列表
      try {
        const list = await inputMethod.getSetting().getInputMethods(true);
        enabled = list.some((p: inputMethod.InputMethodProperty): boolean => p.name === BUNDLE);
      } catch (e2) {
        enabled = false;
      }
    }
    this.state.setup = imeSetupOf(enabled, current);
  }

  /** 进入（或回到）设置页：读 preferences；并发调用共用一次 */
  connect(): Promise<void> {
    if (this.connecting !== null) {
      return this.connecting;
    }
    this.connecting = this.doConnect().finally((): void => {
      this.connecting = null;
    });
    return this.connecting;
  }

  private async doConnect(): Promise<void> {
    await this.refreshSetup();
    if (!this.state.loaded) {
      this.state.link = ImeLink.CONNECTING;
    }
    await this.loadAll();
    // IPC 探活放在后面：偏好先让界面可用，核心状态随后异步补上
    this.probeIme();
  }

  /** 经 IPC 确认输入法进程在并取一次状态；失败不影响设置页基本功能 */
  private async probeIme(): Promise<void> {
    try {
      const client = FlypyRpcClient.get();
      const st = await client.ensureImeProcess(false);
      if (st === ImeProcessState.RUNNING || st === ImeProcessState.STARTED) {
        this.state.imeStatus = await client.ping();
        slog('rpc ping ok pid=' + this.state.imeStatus.pid + ' coreReady=' + this.state.imeStatus.coreReady);
      } else {
        slog('rpc ensure state=' + st);
      }
    } catch (e) {
      slog('rpc ensure failed: ' + errText(e));
    }
  }

  /** 读小鹤 preferences 并填充 SettingsValues */
  async loadAll(): Promise<void> {
    const ctx = this.ctx;
    if (ctx === null) {
      this.state.link = ImeLink.FAILED;
      return;
    }
    try {
      await this.prefs.init(ctx);
      const raw = await this.prefs.readSwitches();
      this.values.load(raw);
      this.state.activeSchema = '小鹤音形';
      this.state.enabledSchemas = 1;
      this.state.loaded = true;
      this.state.link = ImeLink.READY;
      this.bump();
      slog('loaded switches=' + Object.keys(raw).length);
    } catch (e) {
      slog('读偏好失败：' + errText(e));
      this.state.link = ImeLink.FAILED;
    }
  }

  /** 离开设置页：释放 IPC 探活时持有的输入客户端绑定 */
  release(): void {
    FlypyRpcClient.get().releaseImeProcess();
  }

  /** 偏好落盘后经 IPC 让输入法进程立刻比对同步；不在线时由弹键盘兜底 */
  private notifyImeSync(): void {
    if (this.state.imeStatus === null) {
      return;
    }
    FlypyRpcClient.get().call(M_SYNC_SETTINGS, '{}')
      .then((t: string): void => slog('rpc syncSettings ' + t))
      .catch((e: Error): void => slog('rpc syncSettings failed: ' + e.message));
  }

  // ── 读写 ──────────────────────────────────────────────────────

  write(item: SettingItem, value: Object): void {
    const err = this.values.set(item, value);
    if (err !== null) {
      this.toast(err);
    }
    this.bump();
    this.notifyImeSync();
  }

  async commit(item: SettingItem, value: Object): Promise<string | null> {
    const err = this.values.set(item, value);
    this.bump();
    this.notifyImeSync();
    return err;
  }

  /** preferences 写入已在 set 中异步提交，无需额外 flush */
  async flushAll(): Promise<string | null> {
    return null;
  }

  // ── 外链 ──────────────────────────────────────────────────

  /** 交给浏览器打开（用户协议、帮助页、官网） */
  openUrl(url: string): void {
    const ctx = this.ctx;
    if (ctx === null) {
      return;
    }
    ctx.openLink(url, { appLinkingOnly: false }).catch((e: BusinessError): void => {
      const want: Want = { action: 'ohos.want.action.viewData', entities: ['entity.system.browsable'], uri: url };
      ctx.startAbility(want).catch((e2: BusinessError): void => {
        this.toast('无法打开链接：' + e2.message);
      });
    });
  }

  /** 打开应用市场里本应用的详情页 */
  openAppMarket(uri: string): void {
    const ctx = this.ctx;
    if (ctx === null) {
      return;
    }
    const want: Want = { action: 'ohos.want.action.appdetail', uri: uri };
    ctx.startAbility(want).catch((e: BusinessError): void => {
      this.toast('无法打开应用市场：' + e.message);
    });
  }
}

export function errText(e: Object): string {
  const m = (e as Error).message;
  return m !== undefined && m.length > 0 ? m : String(e);
}

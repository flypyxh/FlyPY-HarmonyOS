// 小鹤音形设置 App 侧 RPC 客户端（裁剪自 flypyxh/WindInputHarmony 的 ipc/RpcClient.ets，MPL-2.0）。
// 经 CommonEvent 把请求交给输入法进程；输入法进程不在时事件会被直接丢弃，靠超时发现，
// 页面打开时先 ensureImeProcess()（attach(false) 拉起但不弹键盘）再发请求。
import { BusinessError, commonEventManager } from '@kit.BasicServicesKit';
import { inputMethod } from '@kit.IMEKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  ERR_NOT_RUNNING, ERR_TIMEOUT, EVENT_REQUEST, EVENT_RESPONSE, MSG_NOT_RUNNING, PUBLISH_TIMEOUT_MS,
  RPC_BUNDLE, RpcClientCore, RpcError, sendWithTimeout,
} from './FlypyRpcProtocol';
import { ImeStatus, M_PING } from './FlypyRpcMethods';

const DOMAIN = 0x0057;
const TAG = 'FlypyRpc';
const DEFAULT_TIMEOUT_MS = 12000;
const PING_TIMEOUT_MS = 1500;
const START_POLL_MS = 600;
const START_POLLS = 8;

export enum ImeProcessState {
  RUNNING = 0,
  STARTED = 1,
  NOT_CURRENT = 2,
  FAILED = 3,
}

function randomNonce(): string {
  return Math.floor(Math.random() * 0x7fffffff).toString(36) + Date.now().toString(36).slice(-4);
}

export class FlypyRpcClient {
  private static instance: FlypyRpcClient | null = null;
  private core: RpcClientCore;
  private subscribed: Promise<void> | null = null;
  private subscriber: commonEventManager.CommonEventSubscriber | null = null;
  private holding: boolean = false;

  static get(): FlypyRpcClient {
    if (FlypyRpcClient.instance === null) {
      FlypyRpcClient.instance = new FlypyRpcClient();
    }
    return FlypyRpcClient.instance;
  }

  private constructor() {
    this.core = new RpcClientCore((frame: string): Promise<void> => this.publish(frame), randomNonce());
  }

  private publish(frame: string): Promise<void> {
    return sendWithTimeout(this.publishOnce(frame), PUBLISH_TIMEOUT_MS);
  }

  private publishOnce(frame: string): Promise<void> {
    return new Promise<void>((resolve: () => void, reject: (e: Error) => void): void => {
      const data: commonEventManager.CommonEventPublishData = { bundleName: RPC_BUNDLE, data: frame };
      commonEventManager.publish(EVENT_REQUEST, data, (err: BusinessError): void => {
        if (err !== undefined && err !== null && err.code) {
          reject(new Error('publish ' + err.code + ' ' + err.message));
        } else {
          resolve();
        }
      });
    });
  }

  /** 订阅应答（首次调用前做一次） */
  private ensureSubscribed(): Promise<void> {
    if (this.subscribed !== null) {
      return this.subscribed;
    }
    const info: commonEventManager.CommonEventSubscribeInfo = {
      events: [EVENT_RESPONSE],
      publisherBundleName: RPC_BUNDLE,
    };
    this.subscribed = commonEventManager.createSubscriber(info)
      .then((sub: commonEventManager.CommonEventSubscriber): void => {
        this.subscriber = sub;
        commonEventManager.subscribe(sub, (err: BusinessError, ev: commonEventManager.CommonEventData): void => {
          if (err !== undefined && err !== null && err.code) {
            hilog.warn(DOMAIN, TAG, '收应答出错：%{public}d %{public}s', err.code, err.message);
            return;
          }
          if (ev.data !== undefined) {
            this.core.onFrame(ev.data);
          }
        });
      });
    this.subscribed.catch((e: BusinessError): void => {
      hilog.error(DOMAIN, TAG, '订阅 RPC 应答失败：%{public}s', e.message);
      this.subscribed = null;
    });
    return this.subscribed;
  }

  callWithTimeout(method: string, argsJson: string, timeoutMs: number): Promise<string> {
    return this.ensureSubscribed()
      .then((): Promise<string> => this.core.call(method, argsJson, timeoutMs))
      .catch((e: Error): Promise<string> => {
        if (e instanceof RpcError && (e as RpcError).code === ERR_TIMEOUT) {
          return Promise.reject(new RpcError(ERR_NOT_RUNNING, MSG_NOT_RUNNING));
        }
        return Promise.reject(e);
      });
  }

  call(method: string, argsJson: string): Promise<string> {
    return this.callWithTimeout(method, argsJson, DEFAULT_TIMEOUT_MS);
  }

  ping(timeoutMs: number = PING_TIMEOUT_MS): Promise<ImeStatus> {
    return this.callWithTimeout(M_PING, '{}', timeoutMs).then((t: string): ImeStatus => JSON.parse(t) as ImeStatus);
  }

  private pingOk(): Promise<boolean> {
    return this.ping().then((): boolean => true, (): boolean => false);
  }

  /** 确保输入法进程在：不作为当前输入法时不尝试拉起 */
  async ensureImeProcess(hold: boolean = false): Promise<ImeProcessState> {
    if (await this.pingOk()) {
      if (hold && !this.holding) {
        await this.attach();
      }
      return ImeProcessState.RUNNING;
    }
    let current = '';
    try {
      current = inputMethod.getCurrentInputMethod().name;
    } catch (e) {
      current = '';
    }
    if (current !== RPC_BUNDLE) {
      hilog.info(DOMAIN, TAG, '当前输入法是 %{public}s，不拉起', current);
      return ImeProcessState.NOT_CURRENT;
    }
    const attached = await this.attach();
    let ok = false;
    for (let i = 0; i < START_POLLS && !ok; i++) {
      await new Promise<void>((resolve: () => void): void => {
        setTimeout(resolve, START_POLL_MS);
      });
      ok = await this.pingOk();
    }
    if (!hold) {
      await this.releaseImeProcess();
    }
    hilog.info(DOMAIN, TAG, 'ensureImeProcess attach=%{public}s ok=%{public}s', String(attached), String(ok));
    return ok ? ImeProcessState.STARTED : ImeProcessState.FAILED;
  }

  /** 以不弹键盘的输入客户端绑定当前输入法，绑定期间框架不会回收输入法进程 */
  private async attach(): Promise<boolean> {
    try {
      const cfg: inputMethod.TextConfig = {
        inputAttribute: {
          textInputType: inputMethod.TextInputType.TEXT,
          enterKeyType: inputMethod.EnterKeyType.NONE,
        },
      };
      await inputMethod.getController().attach(false, cfg);
      this.holding = true;
      return true;
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'attach 失败：%{public}s', (e as BusinessError).message);
      return false;
    }
  }

  async releaseImeProcess(): Promise<void> {
    if (!this.holding) {
      return;
    }
    this.holding = false;
    try {
      await inputMethod.getController().detach();
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'detach 失败：%{public}s', (e as BusinessError).message);
    }
  }
}

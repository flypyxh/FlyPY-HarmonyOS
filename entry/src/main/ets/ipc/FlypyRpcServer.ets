// 小鹤音形输入法进程侧 RPC 服务端（协议核心移植自 flypyxh/WindInputHarmony，MPL-2.0）。
// 生命周期跟 WindInputMethodAbility：onCreate 里 start()，onDestroy 里 stop()。
// 核心未就绪时等最多 READY_WAIT_MS，过时由 dispatch 报 not_ready。
import { BusinessError, commonEventManager } from '@kit.BasicServicesKit';
import { process } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import type { HarmonyCore } from 'libwind_harmony_napi.so';
import {
  ERR_UNAVAILABLE, EVENT_REQUEST, EVENT_RESPONSE, PUBLISH_TIMEOUT_MS,
  RPC_BUNDLE, RpcError, RpcServerCore, sendWithTimeout,
} from './FlypyRpcProtocol';
import { dispatch, RpcHost } from './FlypyRpcMethods';

const DOMAIN = 0x0057;
const TAG = 'FlypyRpc';
const CORE_POLL_MS = 100;

class FlypyRpcHost implements RpcHost {
  private getCore: () => HarmonyCore | undefined;
  private syncSettingsFn: () => Promise<void>;
  private startedAt: number = Date.now();
  private handledCount: number = 0;

  constructor(getCore: () => HarmonyCore | undefined, syncSettings: () => Promise<void>) {
    this.getCore = getCore;
    this.syncSettingsFn = syncSettings;
  }

  syncSettings(): Promise<void> {
    return this.syncSettingsFn();
  }

  core(): HarmonyCore | undefined {
    return this.getCore();
  }

  uptimeMs(): number {
    return Date.now() - this.startedAt;
  }

  handled(): number {
    return this.handledCount;
  }

  noteHandled(): void {
    this.handledCount++;
  }

  async waitCoreReady(ms: number): Promise<HarmonyCore> {
    const deadline = Date.now() + ms;
    while (Date.now() < deadline) {
      const core: HarmonyCore | undefined = this.getCore();
      if (core !== undefined) {
        return core;
      }
      await new Promise<void>((resolve: () => void): void => {
        setTimeout(resolve, CORE_POLL_MS);
      });
    }
    throw new RpcError(ERR_UNAVAILABLE, '输入法核心尚未就绪');
  }
}

export class FlypyRpcServer {
  private static instance: FlypyRpcServer | null = null;
  private subscriber: commonEventManager.CommonEventSubscriber | null = null;
  private core: RpcServerCore | null = null;
  private host: FlypyRpcHost | null = null;
  private stopped: boolean = false;

  static get(): FlypyRpcServer {
    if (FlypyRpcServer.instance === null) {
      FlypyRpcServer.instance = new FlypyRpcServer();
    }
    return FlypyRpcServer.instance;
  }

  start(getCore: () => HarmonyCore | undefined, syncSettings: () => Promise<void>): void {
    this.stopped = false;
    if (this.core !== null) {
      return;
    }
    const host = new FlypyRpcHost(getCore, syncSettings);
    this.host = host;
    this.core = new RpcServerCore(
      (frame: string): Promise<void> => this.publish(frame),
      (method: string, argsJson: string): Promise<string> => {
        host.noteHandled();
        return dispatch(host, method, argsJson);
      }
    );
    const info: commonEventManager.CommonEventSubscribeInfo = {
      events: [EVENT_REQUEST],
      publisherBundleName: RPC_BUNDLE,
    };
    commonEventManager.createSubscriber(info)
      .then((sub: commonEventManager.CommonEventSubscriber): void => {
        if (this.stopped) {
          return;
        }
        this.subscriber = sub;
        commonEventManager.subscribe(sub, (err: BusinessError, ev: commonEventManager.CommonEventData): void => {
          if (err !== undefined && err !== null && err.code) {
            hilog.warn(DOMAIN, TAG, '收请求出错：%{public}d %{public}s', err.code, err.message);
            return;
          }
          if (ev.data !== undefined && this.core !== null) {
            this.core.onFrame(ev.data);
          }
        });
        hilog.info(DOMAIN, TAG, 'RPC 服务端已订阅 pid=%{public}d', process.pid);
      })
      .catch((e: BusinessError): void => {
        hilog.error(DOMAIN, TAG, '订阅 RPC 请求失败：%{public}s', e.message);
      });
  }

  private publish(frame: string): Promise<void> {
    return sendWithTimeout(new Promise<void>((resolve: () => void, reject: (e: Error) => void): void => {
      const data: commonEventManager.CommonEventPublishData = { bundleName: RPC_BUNDLE, data: frame };
      commonEventManager.publish(EVENT_RESPONSE, data, (err: BusinessError): void => {
        if (err !== undefined && err !== null && err.code) {
          reject(new Error('publish ' + err.code + ' ' + err.message));
        } else {
          resolve();
        }
      });
    }), PUBLISH_TIMEOUT_MS);
  }

  stop(): void {
    this.stopped = true;
    this.core = null;
    this.host = null;
    const sub = this.subscriber;
    this.subscriber = null;
    if (sub !== null) {
      commonEventManager.unsubscribe(sub, (err: BusinessError): void => {
        if (err !== undefined && err !== null && err.code) {
          hilog.warn(DOMAIN, TAG, '退订失败：%{public}s', err.message);
        }
      });
    }
  }
}

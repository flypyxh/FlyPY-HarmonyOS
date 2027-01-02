// 小鹤音形 IPC 方法表（裁剪自 flypyxh/WindInputHarmony 的 ipc/RpcMethods.ets，MPL-2.0）。
// 只开放设置页确实需要的只读快照与白名单命令；不开放输入链路（press / candidates / selectCandidate），
// 避免与键盘抢核心组合状态。sync.* 预留给第二步 WebDAV 同步。
import { process } from '@kit.ArkTS';
import nativeBridge, { HarmonyCore } from 'libwind_harmony_napi.so';
import { ERR_BAD_ARGS, ERR_NO_METHOD, ERR_NOT_READY, ERR_UNAVAILABLE, RpcError } from './FlypyRpcProtocol';

export const M_PING: string = 'rpc.ping';
export const M_ECHO: string = 'rpc.echo';
export const M_SYNC_SETTINGS: string = 'runtime.syncSettings';
export const CORE_PREFIX: string = 'core.';
export const SYNC_PREFIX: string = 'sync.';

/** 核心未就绪时服务端最多等待（首装拷数据 + 编词库需要几秒） */
export const READY_WAIT_MS: number = 8000;

/** core.runCommand 白名单前缀；正则式精确匹配在 isCommandAllowed 中完成 */
const ALLOWED_PREFIXES: string[] = [
  'SchemaSet:engine.codetable.split_input=',
  'ConfigSet:input.dual_lookup.enable=',
  'SchemaDictSet:',
];

/** 允许设置页下发的核心命令（避免 Setting App 触发重载崩溃或改动输入状态） */
export function isCommandAllowed(cmd: string): boolean {
  if (cmd === 'ToggleS2t' || cmd === 'ToggleWidth' || cmd === 'TogglePunct' ||
      cmd === 'English' || cmd === 'SelectSchema:0') {
    return true;
  }
  for (let i = 0; i < ALLOWED_PREFIXES.length; i++) {
    if (cmd.startsWith(ALLOWED_PREFIXES[i])) {
      return true;
    }
  }
  return false;
}

export class ImeStatus {
  pid: number;
  coreReady: boolean;
  uptimeMs: number;
  handled: number;

  constructor(pid: number, coreReady: boolean, uptimeMs: number, handled: number) {
    this.pid = pid;
    this.coreReady = coreReady;
    this.uptimeMs = uptimeMs;
    this.handled = handled;
  }
}

/** 输入法进程侧提供的宿主能力 */
export interface RpcHost {
  core(): HarmonyCore | undefined;
  uptimeMs(): number;
  handled(): number;
  waitCoreReady(ms: number): Promise<HarmonyCore>;
  syncSettings(): Promise<void>;
}

function argsArray(argsJson: string): Object[] {
  try {
    const v = JSON.parse(argsJson) as Object;
    if (Array.isArray(v)) {
      return v as Object[];
    }
    throw new Error('args must be an array');
  } catch (e) {
    throw new RpcError(ERR_BAD_ARGS, '参数不是数组：' + (e as Error).message);
  }
}

function argsObject(argsJson: string): Record<string, Object> {
  try {
    const v = JSON.parse(argsJson) as Object;
    if (v !== null && typeof v === 'object' && !Array.isArray(v)) {
      return v as Record<string, Object>;
    }
    throw new Error('args must be an object');
  } catch (e) {
    throw new RpcError(ERR_BAD_ARGS, '参数不是对象：' + (e as Error).message);
  }
}

function aStr(args: Object[], i: number): string {
  const v = args[i];
  if (typeof v !== 'string') {
    throw new RpcError(ERR_BAD_ARGS, '第 ' + (i + 1) + ' 个参数应为字符串');
  }
  return v as string;
}

/**
 * 分派一次 RPC，返回 resultJson（JSON 文本）。
 * 与清风 RpcDispatcher 同契约：成功返回 JSON 文本，失败抛 RpcError。
 */
export async function dispatch(host: RpcHost, method: string, argsJson: string): Promise<string> {
  if (method === M_PING) {
    argsObject(argsJson);
    return JSON.stringify(new ImeStatus(
      process.pid, host.core() !== undefined, host.uptimeMs(), host.handled()
    ));
  }
  if (method === M_ECHO) {
    const o = argsObject(argsJson);
    return JSON.stringify({ data: o['data'] === undefined ? null : o['data'] });
  }
  if (method === M_SYNC_SETTINGS) {
    argsObject(argsJson);
    await host.syncSettings();
    return JSON.stringify({ ok: true });
  }
  if (method.startsWith(SYNC_PREFIX)) {
    throw new RpcError(ERR_UNAVAILABLE, '同步通道尚未启用（第二步接入 WebDAV）');
  }
  if (!method.startsWith(CORE_PREFIX)) {
    throw new RpcError(ERR_NO_METHOD, '未知方法：' + method);
  }
  const name = method.slice(CORE_PREFIX.length);
  const args = argsArray(argsJson);
  const core: HarmonyCore = await host.waitCoreReady(READY_WAIT_MS);
  if (core === undefined) {
    throw new RpcError(ERR_NOT_READY, '输入法正在准备词库，请稍后再试');
  }
  if (name === 'configSnapshot') {
    return JSON.stringify(nativeBridge.configSnapshot(core));
  }
  if (name === 'tomlToJson') {
    return JSON.stringify(nativeBridge.tomlToJson(aStr(args, 0)));
  }
  if (name === 'runCommand') {
    const cmd = aStr(args, 0);
    if (!isCommandAllowed(cmd)) {
      throw new RpcError(ERR_BAD_ARGS, '命令不在白名单：' + cmd);
    }
    return JSON.stringify(nativeBridge.runCommand(core, cmd));
  }
  throw new RpcError(ERR_NO_METHOD, '未知核心方法：' + name);
}

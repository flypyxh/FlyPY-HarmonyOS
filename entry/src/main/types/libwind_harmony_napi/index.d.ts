export interface HarmonyCore {}

export interface EditOp {
  kind: number; // 0=Commit 1=SetComposition 2=DeleteBackward 3=ReplaceBackward 4=MoveCursor
  text: string;
  count: number;
  delta: number;
}

export interface KeyResult {
  consumed: boolean;
  ops: EditOp[];
  mode_changed: boolean;
}

export interface CandidateUpdate {
  preedit: string;
  preedit_caret: number;
  mode_label: string;
  composing: boolean;
  has_candidates: boolean;
  selected: number;
  page: number;
  total_pages: number;
}

export interface InputStatus {
  chinese_mode: boolean;
  latin_input: boolean;
  icon_label: string;
  full_width: boolean;
  chinese_punct: boolean;
  s2t_enabled: boolean;
  s2t_shown: boolean;
}

export interface CandidateWindow {
  items: string[];
  offset: number;
  total: number;
  selected: number;
  comments: string[];
  text_segments: { text: string; role?: string }[][];
  rebuilt: boolean;
}

export interface CoreEventEnvelope {
  type: 'candidates' | 'hide_candidates' | 'status' | 'toast';
  data: CandidateUpdate | InputStatus | { text: string } | Record<string, Object>;
}

declare const nativeBridge: {
  version(): string;
  createCore(
    dataDir: string,
    userRoot: string,
    localRoot: string,
    fallbackSchema: string,
    onEvent?: (eventJson: string) => void
  ): HarmonyCore;
  keyDown(core: HarmonyCore, vk: number, modifiers: number): string;
  press(core: HarmonyCore, kind: number, ch: number, shifted: number, source: number): string;
  setPrecedingText(core: HarmonyCore, text: string): void;
  focusGained(core: HarmonyCore): void;
  focusLost(core: HarmonyCore): void;
  candidates(core: HarmonyCore, offset: number, limit: number): string;
  selectCandidate(core: HarmonyCore, index: number): string;
  runCommand(core: HarmonyCore, command: string): string;
  configSnapshot(core: HarmonyCore): string;
  /** 设置清单解析用：TOML 文本 → JSON 文本 */
  tomlToJson(text: string): string;
};
export default nativeBridge;

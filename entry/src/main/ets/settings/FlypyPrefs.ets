// 小鹤设置偏好层：从原 settings/SettingsStore.ets 原样提炼。
// store 名、键名与 WindCoreBridge.ets 完全一致，App 设置页与输入法扩展进程共享同一份 preferences。
// 小鹤适配：供清风设置骨架的 SettingsSession / SettingsValues 作为后端使用。
import { preferences } from '@kit.ArkData';
import { Context } from '@kit.AbilityKit';

/** 与 WindCoreBridge 完全一致的偏好 store / key，保证 App 设置页与输入法扩展进程共享同一份数据 */
const FUNC_STORE_NAME: string = 'flypy_function_state';
const FUNC_STATE_KEY: string = 'switches';
const CLIP_STORE_NAME: string = 'flypy_clipboard';
const CLIP_STORE_KEY: string = 'clipboard_items';
const CLIP_MAX_ITEMS: number = 20;

export const SWITCH_KEYS: string[] = [
  'flypy_s2t_on', 'flypy_full_width', 'flypy_chinese_punct',
  'flypy_split_on', 'flypy_dual_lookup_on', 'flypy_func_level',
  'flypy_skin_id', 'flypy_theme_mode', 'flypy_floating',
  'flypy_sound_on', 'flypy_vibrate_on', 'flypy_pop_on',
  'flypy_clip_auto_on',
  // 键盘布局与按键手势偏好（第一步扩充）
  'flypy_row_height', 'flypy_side_gap', 'flypy_swipe_hints',
  'flypy_long_press_delay', 'flypy_space_swipe_cursor', 'flypy_embed_preedit'
];

export const DEFAULT_SWITCHES: Record<string, boolean | string> = {
  'flypy_s2t_on': false,
  'flypy_full_width': false,
  'flypy_chinese_punct': true,
  'flypy_split_on': false,
  'flypy_dual_lookup_on': true,
  'flypy_func_level': 'beginner',
  'flypy_skin_id': 'danran',
  'flypy_theme_mode': 'auto',
  'flypy_floating': false,
  'flypy_sound_on': false,
  'flypy_vibrate_on': false,
  'flypy_pop_on': false,
  'flypy_clip_auto_on': true,
  'flypy_row_height': '54',
  'flypy_side_gap': '0',
  'flypy_swipe_hints': true,
  'flypy_long_press_delay': '320',
  'flypy_space_swipe_cursor': true,
  'flypy_embed_preedit': false
};

/** 清单里的小鹤键是否受支持：挡掉未在 WindCoreBridge 登记的死开关 */
export function isKnownSwitch(key: string): boolean {
  return SWITCH_KEYS.includes(key);
}

export class FlypyPrefs {
  private static instance: FlypyPrefs = new FlypyPrefs();
  private funcPrefs?: preferences.Preferences;
  private clipPrefs?: preferences.Preferences;

  static getInstance(): FlypyPrefs {
    return FlypyPrefs.instance;
  }

  async init(context: Context): Promise<void> {
    if (this.funcPrefs === undefined) {
      this.funcPrefs = await preferences.getPreferences(context, { name: FUNC_STORE_NAME });
    }
    if (this.clipPrefs === undefined) {
      this.clipPrefs = await preferences.getPreferences(context, { name: CLIP_STORE_NAME });
    }
  }

  async readSwitches(): Promise<Record<string, boolean | string>> {
    const out: Record<string, boolean | string> = {};
    for (let i = 0; i < SWITCH_KEYS.length; i++) {
      out[SWITCH_KEYS[i]] = DEFAULT_SWITCHES[SWITCH_KEYS[i]];
    }
    if (this.funcPrefs === undefined) {
      return out;
    }
    try {
      const raw = await this.funcPrefs.get(FUNC_STATE_KEY, '{}') as string;
      const st = JSON.parse(raw) as Record<string, boolean | string>;
      for (let i = 0; i < SWITCH_KEYS.length; i++) {
        const key: string = SWITCH_KEYS[i];
        const v = st[key];
        if (typeof v === 'boolean' || typeof v === 'string') {
          out[key] = v;
        }
      }
    } catch (err) {
      console.error(`[FlyPY] settings readSwitches failed: ${JSON.stringify(err)}`);
    }
    return out;
  }

  async writeSwitch(key: string, value: boolean | string): Promise<void> {
    if (this.funcPrefs === undefined) {
      return;
    }
    try {
      const raw = await this.funcPrefs.get(FUNC_STATE_KEY, '{}') as string;
      const st = JSON.parse(raw) as Record<string, boolean | string>;
      st[key] = value;
      await this.funcPrefs.put(FUNC_STATE_KEY, JSON.stringify(st));
      await this.funcPrefs.flush();
    } catch (err) {
      console.error(`[FlyPY] settings writeSwitch failed: ${JSON.stringify(err)}`);
    }
  }

  async readClipboard(): Promise<string[]> {
    if (this.clipPrefs === undefined) {
      return [];
    }
    try {
      const raw = await this.clipPrefs.get(CLIP_STORE_KEY, '[]') as string;
      const parsed = JSON.parse(raw) as string[];
      const out: string[] = [];
      for (let i = 0; i < parsed.length && out.length < CLIP_MAX_ITEMS; i++) {
        if (typeof parsed[i] === 'string' && parsed[i].length > 0) {
          out.push(parsed[i]);
        }
      }
      return out;
    } catch (err) {
      console.error(`[FlyPY] settings readClipboard failed: ${JSON.stringify(err)}`);
      return [];
    }
  }

  async writeClipboard(items: string[]): Promise<void> {
    if (this.clipPrefs === undefined) {
      return;
    }
    const clean: string[] = [];
    for (let i = 0; i < items.length && clean.length < CLIP_MAX_ITEMS; i++) {
      const t = items[i].trim();
      if (t.length > 0) {
        clean.push(t);
      }
    }
    try {
      await this.clipPrefs.put(CLIP_STORE_KEY, JSON.stringify(clean));
      await this.clipPrefs.flush();
    } catch (err) {
      console.error(`[FlyPY] settings writeClipboard failed: ${JSON.stringify(err)}`);
    }
  }
}

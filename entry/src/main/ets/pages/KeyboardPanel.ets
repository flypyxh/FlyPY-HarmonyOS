import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { inputMethod } from '@kit.IMEKit';
import { vibrator } from '@kit.SensorServiceKit';
import { media } from '@kit.MediaKit';
import { audio } from '@kit.AudioKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { FlypyFrame, FlypyCandidateItem, WindCoreBridge } from '../inputmethod/WindCoreBridge';
import { DEFAULT_LAYOUT, GestureAction, KeyDef, LayoutDef, RowDef } from './KeyboardLayout';
import {
  DAY_ICONS, DAY_PALETTE, NIGHT_ICONS, NIGHT_PALETTE, TOP_BAR_ITEMS, TOP_EXPAND_ITEM,
  KeySlotPaint, PaintSpec, PaletteDef, TopBarItem, TopIcons, iconOf, resolveSlot
} from './SkinPalette';

const EMPTY_FRAME: FlypyFrame = {
  preedit: '',
  modeLabel: '',
  composing: false,
  hasCandidates: false,
  page: 1,
  totalPages: 1
};

const HIDE_ITEM: TopBarItem = { id: 'hide', label: '隐藏', icon: 'hide' };
/** 英文 shift 双击进入大写锁定的间隔：按鹤大要求放宽到 2000ms */
const SHIFT_DOUBLE_TAP_MS: number = 2000;

/** @Builder 按引用传递按下态与中英态展示值，驱动键帽局部刷新而不重建整键区 */
interface PressedState {
  pressedId: string;
  face: string;
  hint: string;
}
/** 功能页符号双态：on=true 显示青绿启用符号，on=false 显示黑色关闭符号 */
interface FunctionState {
  symbol: string;
  on: boolean;
}
/** 与系统底栏切换输入法图标 / 小艺图标中心对齐（距边 128px ≈ 42.7vp，按钮宽 44vp → margin 21vp） */
const EDGE_ALIGN_MARGIN: number = 21;

/** 按键音资源名：普通键 / 空格 / 回删 / 回车；后三者缺文件时自动回退到 aj */
const SOUND_NAMES: string[] = ['aj', 'ajkg', 'ajhs', 'ajhc'];

/** 清风智能符号：中文标点在窗口内连续上滑同一键，替换为对应英文标点（smart_method=delete_replace） */
const SMART_PUNCT_WINDOW_MS: number = 1000;
const SMART_PUNCT_MAP: Record<string, string> = {
  '；': ';',
  '！': '!',
  '、': '/',
  '：': ':'
};

interface SmartPunctArm {
  keyId: string;
  from: string;
  to: string;
  at: number;
}

@Entry
@Component
struct KeyboardPanel {
  @StorageLink('flypy_frame') frame: FlypyFrame = EMPTY_FRAME;
  @StorageLink('flypy_candidates') candidates: FlypyCandidateItem[] = [];
  @StorageLink('flypy_chinese') @Watch('onChineseModeChange') chineseMode: boolean = true;
  @StorageLink('flypy_clipboard_items') clipItems: string[] = [];
  @StorageProp('flypy_dark') @Watch('onDarkChange') dark: boolean = false;
  @StorageProp('flypy_is_phone') isPhone: boolean = false;
  @StorageProp('flypy_floating') floating: boolean = false;
  @StorageProp('flypy_auto_num') @Watch('onAutoNumChange') autoNum: boolean = false;
  @StorageProp('flypy_embed_preedit') embed: boolean = false;
  @StorageProp('flypy_punct_swap') punctSwap: boolean = false;
  @StorageProp('flypy_candidate_expanded') expanded: boolean = false;
  @StorageProp('flypy_theme_mode') themeMode: string = 'auto';
  /** 按键音、震动与按键提示浮标默认关闭，由功能页开关运行时打开 */
  @StorageProp('flypy_sound_on') soundOn: boolean = false;
  @StorageProp('flypy_vibrate_on') vibrateOn: boolean = false;
  @StorageProp('flypy_pop_on') popOn: boolean = false;
  /** 功能页状态：简繁/全半/中英标点由核心 status 事件同步，其余由功能页操作同步 */
  @StorageProp('flypy_s2t_on') s2tOn: boolean = false;
  @StorageProp('flypy_full_width') fullWidth: boolean = false;
  @StorageProp('flypy_chinese_punct') chinesePunct: boolean = true;
  @StorageProp('flypy_split_on') splitOn: boolean = false;
  @StorageProp('flypy_dual_lookup_on') dualLookupOn: boolean = false;
  @StorageProp('flypy_func_level') funcLevel: string = 'beginner';
  /** 功能页「键盘结构 / 配色皮肤」选单，'' 表示未展开 */
  @State private funcMenu: string = '';
  @State private palette: PaletteDef = DAY_PALETTE;
  @State private icons: TopIcons = DAY_ICONS;
  @State @Watch('onActiveLayerChange') private activeLayer: string = 'letter';
  @State private clipInput: string = '';
  @State private shiftLocked: boolean = false;
  @State private shiftOnce: boolean = false;
  @State private pressedId: string = '';
  @State private popText: string = '';

  private readonly layout: LayoutDef = DEFAULT_LAYOUT;
  private lastTapTime: number = 0;
  private lastTapId: string = '';
  private shiftOnceAt: number = 0;
  private suppressTap: boolean = false;
  private lastNonTapAt: number = 0;
  private suppressTimer: number = -1;
  private lastGesture: string = 'tap';
  private smartArm?: SmartPunctArm;
  private popTimer: number = -1;
  private repeatTimer: number = -1;
  private soundPool?: media.SoundPool;
  private soundIds: Record<string, number> = {};

  private onDarkChange(): void {
    this.palette = this.dark ? NIGHT_PALETTE : DAY_PALETTE;
    this.icons = this.dark ? NIGHT_ICONS : DAY_ICONS;
    console.warn(`[FlyPY] panel dark=${this.dark} palette=${this.palette.id}`);
  }

  /** 换层会重建 ForEach 键位，旧键抬起事件可能丢失，必须立即清按下态防高亮残留 */
  private onActiveLayerChange(): void {
    this.clearPressed();
  }

  /** 切回中文时解除英文大写锁定/临时大写，避免中文态继续按大写方式输出 */
  private onChineseModeChange(): void {
    this.clearPressed();
    if (this.chineseMode) {
      this.shiftLocked = false;
      this.shiftOnce = false;
      this.lastTapTime = 0;
      this.lastTapId = '';
      console.warn('[FlyPY] chinese mode reset shiftLocked/shiftOnce');
    }
  }

  aboutToAppear(): void {
    if (AppStorage.get<boolean>('flypy_dark') === undefined) {
      try {
        const ctx = getContext(this) as common.ExtensionContext;
        AppStorage.setOrCreate<boolean>('flypy_dark',
          ctx.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
      } catch (_err) {
        AppStorage.setOrCreate<boolean>('flypy_dark', false);
      }
    }
    if (AppStorage.get<boolean>('flypy_sound_on') === undefined) {
      AppStorage.setOrCreate<boolean>('flypy_sound_on', false);
    }
    if (AppStorage.get<boolean>('flypy_vibrate_on') === undefined) {
      AppStorage.setOrCreate<boolean>('flypy_vibrate_on', false);
    }
    if (AppStorage.get<boolean>('flypy_pop_on') === undefined) {
      AppStorage.setOrCreate<boolean>('flypy_pop_on', false);
    }
    this.onDarkChange();
    if (this.autoNum) {
      this.switchLayer('num');
    }
    this.initSounds();
  }

  /** 编辑框属性要求数字层时自动进 num；失焦/切应用复位后回主键盘 */
  private onAutoNumChange(): void {
    if (this.autoNum) {
      if (this.activeLayer !== 'num') {
        this.switchLayer('num');
      }
    } else if (this.activeLayer === 'num') {
      this.switchLayer('letter');
    }
  }

  aboutToDisappear(): void {
    if (this.popTimer >= 0) {
      clearTimeout(this.popTimer);
      this.popTimer = -1;
    }
    if (this.suppressTimer >= 0) {
      clearTimeout(this.suppressTimer);
      this.suppressTimer = -1;
    }
    this.stopRepeatDelete();
    if (this.soundPool !== undefined) {
      this.soundPool.release().catch((): void => {});
      this.soundPool = undefined;
    }
  }

  /** 预加载 rawfile 中的按键音；单个文件缺失不影响其它音效 */
  private async initSounds(): Promise<void> {
    try {
      const ctx = getContext(this) as common.ExtensionContext;
      const pool: media.SoundPool = await media.createSoundPool(SOUND_NAMES.length, {
        usage: audio.StreamUsage.STREAM_USAGE_MUSIC,
        rendererFlags: 0
      });
      this.soundPool = pool;
      for (const name of SOUND_NAMES) {
        const fileName = name + '.ogg';
        try {
          const fd = await ctx.resourceManager.getRawFd(fileName);
          const id = await pool.load(fd.fd, fd.offset, fd.length);
          this.soundIds[name] = id;
        } catch (err) {
          console.warn(`[FlyPY] sound load skipped ${fileName}: ${JSON.stringify(err)}`);
        }
      }
    } catch (err) {
      console.warn(`[FlyPY] sound pool init failed: ${JSON.stringify(err)}`);
    }
  }

  private keySoundName(key: KeyDef): string {
    if (key.slot === 'backspace') {
      return 'ajhs';
    }
    if (key.slot === 'enter') {
      return 'ajhc';
    }
    if (key.id === 'space') {
      return 'ajkg';
    }
    return 'aj';
  }

  /** 按物理键播放对应音效；专属音效缺文件时回退普通键 aj；默认关闭 */
  private playKeySound(key: KeyDef): void {
    if (!this.soundOn || this.soundPool === undefined) {
      return;
    }
    const prefer = this.keySoundName(key);
    const id: number | undefined = this.soundIds[prefer] !== undefined
      ? this.soundIds[prefer] : this.soundIds['aj'];
    if (id === undefined) {
      return;
    }
    try {
      const params: media.PlayParameters = {
        loop: 0,
        rate: audio.AudioRendererRate.RENDER_RATE_NORMAL,
        leftVolume: 1,
        rightVolume: 1,
        priority: 0
      };
      this.soundPool.play(id, params, (err: BusinessError, _streamId: number): void => {
        if (err !== undefined && err !== null) {
          console.warn(`[FlyPY] sound play failed: ${JSON.stringify(err)}`);
        }
      });
    } catch (err) {
      console.warn(`[FlyPY] sound play exception: ${JSON.stringify(err)}`);
    }
  }

  /** 仅短时抑制手势后系统补发的 tap，绝不残留吞掉下一次真实点击 */
  private markNonTapGesture(): void {
    this.suppressTap = true;
    this.lastNonTapAt = Date.now();
    if (this.suppressTimer >= 0) {
      clearTimeout(this.suppressTimer);
    }
    this.suppressTimer = setTimeout((): void => {
      this.suppressTap = false;
      this.suppressTimer = -1;
    }, 400);
  }

  /** 手指落下立即置位按下态，使 _ax 高亮图片从按下到抬起全程渲染 */
  private markPressed(id: string): void {
    this.pressedId = id;
  }

  /** 松开/取消时同步清除仍属于本键的按下态，避免误清另一指 */
  private releasePressed(id: string): void {
    if (this.pressedId === id) {
      this.pressedId = '';
    }
  }

  /** 动作完成/状态重建前同步清除；不依赖 setTimeout，避免面板线程定时器回调不刷新 UI 导致高亮常驻 */
  private clearPressed(): void {
    this.pressedId = '';
  }

  private paintColor(p: PaintSpec): string {
    return p.image === null && p.color.length > 0 ? p.color : '#00000000';
  }

  /** 静态字面量映射：保证 hvigor 编译期收集全部皮肤 PNG 资源，避免动态拼接导致图标丢失 */
  private resourceOf(name: string): Resource {
    switch (name) {
      case 'bdb': return $r('app.media.bdb');
      case 'bdb_ax': return $r('app.media.bdb_ax');
      case 'bdb_ax_ye': return $r('app.media.bdb_ax_ye');
      case 'bdb_ye': return $r('app.media.bdb_ye');
      case 'gnb': return $r('app.media.gnb');
      case 'gnb_ax': return $r('app.media.gnb_ax');
      case 'gnb_ax_ye': return $r('app.media.gnb_ax_ye');
      case 'gnb_ye': return $r('app.media.gnb_ye');
      case 'hcb': return $r('app.media.hcb');
      case 'hcb_ax': return $r('app.media.hcb_ax');
      case 'hcb_ye': return $r('app.media.hcb_ye');
      case 'key': return $r('app.media.key');
      case 'key_ax': return $r('app.media.key_ax');
      case 'kgb': return $r('app.media.kgb');
      case 'kgb_ax': return $r('app.media.kgb_ax');
      case 'kgb_ax_ye': return $r('app.media.kgb_ax_ye');
      case 'kgb_ye': return $r('app.media.kgb_ye');
      case 'tb_caps': return $r('app.media.tb_caps');
      case 'tb_caps_ye': return $r('app.media.tb_caps_ye');
      case 'tb_dx': return $r('app.media.tb_dx');
      case 'tb_dx_ye': return $r('app.media.tb_dx_ye');
      case 'tb_dy': return $r('app.media.tb_dy');
      case 'tb_dy_ye': return $r('app.media.tb_dy_ye');
      case 'tb_en': return $r('app.media.tb_en');
      case 'tb_en_ye': return $r('app.media.tb_en_ye');
      case 'tb_esc': return $r('app.media.tb_esc');
      case 'tb_esc_ye': return $r('app.media.tb_esc_ye');
      case 'tb_fh': return $r('app.media.tb_fh');
      case 'tb_fh_ye': return $r('app.media.tb_fh_ye');
      case 'tb_hc': return $r('app.media.tb_hc');
      case 'tb_hc_ye': return $r('app.media.tb_hc_ye');
      case 'tb_hs': return $r('app.media.tb_hs');
      case 'tb_hs_ye': return $r('app.media.tb_hs_ye');
      case 'tb_kg': return $r('app.media.tb_kg');
      case 'tb_kg_ye': return $r('app.media.tb_kg_ye');
      case 'tb_kgyz': return $r('app.media.tb_kgyz');
      case 'tb_kgyz_ye': return $r('app.media.tb_kgyz_ye');
      case 'vt_back': return $r('app.media.vt_back');
      case 'vt_back_ye': return $r('app.media.vt_back_ye');
      case 'vt_clip': return $r('app.media.vt_clip');
      case 'vt_clip_ye': return $r('app.media.vt_clip_ye');
      case 'vt_cn': return $r('app.media.vt_cn');
      case 'vt_cn_ye': return $r('app.media.vt_cn_ye');
      case 'vt_day': return $r('app.media.vt_day');
      case 'vt_day_ye': return $r('app.media.vt_day_ye');
      case 'vt_en': return $r('app.media.vt_en');
      case 'vt_en_ye': return $r('app.media.vt_en_ye');
      case 'vt_hide': return $r('app.media.vt_hide');
      case 'vt_hide_ye': return $r('app.media.vt_hide_ye');
      case 'vt_open': return $r('app.media.vt_open');
      case 'vt_open_ye': return $r('app.media.vt_open_ye');
      case 'vt_urf': return $r('app.media.vt_urf');
      case 'vt_urf_ye': return $r('app.media.vt_urf_ye');
      default: return $r('app.media.bdb');
    }
  }

  /** 按键提示浮标 + 震动（二者默认关闭，由功能页开关打开） */
  private feedback(text: string): void {
    if (this.popOn) {
      this.popText = text;
      if (this.popTimer >= 0) {
        clearTimeout(this.popTimer);
      }
      this.popTimer = setTimeout((): void => {
        this.popText = '';
        this.popTimer = -1;
      }, 180);
    }
    if (!this.vibrateOn) {
      return;
    }
    try {
      vibrator.startVibration({ type: 'time', duration: 8 }, { usage: 'touch' })
        .catch((): void => {});
    } catch (_err) {}
  }

  private stopRepeatDelete(): void {
    if (this.repeatTimer >= 0) {
      clearInterval(this.repeatTimer);
      this.repeatTimer = -1;
    }
  }

  private startRepeatDelete(): void {
    this.stopRepeatDelete();
    WindCoreBridge.getInstance().press(2, 0, 0, 0);
    this.repeatTimer = setInterval((): void => {
      WindCoreBridge.getInstance().press(2, 0, 0, 0);
    }, 90);
  }

  private onChar(ch: string): void {
    const bridge = WindCoreBridge.getInstance();
    // 中文态 shift 锁定大写：直接上屏大写字母，不送编码
    if (this.chineseMode && this.shiftLocked && /^[a-z]$/.test(ch)) {
      const upper = ch.toUpperCase();
      console.warn(`[FlyPY] raw upper ${upper}`);
      bridge.insertTextRaw(upper);
      return;
    }
    // 中文编码一律送小写；英文态由 shifted 标志让 core 直通大写
    const shifted = !this.chineseMode && (this.shiftLocked || this.shiftOnce) ? 1 : 0;
    let text = ch;
    if (shifted !== 0 && /^[a-z]$/.test(ch)) {
      text = ch.toUpperCase();
    }
    const cp = text.codePointAt(0);
    if (cp === undefined) {
      return;
    }
    console.warn(`[FlyPY] key ${text} cp=${cp} shifted=${shifted}`);
    bridge.press(0, cp, shifted, 0);
    this.shiftOnce = false;
  }

  /** 标点顶屏：送 ASCII 标点给 core，首选文字 + 标点一起上屏 */
  private onSymbol(text: string): void {
    const cp = text.codePointAt(0);
    if (cp !== undefined) {
      WindCoreBridge.getInstance().press(0, cp, 0, 0);
    }
  }

  /** 固定字符直通：有编码时先上屏首选，再插符号 */
  private onRawChar(text: string): void {
    const bridge = WindCoreBridge.getInstance();
    if (this.candidates.length > 0) {
      bridge.selectCandidate(0);
    }
    bridge.insertTextRaw(text);
  }

  /** 字母上档智能标点：同一键窗口内连续上滑，中文标点替换为对应英文标点 */
  private onUpperChar(text: string, keyId: string): void {
    const bridge = WindCoreBridge.getInstance();
    const arm = this.smartArm;
    const now = Date.now();
    if (arm !== undefined && arm.keyId === keyId &&
      now - arm.at <= SMART_PUNCT_WINDOW_MS &&
      this.candidates.length === 0 && this.frame.preedit.length === 0) {
      this.smartArm = undefined;
      bridge.replaceText(arm.from.length, arm.to);
      return;
    }
    this.smartArm = undefined;
    if (this.candidates.length > 0) {
      bridge.selectCandidate(0);
    }
    bridge.insertTextRaw(text);
    const to: string | undefined = SMART_PUNCT_MAP[text];
    if (to !== undefined && this.chineseMode && this.activeLayer === 'letter') {
      this.smartArm = { keyId: keyId, from: text, to: to, at: now };
    }
  }

  /** 辅键盘/符号页上屏：点击回主键盘，长按或上滑锁定当前页 */
  private onLayerSymbol(text: string, isPair: boolean): void {
    const bridge = WindCoreBridge.getInstance();
    if (this.candidates.length > 0) {
      bridge.selectCandidate(0);
    }
    bridge.insertTextRaw(text);
    if (isPair) {
      const half = Math.floor(text.length / 2);
      if (half > 0) {
        bridge.moveCursorBy(-half);
      }
    }
    if (this.lastGesture === 'tap') {
      this.activeLayer = 'letter';
    }
  }

  /** 手动切日夜并锁定；长按回自动跟随 */
  private toggleTheme(): void {
    const curDark = AppStorage.get<boolean>('flypy_dark') === true;
    const nextDark = !curDark;
    AppStorage.setOrCreate<string>('flypy_theme_mode', nextDark ? 'night' : 'day');
    AppStorage.setOrCreate<boolean>('flypy_dark', nextDark);
  }

  private resetThemeAuto(): void {
    AppStorage.setOrCreate<string>('flypy_theme_mode', 'auto');
    try {
      const ctx = getContext(this) as common.ExtensionContext;
      AppStorage.setOrCreate<boolean>('flypy_dark',
        ctx.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
    } catch (_err) {
      AppStorage.setOrCreate<boolean>('flypy_dark', false);
    }
  }

  /** shift 中文态：有候选只清码；否则切「锁定大写」/回中文 */
  private onShiftChineseTap(): void {
    if (this.candidates.length > 0 || this.frame.preedit.length > 0) {
      WindCoreBridge.getInstance().clearCode(this.frame.preedit.length);
      return;
    }
    this.shiftLocked = !this.shiftLocked;
    this.feedback(this.shiftLocked ? 'ABC' : '中文');
  }

  /** shift 英文态单击：进首字母大写；未输入超时后再点回英文日常 */
  private onShiftEnglishTap(): void {
    const now = Date.now();
    if (this.shiftOnce && now - this.shiftOnceAt > 1500) {
      this.shiftOnce = false;
      this.shiftLocked = false;
      this.feedback('abc');
      return;
    }
    if (this.shiftLocked) {
      this.shiftLocked = false;
      this.shiftOnce = false;
      this.lastTapTime = 0;
      this.lastTapId = '';
      this.feedback('abc');
      return;
    }
    this.shiftOnce = true;
    this.shiftOnceAt = now;
    this.feedback('Abc');
  }

  /** shift 英文态双击（SHIFT_DOUBLE_TAP_MS 内）：进入大写锁定，再点回日常 */
  private onShiftEnglishDoubleTap(): void {
    this.lastTapTime = 0;
    this.lastTapId = '';
    this.shiftOnce = false;
    this.shiftLocked = !this.shiftLocked;
    this.feedback(this.shiftLocked ? 'ABC' : 'abc');
  }

  private runAction(action: GestureAction | undefined, key: KeyDef): void {
    if (action === undefined || action.kind === 'none') {
      return;
    }
    const isUpperSmart: boolean = action.kind === 'rawChar' && key.slot === 'letter' &&
      this.chineseMode && this.activeLayer === 'letter';
    const changesLayout: boolean = action.kind === 'toggleChinese' || action.kind === 'layer' ||
      action.kind === 'symbolLayer' || action.kind === 'theme' ||
      action.kind === 'candidateMode' || action.kind === 'expand' ||
      action.kind === 'clipboard' || action.kind === 'func';
    if (!isUpperSmart) {
      // press1 之后又有任何其它输入/动作，解除智能标点武装
      this.smartArm = undefined;
    }
    const bridge = WindCoreBridge.getInstance();
    switch (action.kind) {
      case 'char':
        if (action.value === '\n') {
          bridge.press(3, 0, 0, 0);
        } else {
          this.onChar(action.value);
        }
        break;
      case 'rawChar':
        if (isUpperSmart) {
          this.onUpperChar(action.value, key.id);
        } else {
          this.onRawChar(action.value);
        }
        break;
      case 'symbolChar':
        this.onLayerSymbol(action.value, false);
        break;
      case 'pair':
        this.onLayerSymbol(action.value, true);
        break;
      case 'punct':
        // 句号≥2候选选次选(index1)、逗号≥3候选选三选(index2)；不足走 core 标点顶屏
        if (this.candidates.length > action.alt) {
          bridge.selectCandidate(action.alt);
        } else {
          this.onSymbol(action.value);
        }
        break;
      case 'candidate':
        bridge.selectCandidateAt(action.alt);
        break;
      case 'candidatePick':
        bridge.selectCandidate(Number(action.value));
        break;
      case 'code':
        if (action.value === 'space') {
          // 鸿蒙打包副本 [mobile.association] space_commits=false，核心在联想态不消费空格；
          // 宿主在「联想输入」态直接选联想首选，避免空格只上屏空白。
          if (this.frame.preedit === '联想输入' && this.candidates.length > 0) {
            bridge.selectCandidate(0);
          } else {
            bridge.press(1, 0, 0, 0);
          }
          this.shiftOnce = false;
        } else if (action.value === 'backspace') {
          bridge.press(2, 0, 0, 0);
        } else if (action.value === 'enter') {
          bridge.press(3, 0, 0, 0);
        } else if (action.value === 'repeatBackspace') {
          this.startRepeatDelete();
        }
        break;
      case 'layer':
        this.switchLayer(action.value);
        break;
      case 'symbolLayer':
        this.switchLayer(action.value);
        break;
      case 'clipboard':
        this.switchLayer('clip');
        break;
      case 'shift':
        if (this.chineseMode) {
          this.onShiftChineseTap();
        } else {
          this.onShiftEnglishTap();
        }
        break;
      case 'theme':
        this.toggleTheme();
        break;
      case 'candidateMode':
        AppStorage.setOrCreate<boolean>('flypy_floating', !this.floating);
        if (!this.floating) {
          AppStorage.setOrCreate<boolean>('flypy_candidate_expanded', false);
        }
        break;
      case 'preeditMode':
        AppStorage.setOrCreate<boolean>('flypy_embed_preedit', !this.embed);
        break;
      case 'expand':
        if (this.candidates.length > 2) {
          AppStorage.setOrCreate<boolean>('flypy_candidate_expanded', true);
        } else {
          bridge.press(1, 0, 0, 0);
        }
        break;
      case 'convenience':
        // 便捷功能引导占位：金额计算/日期等后续单独一轮接入
        this.feedback('便捷功能');
        break;
      case 'func':
        this.runFunction(action.value);
        break;
      case 'editor':
        bridge.editorAction(action.value);
        break;
      case 'undoCommit':
        bridge.undoLastCommit();
        break;
      case 'repeatCommit':
        bridge.repeatLastCommit();
        break;
      case 'deleteLine':
        bridge.deleteCurrentLine();
        break;
      case 'restoreLine':
        bridge.restoreDeletedLine();
        break;
      case 'swipeDelete':
        bridge.swipeDeleteOne();
        break;
      case 'restoreDelete':
        bridge.restoreDeleted();
        break;
      case 'moveCursor':
        bridge.moveCursorBy(Number(action.value));
        break;
      case 'toggleChinese':
        bridge.toggleChinese();
        break;
      default:
        break;
    }
    if (changesLayout) {
      this.clearPressed();
    }
  }

  /** 功能页符号双态：青绿=启用、黑色=关闭（与清风功能页一致） */
  private functionState(name: string): FunctionState {
    const off = '❄';
    switch (name) {
      case 'sound':
        return { symbol: this.soundOn ? '♪' : off, on: this.soundOn };
      case 'vibrate':
        return { symbol: this.vibrateOn ? '#' : off, on: this.vibrateOn };
      case 'animation':
        return { symbol: this.popOn ? '●' : off, on: this.popOn };
      case 's2t':
        return { symbol: this.s2tOn ? '·漢·' : '·汉·', on: this.s2tOn };
      case 'width':
        return { symbol: this.fullWidth ? '●' : '◐', on: this.fullWidth };
      case 'chinese':
        return { symbol: this.chinesePunct ? '，。' : ',.', on: !this.chinesePunct };
      case 'split':
        return { symbol: this.splitOn ? '✂' : off, on: this.splitOn };
      case 'darkLib':
        return { symbol: this.dualLookupOn ? '◆' : '◇', on: this.dualLookupOn };
      case 'candidate':
        // 固定候选窗=□（黑），浮动候选窗=☁（青绿启用）
        return { symbol: this.floating ? '☁' : '□', on: this.floating };
      case 'beginner':
        return { symbol: this.funcLevel === 'beginner' ? '♬' : off, on: this.funcLevel === 'beginner' };
      case 'normal':
        return { symbol: this.funcLevel === 'normal' ? '♫' : off, on: this.funcLevel === 'normal' };
      case 'expert':
        return { symbol: this.funcLevel === 'expert' ? '♪' : off, on: this.funcLevel === 'expert' };
      case 'back':
        return { symbol: '↗', on: false };
      case 'keyboard':
        return { symbol: '日', on: false };
      case 'skin':
        return { symbol: '▣', on: false };
      case 'settings':
        return { symbol: '⚙', on: false };
      default:
        return { symbol: '', on: false };
    }
  }

  private applyDictPreset(bridge: WindCoreBridge, level: string, cmd: string): void {
    console.info(`[FlyPY] func ${level} -> ${bridge.runCommandResult(cmd)}`);
    bridge.runCommandResult('ConfigReloadAsync');
    AppStorage.setOrCreate<string>('flypy_func_level', level);
  }

  /** 功能键盘页 4×4 菜单功能对应；核心开关走已注册的 MobileCommand / SchemaDictSet */
  private runFunction(name: string): void {
    const bridge = WindCoreBridge.getInstance();
    switch (name) {
      case 'sound':
        AppStorage.setOrCreate<boolean>('flypy_sound_on', !this.soundOn);
        this.feedback(this.soundOn ? '音效开' : '音效关');
        break;
      case 'vibrate':
        AppStorage.setOrCreate<boolean>('flypy_vibrate_on', !this.vibrateOn);
        this.feedback(this.vibrateOn ? '震动开' : '震动关');
        break;
      case 'animation':
        AppStorage.setOrCreate<boolean>('flypy_pop_on', !this.popOn);
        this.feedback(this.popOn ? '动画开' : '动画关');
        break;
      case 's2t':
        console.info(`[FlyPY] func s2t -> ${bridge.runCommandResult('ToggleS2t')}`);
        break;
      case 'width':
        console.info(`[FlyPY] func width -> ${bridge.runCommandResult('ToggleWidth')}`);
        break;
      case 'chinese':
        // 功能页「中英」切中英标点，由核心 InputStatus.chinese_punct 回写展示
        console.info(`[FlyPY] func punct -> ${bridge.runCommandResult('TogglePunct')}`);
        break;
      case 'split': {
        const next = !this.splitOn;
        console.info(`[FlyPY] func split -> ${bridge.runCommandResult('SchemaSet:engine.codetable.split_input=' + next)}`);
        bridge.runCommandResult('ConfigReloadAsync');
        AppStorage.setOrCreate<boolean>('flypy_split_on', next);
        this.feedback(next ? '切分开' : '切分关');
        break;
      }
      case 'darkLib': {
        const next = !this.dualLookupOn;
        console.info(`[FlyPY] func darkLib -> ${bridge.runCommandResult('ConfigSet:input.dual_lookup.enable=' + next)}`);
        bridge.runCommandResult('ConfigReloadAsync');
        AppStorage.setOrCreate<boolean>('flypy_dual_lookup_on', next);
        this.feedback(next ? '暗库开' : '暗库关');
        break;
      }
      case 'beginner':
        this.applyDictPreset(bridge, 'beginner', 'SchemaDictSet:qmc=on,qmz=on,upz=on');
        break;
      case 'normal':
        this.applyDictPreset(bridge, 'normal', 'SchemaDictSet:qmc=on,qmz=off,upz=off');
        break;
      case 'expert':
        this.applyDictPreset(bridge, 'expert', 'SchemaDictSet:qmc=off,qmz=off,upz=off');
        break;
      case 'candidate': {
        const next = !this.floating;
        AppStorage.setOrCreate<boolean>('flypy_floating', next);
        if (next) {
          AppStorage.setOrCreate<boolean>('flypy_candidate_expanded', false);
        }
        this.feedback(next ? '浮动候选窗' : '固定候选窗');
        break;
      }
      case 'keyboard':
        this.funcMenu = 'keyboard';
        break;
      case 'skin':
        this.funcMenu = 'skin';
        break;
      case 'back':
        this.funcMenu = '';
        this.switchLayer('letter');
        break;
      case 'settings':
        this.feedback('设置未适配');
        break;
      default:
        break;
    }
  }

  private onMenuPick(label: string): void {
    if (this.funcMenu === 'skin') {
      if (label === '淡然 · 日') {
        AppStorage.setOrCreate<string>('flypy_theme_mode', 'day');
        AppStorage.setOrCreate<boolean>('flypy_dark', false);
      } else if (label === '淡然 · 夜') {
        AppStorage.setOrCreate<string>('flypy_theme_mode', 'night');
        AppStorage.setOrCreate<boolean>('flypy_dark', true);
      } else if (label === '跟随系统') {
        this.resetThemeAuto();
      }
      this.feedback(label);
    }
    this.funcMenu = '';
  }

  private switchLayer(name: string): void {
    this.activeLayer = name;
    if (name !== 'clip' && this.clipInput.length > 0) {
      this.clipInput = '';
    }
  }

  private onTap(key: KeyDef): void {
    this.stopRepeatDelete();
    const now = Date.now();
    if (this.suppressTap) {
      this.suppressTap = false;
      if (this.suppressTimer >= 0) {
        clearTimeout(this.suppressTimer);
        this.suppressTimer = -1;
      }
      if (now - this.lastNonTapAt < 240) {
        return;
      }
    }
    this.lastGesture = 'tap';
    this.playKeySound(key);
    // 数字键盘有候选时：行2末 = 首选上屏键，行1末 = 第二候选上屏键
    if (this.activeLayer === 'num' && this.candidates.length > 0) {
      if (key.id === 'num_dy') {
        WindCoreBridge.getInstance().selectCandidate(0);
        return;
      }
      if (key.id === 'num_close') {
        WindCoreBridge.getInstance().selectCandidate(1);
        return;
      }
    }
    if (key.actions.doubleTap !== undefined &&
      this.lastTapId === key.id && now - this.lastTapTime <= 300) {
      this.lastTapTime = 0;
      this.lastTapId = '';
      this.feedback(this.keyFaceLabel(key));
      this.runAction(key.actions.doubleTap, key);
      return;
    }
    if (key.id === 'shift' && !this.chineseMode && !this.shiftLocked &&
      this.lastTapId === 'shift' && now - this.lastTapTime <= SHIFT_DOUBLE_TAP_MS) {
      this.lastTapTime = 0;
      this.lastTapId = '';
      this.onShiftEnglishDoubleTap();
      return;
    }
    this.lastTapTime = now;
    this.lastTapId = key.id;
    this.feedback(this.keyFaceLabel(key));
    this.runAction(key.actions.tap, key);
  }

  private onLongPress(key: KeyDef): void {
    this.markNonTapGesture();
    this.stopRepeatDelete();
    this.lastGesture = 'longPress';
    this.playKeySound(key);
    this.feedback(this.keyFaceLabel(key));
    this.runAction(key.actions.longPress === undefined ? key.actions.tap : key.actions.longPress, key);
  }

  private onSwipe(key: KeyDef, dir: string): void {
    this.stopRepeatDelete();
    this.lastGesture = 'swipe';
    let action: GestureAction | undefined = undefined;
    if (dir === 'up') {
      action = key.actions.swipeUp;
    } else if (dir === 'down') {
      action = key.actions.swipeDown;
    } else if (dir === 'left') {
      action = key.actions.swipeLeft;
    } else if (dir === 'right') {
      action = key.actions.swipeRight;
    }
    if (action !== undefined) {
      this.markNonTapGesture();
      this.playKeySound(key);
      this.runAction(action, key);
    }
  }

  private keyFaceLabel(key: KeyDef): string {
    if (key.id === 'space') {
      return this.chineseMode ? '中文' : 'EN';
    }
    if (key.slot === 'letter') {
      if ((this.chineseMode || this.shiftLocked || this.shiftOnce) && /^[a-z]$/.test(key.label)) {
        return key.label.toUpperCase();
      }
      return key.label;
    }
    if (key.id === 'period' && this.punctSwap) {
      return this.chineseMode ? '，' : ',';
    }
    if (key.id === 'comma' && this.punctSwap) {
      return this.chineseMode ? '。' : '.';
    }
    return key.label;
  }

  /** 逗号句号互换：连带「有候选次选/三选」功能一起对调 */
  private effectiveKey(key: KeyDef): KeyDef {
    if (!this.punctSwap) {
      return key;
    }
    if (key.id === 'period' || key.id === 'comma') {
      const other = key.id === 'period'
        ? this.findKey('comma')
        : this.findKey('period');
      if (other !== undefined) {
        return other;
      }
    }
    return key;
  }

  /** ForEach 稳定 key 复用旧 KeyDef 时，事件处理始终取当前中英/标点态的最新定义 */
  private liveKey(key: KeyDef): KeyDef {
    const found: KeyDef | undefined = this.findKey(key.id);
    return found === undefined ? key : found;
  }

  private findKey(id: string): KeyDef | undefined {
    const rows = this.rowsOfLayer();
    for (let r = 0; r < rows.length; r++) {
      const keys = rows[r].keys;
      for (let c = 0; c < keys.length; c++) {
        if (keys[c].id === id) {
          return keys[c];
        }
      }
    }
    return undefined;
  }

  private rowsOfLayer(): RowDef[] {
    if (this.activeLayer === 'num') {
      return this.layout.numRows;
    }
    if (this.activeLayer === 'zhSymbol') {
      return this.layout.zhSymbolRows;
    }
    if (this.activeLayer === 'enSymbol') {
      return this.layout.enSymbolRows;
    }
    if (this.activeLayer === 'emoji') {
      return this.layout.emojiRows;
    }
    if (this.activeLayer === 'special') {
      return this.layout.specialRows;
    }
    if (this.activeLayer === 'function') {
      return this.layout.functionRows;
    }
    return this.chineseMode ? this.layout.letterRows : this.layout.letterRowsEn;
  }

  private faceFontSize(text: string, isHint: boolean): number {
    if (isHint) {
      return 10;
    }
    // 上档符号保持 10vp 不变；键盘区主字号 15vp（比原 17vp 再减一号）
    // 中文符号区两部分组成的成对符号（如【】、“”、……）比主字号再小两号
    if (this.activeLayer === 'zhSymbol' && text.length === 2) {
      return 11;
    }
    return text.length > 2 ? 11 : 15;
  }

  /** shift 前景按状态取：有候选清屏 > 大写锁定 > 英文首字母大写 > 常态 */
  private shiftIcon(): string {
    if (this.candidates.length > 0 || this.frame.preedit.length > 0) {
      return iconOf(this.icons, 'esc');
    }
    if (this.shiftLocked) {
      return iconOf(this.icons, 'caps');
    }
    if (!this.chineseMode && this.shiftOnce) {
      return iconOf(this.icons, 'shiftEn');
    }
    return iconOf(this.icons, 'dx');
  }

  private shiftLabel(): string {
    if (this.candidates.length > 0 || this.frame.preedit.length > 0) {
      return '清';
    }
    if (this.shiftLocked) {
      return 'ABC';
    }
    if (!this.chineseMode && this.shiftOnce) {
      return 'Aa';
    }
    return '⇧';
  }

  private slotOfKey(key: KeyDef): KeySlotPaint {
    const ek = this.effectiveKey(key);
    return resolveSlot(this.palette, ek.id, ek.slot);
  }

  private bgOfKey(key: KeyDef, pressedId: string): PaintSpec {
    const p = this.slotOfKey(key);
    return pressedId === this.effectiveKey(key).id ? p.pressedBg : p.bg;
  }

  private fgOfKey(key: KeyDef, pressedId: string): PaintSpec {
    const p = this.slotOfKey(key);
    return pressedId === this.effectiveKey(key).id ? p.pressedFg : p.fg;
  }

  private hideKeyboard(): void {
    try {
      inputMethod.getController().stopInputSession()
        .then((ok: boolean): void => { console.info(`[FlyPY] hideKeyboard ok=${ok}`); })
        .catch((err: Object): void => {
          console.error(`[FlyPY] hideKeyboard failed: ${JSON.stringify(err)}`);
        });
    } catch (err) {
      console.error(`[FlyPY] hideKeyboard threw: ${JSON.stringify(err)}`);
    }
  }

  @Builder
  private paintLayer(p: PaintSpec) {
    if (p.image !== null) {
      Image(this.resourceOf(p.image.name))
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Fill)
    } else {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.paintColor(p))
    }
  }

  /** 上标符号靠右上显示；上边距使符号中心落在「字母上边缘」与「键帽背景上边缘」的中间 */
  @Builder
  private hintRow(text: string, p: PaintSpec, rightPad: number) {
    Row() {
      this.foreground(text, p, true)
    }
    .width('100%')
    .justifyContent(FlexAlign.End)
    .padding({ top: 7.5, right: rightPad })
  }

  /** 上标独立叠在右上，主标签统一底部对齐，保证同排字符底边在一条水平线上 */
  @Builder
  private keyFace(key: KeyDef, state: PressedState) {
    Stack() {
      if (state.hint.length > 0) {
        Column() {
          this.hintRow(state.hint, this.slotOfKey(key).hintFg,
            this.activeLayer === 'num' ? 14 : 8)
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Start)
      }
      Column() {
        this.foreground(state.face, this.fgOfKey(key, state.pressedId), false)
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.End)
      .padding({ bottom: 12 })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private foreground(text: string, p: PaintSpec, isHint: boolean) {
    if (p.image !== null) {
      Image(this.resourceOf(p.image.name))
        .width(isHint ? 24 : 32)
        .height(isHint ? 24 : 32)
        .objectFit(ImageFit.Contain)
        .margin({
          top: p.image.offset.top,
          bottom: p.image.offset.bottom,
          left: p.image.offset.left,
          right: p.image.offset.right
        })
    } else {
      Text(text)
        .fontSize(this.faceFontSize(text, isHint))
        .fontColor(this.paintColor(p))
        .fontFamily('HarmonyOS Sans')
        .fontWeight(isHint ? FontWeight.Normal : FontWeight.Medium)
    }
  }

  /** 按键前景图标统一 32vp（顶栏图标仍 28vp），与按下高亮键帽尺寸比例一致 */
  @Builder
  private keyIcon(icon: string, label: string) {
    if (icon.length > 0) {
      Image(this.resourceOf(icon))
        .width(32)
        .height(32)
        .objectFit(ImageFit.Contain)
    } else {
      Text(label)
        .fontSize(15)
        .fontColor(this.paintColor(this.palette.slots.letter.fg))
        .fontFamily('HarmonyOS Sans')
        .fontWeight(FontWeight.Medium)
    }
  }

  /** 有前景图显示图片，无图显示语义文字；textOffsetY 仅作视觉居中微调，不影响布局占位 */
  @Builder
  private iconOrText(icon: string, label: string, size: number, textOffsetY: number) {
    if (icon.length > 0) {
      Image(this.resourceOf(icon))
        .width(size)
        .height(size)
        .objectFit(ImageFit.Contain)
    } else {
      Text(label)
        .fontSize(size > 30 ? 22 : (size > 28 ? 20 : 18))
        .fontColor(this.paintColor(this.palette.slots.letter.fg))
        .fontFamily('HarmonyOS Sans')
        .fontWeight(FontWeight.Medium)
        .translate({ y: textOffsetY })
    }
  }

  @Builder
  private candidateKeyLabel(text: string, p: PaintSpec) {
    Text(text)
      .fontSize(20)
      .fontColor(this.paintColor(p))
      .fontFamily('HarmonyOS Sans')
      .fontWeight(FontWeight.Medium)
  }

  /** @Builder 内不可声明局部变量，由辅助方法取功能键双态 */
  private functionStateOfKey(key: KeyDef): FunctionState {
    const tap = key.actions.tap;
    return this.functionState(tap === undefined ? '' : tap.value);
  }

  /** 功能键盘页单元格：透明底、符号在上文字在下；返回为红色带下划线文字 */
  @Builder
  private functionCell(key: KeyDef) {
    Column() {
      if (this.functionStateOfKey(key).symbol.length > 0) {
        Text(this.functionStateOfKey(key).symbol)
          .fontSize(this.functionStateOfKey(key).symbol.length > 1 ? 18 : 20)
          .fontColor(this.functionStateOfKey(key).on
            ? '#008080' : this.paintColor(this.slotOfKey(key).fg))
          .fontFamily('HarmonyOS Sans')
          .fontWeight(FontWeight.Medium)
          .margin({ bottom: key.label.length > 0 ? 6 : 0 })
      }
      if (key.label.length > 0) {
        Text(key.label)
          .fontSize(17)
          .fontColor(this.paintColor(this.slotOfKey(key).fg))
          .fontFamily('HarmonyOS Sans')
          .fontWeight(FontWeight.Medium)
      }
    }
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  private menuOption(label: string, selected: boolean) {
    Row() {
      Text(label)
        .fontSize(18)
        .fontColor(selected ? '#008080' : this.paintColor(this.palette.slots.letter.fg))
        .fontFamily('HarmonyOS Sans')
        .fontWeight(FontWeight.Medium)
      if (selected) {
        Text('✓')
          .fontSize(18)
          .fontColor('#008080')
      }
    }
    .width('76%')
    .height(52)
    .justifyContent(FlexAlign.SpaceBetween)
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.onMenuPick(label);
    })
  }

  /** 功能页「键盘结构 / 配色皮肤」选单：结构与配色两层独立，各自选择 */
  @Builder
  private functionMenuOverlay() {
    Column() {
      Text(this.funcMenu === 'keyboard' ? '键盘结构' : '配色皮肤')
        .fontSize(20)
        .fontColor(this.paintColor(this.palette.candidateFirstFg))
        .fontFamily('HarmonyOS Sans')
        .fontWeight(FontWeight.Medium)
        .margin({ bottom: 12 })
      if (this.funcMenu === 'keyboard') {
        this.menuOption('小鹤键盘', true)
        Text('当前仅内置 1 套键盘结构')
          .fontSize(12)
          .fontColor(this.paintColor(this.palette.candidateHintFg))
          .margin({ top: 4, bottom: 16 })
      } else {
        this.menuOption('淡然 · 日', this.themeMode === 'day')
        this.menuOption('淡然 · 夜', this.themeMode === 'night')
        this.menuOption('跟随系统', this.themeMode === 'auto')
      }
      this.menuOption('返回功能页', false)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .backgroundColor(this.paintColor(this.palette.layerTop))
  }

  @Builder
  private keyButton(key: KeyDef, pressedState: PressedState) {
    Button() {
      Stack({ alignContent: Alignment.Center }) {
        // 功能键盘页按钮背景透明，仅画符号+文字
        if (this.activeLayer !== 'function') {
          this.paintLayer(this.bgOfKey(key, pressedState.pressedId))
        }
        if (this.activeLayer === 'function') {
          this.functionCell(key)
        } else if (this.activeLayer === 'num' && this.candidates.length > 0 && key.id === 'num_close') {
          this.candidateKeyLabel('2', this.fgOfKey(key, pressedState.pressedId))
        } else if (this.activeLayer === 'num' && this.candidates.length > 0 && key.id === 'num_dy') {
          this.candidateKeyLabel('1', this.fgOfKey(key, pressedState.pressedId))
        } else if (this.activeLayer === 'num' && key.id === 'num_dy') {
          this.keyIcon(iconOf(this.icons, 'dy'), key.label)
        } else if (key.label === '返回' && key.slot === 'function') {
          this.keyIcon(iconOf(this.icons, 'back'), '返回')
        } else if (key.label === '回删' || key.slot === 'backspace') {
          this.keyIcon(iconOf(this.icons, 'hs'), '⌫')
        } else if (this.effectiveKey(key).slot === 'enter') {
          this.keyIcon(iconOf(this.icons, 'hc'), '↵')
        } else if (this.activeLayer === 'letter' && this.effectiveKey(key).id === 'shift') {
          this.keyIcon(this.shiftIcon(), this.shiftLabel())
        } else if (this.activeLayer === 'letter' && this.effectiveKey(key).id === 'num') {
          this.foreground('ϟ12', this.fgOfKey(key, pressedState.pressedId), false)
        } else if (this.activeLayer === 'letter' &&
          (this.effectiveKey(key).id === 'period' || this.effectiveKey(key).id === 'comma')) {
          this.keyFace(key, pressedState)
        } else if (this.activeLayer === 'letter' && this.effectiveKey(key).id === 'space') {
          Stack({ alignContent: Alignment.Center }) {
            // 前景图可选，与右上角「中文 / EN」状态独立显示，二者不是互换关系
            if (iconOf(this.icons, 'space').length > 0) {
              Image(this.resourceOf(iconOf(this.icons, 'space')))
                .width(140)
                .height(70)
                .objectFit(ImageFit.Contain)
            }
            Stack({ alignContent: Alignment.TopEnd }) {
              Text(pressedState.face)
                .fontSize(11)
                .fontColor(this.paintColor(this.slotOfKey(key).hintFg))
                .margin({ top: 6, right: 12 })
            }
            .width('100%')
            .height('100%')
          }
          .width('100%')
          .height('100%')
        } else {
          this.keyFace(key, pressedState)
        }
        if (this.popText.length > 0 && pressedState.pressedId === this.effectiveKey(key).id) {
          Text(this.popText)
            .fontSize(26)
            .fontColor('#FFFFFF')
            .backgroundColor('#CC000000')
            .borderRadius(8)
            .padding({ left: 10, right: 10, top: 2, bottom: 2 })
            .position({ x: '20%', y: -30 })
        }
      }
      .width('100%')
      .height('100%')
    }
    .padding(0)
    .backgroundColor(Color.Transparent)
    .stateEffect(false)
    .layoutWeight(this.effectiveKey(key).weight)
    .height(this.layout.rowHeight)
    .onTouch((event: TouchEvent): void => {
      const id = this.effectiveKey(this.liveKey(key)).id;
      if (event.type === TouchType.Down) {
        this.markPressed(id);
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.releasePressed(id);
      }
    })
    .gesture(
      GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ duration: 320, repeat: false })
          .onAction((): void => {
            this.onLongPress(this.effectiveKey(this.liveKey(key)));
          })
          .onActionEnd((): void => {
            this.releasePressed(this.effectiveKey(this.liveKey(key)).id);
            this.stopRepeatDelete();
          })
          .onActionCancel((): void => {
            this.releasePressed(this.effectiveKey(this.liveKey(key)).id);
            this.stopRepeatDelete();
          }),
        PanGesture({ distance: 20 }).onActionEnd((e: GestureEvent): void => {
          this.releasePressed(this.effectiveKey(this.liveKey(key)).id);
          const dx = e.offsetX;
          const dy = e.offsetY;
          if (Math.abs(dx) > Math.abs(dy)) {
            this.onSwipe(this.effectiveKey(this.liveKey(key)), dx < 0 ? 'left' : 'right');
          } else {
            this.onSwipe(this.effectiveKey(this.liveKey(key)), dy < 0 ? 'up' : 'down');
          }
        }).onActionCancel((): void => {
          this.releasePressed(this.effectiveKey(this.liveKey(key)).id);
          this.stopRepeatDelete();
        }),
        TapGesture({ count: 1 }).onAction((): void => {
          // 点击会消耗 shiftOnce 并重建字母键，必须在动作前同步清按下态，防止高亮残留
          this.clearPressed();
          this.onTap(this.effectiveKey(this.liveKey(key)));
        })
      )
    )
  }

  @Builder
  private topBar() {
    Row() {
      if (this.frame.preedit.length > 0 || this.candidates.length > 0) {
        if (!this.embed && this.frame.preedit.length > 0) {
          Text(this.frame.preedit)
            .fontSize(14)
            .fontColor(this.paintColor(this.palette.preeditFg))
            .margin({ left: 12, right: 6 })
        }
        // 多渲染若干候选由可用宽度自然裁切：能显示几个就显示几个，右侧展开/收起键始终露出
        Row() {
          ForEach(this.candidates.slice(0, 10), (item: FlypyCandidateItem, idx: number) => {
            Row() {
              Text((idx + 1).toString())
                .fontSize(14)
                .fontColor(this.paintColor(this.palette.candidateHintFg))
                .margin({ right: 4 })
              Text(item.text)
                .fontSize(18)
                .fontColor(this.paintColor(idx === 0 ? this.palette.candidateFirstFg : this.palette.candidateFg))
              if (item.comment.length > 0) {
                Text(item.comment)
                  .fontSize(13)
                  .fontColor(this.paintColor(this.palette.candidateHintFg))
                  .margin({ left: 4 })
              }
            }
            .alignItems(VerticalAlign.Center)
            .padding({ left: 6, right: 12 })
            .flexShrink(0)
            .onClick(() => {
              WindCoreBridge.getInstance().selectCandidate(item.index);
            })
          }, (item: FlypyCandidateItem) => this.palette.id + '_' +
            item.index.toString() + '_' + item.text + '_' + item.comment)
        }
        .justifyContent(FlexAlign.Start)
        .layoutWeight(1)
        .clip(true)
        .margin({ right: 12 })
        // 候选超过规定显示数 5：右侧 hide 位换 open 展开键
        if (this.candidates.length > 5) {
          this.topBarItem(TOP_EXPAND_ITEM)
        } else {
          this.topBarItem(HIDE_ITEM)
        }
      } else {
        // 仅中英图标项随 chineseMode 重建，避免整条顶栏在中英切换时全部销毁重建导致闪烁
        ForEach(TOP_BAR_ITEMS, (item: TopBarItem) => {
          this.topBarItem(item)
        }, (item: TopBarItem) => 'tb_' + this.palette.id + '_' + item.id + '_' + this.dark +
          (item.id === 'cn' ? '_' + this.chineseMode : ''))
        Blank()
        this.topBarItem(HIDE_ITEM)
      }
    }
    .width('100%')
    .height(this.layout.topHeight)
    .alignItems(VerticalAlign.Center)
    .backgroundColor(this.paintColor(this.frame.preedit.length > 0 ? this.palette.candidateBg : this.palette.statusBg))
  }

  private topBarMarginLeft(id: string): number {
    return id === 'menu' ? EDGE_ALIGN_MARGIN : 0;
  }

  private topBarMarginRight(id: string): number {
    return id === 'hide' || id === 'open' ? EDGE_ALIGN_MARGIN : 0;
  }

  private topBarIcon(id: string): string {
    if (id === 'cn') {
      return iconOf(this.icons, this.chineseMode ? 'cn' : 'en');
    }
    if (id === 'day') {
      return iconOf(this.icons, 'day');
    }
    return iconOf(this.icons, id);
  }

  private topBarLabel(id: string, label: string): string {
    if (id === 'cn') {
      return this.chineseMode ? '中' : '英';
    }
    if (id === 'day') {
      return this.dark ? '夜' : '日';
    }
    return label;
  }

  /** 顶栏功能位：图优先、无图显语义名；日夜长按回自动 */
  @Builder
  private topBarItem(item: TopBarItem) {
    Row() {
      // 顶栏图片图标 24vp；☰ 为纯文字图标，字形重心偏上，下移 3vp 与图片视觉居中对齐
      this.iconOrText(this.topBarIcon(item.id), this.topBarLabel(item.id, item.label), 24,
        item.id === 'menu' ? 3 : 0)
    }
    .width(item.id === 'cn' ? 52 : 44)
    .height(this.layout.topHeight)
    .margin({ left: this.topBarMarginLeft(item.id), right: this.topBarMarginRight(item.id) })
    .justifyContent(FlexAlign.Center)
    .flexShrink(0)
    .gesture(
      GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ duration: 500, repeat: false }).onAction((): void => {
          if (item.id === 'day') {
            this.resetThemeAuto();
          }
        }),
        TapGesture({ count: 1 }).onAction((): void => {
          if (item.id === 'menu') {
            this.switchLayer('function');
          } else if (item.id === 'cn') {
            WindCoreBridge.getInstance().toggleChinese();
          } else if (item.id === 'clip') {
            this.switchLayer('clip');
          } else if (item.id === 'day') {
            this.toggleTheme();
          } else if (item.id === 'hide') {
            this.hideKeyboard();
          } else if (item.id === 'open') {
            AppStorage.setOrCreate<boolean>('flypy_candidate_expanded', true);
          }
        })
      )
    )
  }

  @Builder
  private expandedView() {
    Column() {
      Row() {
        Text('候选展开 (' + this.candidates.length + ')')
          .fontSize(14)
          .fontColor(this.paintColor(this.palette.candidateHintFg))
          .margin({ left: 12, top: 8, bottom: 8 })
        Blank()
        Text('收起')
          .fontSize(14)
          .fontColor(this.paintColor(this.palette.candidateFirstFg))
          .margin({ right: 16 })
          .onClick(() => {
            AppStorage.setOrCreate<boolean>('flypy_candidate_expanded', false);
          })
      }
      .width('100%')
      .height(36)
      Flex({ wrap: FlexWrap.Wrap, direction: FlexDirection.Row }) {
        ForEach(this.candidates, (item: FlypyCandidateItem, idx: number) => {
          Row() {
            Text((idx + 1).toString())
              .fontSize(14)
              .fontColor(this.paintColor(this.palette.candidateHintFg))
              .margin({ right: 4 })
            Text(item.text)
              .fontSize(18)
              .fontColor(this.paintColor(idx === 0 ? this.palette.candidateFirstFg : this.palette.candidateFg))
            if (item.comment.length > 0) {
              Text(item.comment)
                .fontSize(13)
                .fontColor(this.paintColor(this.palette.candidateHintFg))
                .margin({ left: 4 })
            }
          }
          .alignItems(VerticalAlign.Center)
          .padding({ left: 10, right: 14, top: 8, bottom: 8 })
          .onClick(() => {
            WindCoreBridge.getInstance().selectCandidate(item.index);
            AppStorage.setOrCreate<boolean>('flypy_candidate_expanded', false);
          })
        }, (item: FlypyCandidateItem) => 'exp_' + this.palette.id + '_' +
          item.index.toString() + '_' + item.text)
      }
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.paintColor(this.palette.candidateBg))
  }

  /** 自有剪贴板历史面板：不读系统剪贴板，preferences 持久化 20 条 */
  @Builder
  private clipPanel() {
    Column() {
      Row() {
        TextInput({ placeholder: '输入要存入的文本', text: this.clipInput })
          .fontSize(14)
          .fontColor(this.paintColor(this.palette.slots.letter.fg))
          .layoutWeight(1)
          .height(34)
          .onChange((v: string): void => {
            this.clipInput = v;
          })
        Text('存入')
          .fontSize(14)
          .fontColor(this.paintColor(this.palette.candidateFirstFg))
          .padding({ left: 12, right: 12 })
          .onClick(() => {
            if (this.clipInput.trim().length > 0) {
              WindCoreBridge.getInstance().addClipboardItem(this.clipInput)
                .catch((err: Object): void => {
                  console.error(`[FlyPY] addClipboardItem failed: ${JSON.stringify(err)}`);
                });
              this.clipInput = '';
            }
          })
        Text('清空')
          .fontSize(14)
          .fontColor(this.paintColor(this.palette.candidateHintFg))
          .padding({ left: 8, right: 8 })
          .onClick(() => {
            WindCoreBridge.getInstance().clearClipboardItems()
              .catch((err: Object): void => {
                console.error(`[FlyPY] clearClipboardItems failed: ${JSON.stringify(err)}`);
              });
          })
        Row() {
          this.iconOrText(iconOf(this.icons, 'back'), '返回', 28, 0)
        }
        .onClick(() => {
          this.switchLayer('letter');
        })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 8, bottom: 6 })
      .alignItems(VerticalAlign.Center)
      if (this.clipItems.length === 0) {
        Text('暂无剪贴板条目')
          .fontSize(14)
          .fontColor(this.paintColor(this.palette.candidateHintFg))
          .margin({ top: 24 })
      } else {
        Column() {
          ForEach(this.clipItems, (item: string, idx: number) => {
            Row() {
              Text(item)
                .fontSize(16)
                .fontColor(this.paintColor(this.palette.slots.letter.fg))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 10, bottom: 10 })
            .gesture(
              GestureGroup(GestureMode.Exclusive,
                LongPressGesture({ duration: 500, repeat: false }).onAction((): void => {
                  WindCoreBridge.getInstance().deleteClipboardItem(idx)
                    .catch((err: Object): void => {
                      console.error(`[FlyPY] deleteClipboardItem failed: ${JSON.stringify(err)}`);
                    });
                }),
                TapGesture({ count: 1 }).onAction((): void => {
                  WindCoreBridge.getInstance().insertClipboardText(item);
                  this.switchLayer('letter');
                })
              )
            )
          }, (item: string, idx: number) => 'clip_' + this.palette.id + '_' +
            idx.toString() + '_' + item)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Start)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.paintColor(this.palette.candidateBg))
  }

  @Builder
  private keyArea() {
    Stack() {
      // 三层背景直接读 @State palette：@Builder 按值传参不会随 palette 切换刷新（夜间曾残留日间底色）
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.paintColor(this.palette.layerBase))
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.paintColor(this.palette.layerMiddle))
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.paintColor(this.palette.layerTop))
      if (this.expanded) {
        this.expandedView()
      } else if (this.activeLayer === 'clip') {
        this.clipPanel()
      } else {
        Column() {
          ForEach(this.rowsOfLayer(),
            (row: RowDef, rowIdx: number) => {
              Row() {
                if (row.leadWeight > 0) {
                  Row().layoutWeight(row.leadWeight)
                }
                ForEach(row.keys, (key: KeyDef) => {
                  // 按引用传按下态与中英展示值：@Builder 局部刷新背景/上档/大小写，中英切换不销毁重建键位
                  this.keyButton(key, {
                    pressedId: this.pressedId,
                    face: this.keyFaceLabel(key),
                    hint: this.effectiveKey(key).hint
                  })
                // shift 态随 shift 图标/字母大小写重建；pressedId/popText/chineseMode 不得进 key，否则中英切换整键区重建闪屏
                }, (key: KeyDef) => this.palette.id + '_' + this.activeLayer + '_' +
                  key.id + '_' + this.punctSwap.toString() +
                  (key.id === 'shift' ? '_' + this.shiftIcon() + '_' + this.shiftLabel() : '') +
                  (key.slot === 'letter' ? '_' + (this.shiftLocked || this.shiftOnce).toString() : ''))
                if (row.tailWeight > 0) {
                  Row().layoutWeight(row.tailWeight)
                }
              }
              .width('100%')
              .height(this.layout.rowHeight)
            }, (row: RowDef, rowIdx: number) => 'row_' + this.palette.id + '_' +
              this.activeLayer + '_' + rowIdx.toString())
        }
        .width('100%')
      }
      if (this.funcMenu.length > 0) {
        this.functionMenuOverlay()
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  private bottomMarginLeft(): number {
    return EDGE_ALIGN_MARGIN;
  }

  private bottomMarginRight(): number {
    return EDGE_ALIGN_MARGIN;
  }

  private bottomItemColor(active: boolean): string {
    return active
      ? this.paintColor(this.palette.candidateFirstFg)
      : this.paintColor(this.palette.candidateHintFg);
  }

  @Builder
  private bottomBar() {
    Column() {
      Row() {
        Row() {
          this.iconOrText(this.dark ? 'vt_back_ye' : 'vt_back', '返回', 28, 0)
        }
        .width(44)
        .justifyContent(FlexAlign.Center)
        .margin({ left: this.bottomMarginLeft() })
        .onClick(() => {
          this.switchLayer('letter');
        })
        Text('中文')
          .fontSize(14)
          .fontColor(this.bottomItemColor(this.activeLayer === 'letter' && this.chineseMode))
          .margin({ left: 14 })
          .onClick(() => {
            this.switchLayer('letter');
            if (!this.chineseMode) {
              WindCoreBridge.getInstance().toggleChinese();
            }
          })
        Text('英文')
          .fontSize(14)
          .fontColor(this.bottomItemColor(this.activeLayer === 'letter' && !this.chineseMode))
          .margin({ left: 14 })
          .onClick(() => {
            this.switchLayer('letter');
            if (this.chineseMode) {
              WindCoreBridge.getInstance().toggleChinese();
            }
          })
        Text('数字')
          .fontSize(14)
          .fontColor(this.bottomItemColor(this.activeLayer === 'num'))
          .margin({ left: 14 })
          .onClick(() => {
            this.switchLayer('num');
          })
        Text('😀')
          .fontSize(16)
          .fontColor(this.bottomItemColor(this.activeLayer === 'emoji'))
          .margin({ left: 14 })
          .onClick(() => {
            this.switchLayer('emoji');
          })
        Text('特殊')
          .fontSize(14)
          .fontColor(this.bottomItemColor(this.activeLayer === 'special'))
          .margin({ left: 14 })
          .onClick(() => {
            this.switchLayer('special');
          })
        Blank()
        Row() {
          this.iconOrText(iconOf(this.icons, 'hide'), '隐藏', 28, 0)
        }
        .width(44)
        .justifyContent(FlexAlign.Center)
        .margin({ right: this.bottomMarginRight() })
        .onClick(() => {
          this.hideKeyboard();
        })
      }
      .width('100%')
      .height(40)
      .alignItems(VerticalAlign.Center)
      Row() {
        Column() {
          Row()
            .width(110)
            .height(4)
            .borderRadius(2)
            .backgroundColor(this.palette.gestureBar)
        }
        .justifyContent(FlexAlign.Center)
      }
      .width('100%')
      .height(18)
      .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .backgroundColor(this.paintColor(this.palette.layerMiddle))
  }

  build() {
    Column() {
      // 浮动候选窗态隐藏顶栏；候选展开态也隐藏候选窗，整块面板交给展开候选/键盘区
      if (!this.floating && !this.expanded) {
        this.topBar()
      }
      this.keyArea()
      if (!this.isPhone) {
        this.bottomBar()
      }
    }
    .width('100%')
    .backgroundColor(this.paintColor(this.palette.layerBase))
  }
}

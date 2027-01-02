import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { vibrator } from '@kit.SensorServiceKit';
import { media } from '@kit.MediaKit';
import { audio } from '@kit.AudioKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { FlypyFrame, FlypyCandidateItem, WindCoreBridge } from '../inputmethod/WindCoreBridge';
import { DEFAULT_LAYOUT, GestureAction, KeyDef, LayoutDef, RowDef } from './KeyboardLayout';
import {
  DAY_ICONS, DAY_PALETTE, NIGHT_ICONS, NIGHT_PALETTE,
  XH_DAY_ICONS, XH_DAY_PALETTE, XH_NIGHT_ICONS, XH_NIGHT_PALETTE, TOP_BAR_ITEMS, TOP_EXPAND_ITEM,
  KeySlotPaint, Offset4, PaintSpec, PaletteDef, TopBarItem, TopIcons, iconOf, resolveSlot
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

/** 按需常驻键区：每个层首次进入时创建一套独立子树并永久保留，切层只切 visibility，不销毁重建也不跨层复用 */
interface LayerState {
  layer: string;
  active: string;
  pal: PaletteDef;
  pressedId: string;
  chinese: boolean;
  locked: boolean;
  once: boolean;
  punct: boolean;
}

/** @Builder 单参数 $$ 按引用传递：键位定义固定属于本层，中英/shift/按下/标点状态局部刷新 */
interface PressedState {
  key: KeyDef;
  layer: string;
  pal: PaletteDef;
  pressedId: string;
  chinese: boolean;
  locked: boolean;
  once: boolean;
  punct: boolean;
}
/** 顶栏单项按引用传参：中英图标/文字随 chineseMode 局部刷新而不重建 ForEach */
interface TopBarState {
  item: TopBarItem;
  cn: boolean;
  dark: boolean;
}
/** 功能页符号双态：on=true 显示青绿启用符号，on=false 显示黑色关闭符号 */
interface FunctionState {
  symbol: string;
  on: boolean;
}
/** npTc 九宫格四角固定像素 */
interface NinePatchSlice {
  left: string;
  right: string;
  top: string;
  bottom: string;
}
/** 与系统底栏切换输入法图标 / 小艺图标中心对齐（距边 128px ≈ 42.7vp，按钮宽 44vp → margin 21vp） */
const EDGE_ALIGN_MARGIN: number = 21;

/** 按键音资源名：普通键 / 空格 / 回删 / 回车；后三者缺文件时自动回退到 aj */
const SOUND_NAMES: string[] = ['aj', 'ajkg', 'ajhs', 'ajhc'];

/** 清风智能符号：中文标点在窗口内连续上滑同一键，替换为对应英文标点（smart_method=delete_replace） */
const SMART_PUNCT_WINDOW_MS: number = 1000;
/** 候选展开页每页拉取条数 */
const EXPANDED_PAGE_SIZE: number = 32;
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
  /** 便捷引导态：编码区前缀显示单引号，无核心候选时候选区显示 1.= */
  @StorageLink('flypy_convenience_guide') convenienceGuide: boolean = false;
  @StorageLink('flypy_chinese') @Watch('onChineseModeChange') chineseMode: boolean = true;
  @StorageLink('flypy_clipboard_items') clipItems: string[] = [];
  /** 用 @StorageLink 而非 @StorageProp：@StorageProp 本地副本易与 AppStorage 失同步，
   *  setOrCreate 值相同时不通知，导致 @Watch('onDarkChange') 失效、日夜切换不刷新屏幕 */
  @StorageLink('flypy_dark') @Watch('onDarkChange') dark: boolean = false;
  @StorageProp('flypy_is_phone') isPhone: boolean = false;
  @StorageProp('flypy_floating') floating: boolean = false;
  /** 功能态（含浮动态）恢复完成前不渲染顶栏，避免先按固定态露出图标栏再闪切浮动态 */
  @StorageProp('flypy_func_ready') funcReady: boolean = false;
  @StorageProp('flypy_auto_num') @Watch('onAutoNumChange') autoNum: boolean = false;
  @StorageProp('flypy_auto_num_seq') @Watch('onAutoNumSeq') autoNumSeq: number = 0;
  @StorageProp('flypy_reset_layer') @Watch('onResetLayer') resetLayerSeq: number = 0;
  @StorageProp('flypy_embed_preedit') embed: boolean = false;
  @StorageProp('flypy_punct_swap') @Watch('onPunctSwapChange') punctSwap: boolean = false;
  @StorageProp('flypy_candidate_expanded') expanded: boolean = false;
  @StorageLink('flypy_theme_mode') themeMode: string = 'auto';
  @StorageLink('flypy_skin_id') @Watch('onSkinIdChange') skinId: string = 'danran';
  /** 按键音、震动与按键提示浮标默认关闭，由功能页开关运行时打开 */
  @StorageProp('flypy_sound_on') soundOn: boolean = false;
  @StorageProp('flypy_vibrate_on') vibrateOn: boolean = false;
  @StorageProp('flypy_pop_on') popOn: boolean = false;
  /** 键盘布局与按键手势偏好（设置页 → preferences → IPC / 弹键盘同步 → AppStorage） */
  @StorageProp('flypy_row_height') rowHeightStr: string = '54';
  @StorageProp('flypy_side_gap') sideGapStr: string = '0';
  @StorageProp('flypy_swipe_hints') swipeHints: boolean = true;
  @StorageProp('flypy_long_press_delay') longPressStr: string = '320';
  @StorageProp('flypy_space_swipe_cursor') spaceSwipeCursor: boolean = true;
  /** 功能页状态：简繁/全半/中英标点由核心 status 事件同步，其余由功能页操作同步 */
  @StorageProp('flypy_s2t_on') s2tOn: boolean = false;
  @StorageProp('flypy_full_width') fullWidth: boolean = false;
  @StorageProp('flypy_chinese_punct') chinesePunct: boolean = true;
  @StorageProp('flypy_split_on') splitOn: boolean = false;
  @StorageProp('flypy_dual_lookup_on') dualLookupOn: boolean = false;
  @StorageProp('flypy_func_level') funcLevel: string = 'beginner';
  /** 功能页「键盘结构 / 配色皮肤」选单，'' 表示未展开 */
  @State private funcMenu: string = '';
  @State private expandedOffset: number = 0;
  @State private palette: PaletteDef = DAY_PALETTE;
  @State private icons: TopIcons = DAY_ICONS;
  @State @Watch('onActiveLayerChange') private activeLayer: string = 'letter';
  /** 按需常驻键区层：首次进入某层时追加，已创建的子树永不销毁；clip 为独立剪贴板面板不入此列 */
  @State private mountedLayers: string[] = ['letter'];
  /** 皮肤背景与图标预解码缓存：切层时 Image 直接吃 PixelMap，避免异步解码造成半绘制闪帧 */
  private pixelCache: Map<string, image.PixelMap> = new Map();
  @State private clipInput: string = '';
  @State private shiftLocked: boolean = false;
  @State private shiftOnce: boolean = false;
  @State private pressedId: string = '';
  @State private popText: string = '';

  private readonly layout: LayoutDef = DEFAULT_LAYOUT;
  private lastTapTime: number = 0;
  private lastTapId: string = '';
  private lastSwipeUpId: string = '';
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

  /** 按键行高（vp）：偏好表给 48 / 54 / 60 / 66，非法值退回 54 */
  private rowHeight(): number {
    const v = Number(this.rowHeightStr);
    return (v >= 40 && v <= 80 && !isNaN(v)) ? v : this.layout.rowHeight;
  }

  /** 键盘左右留边（vp）：0 / 6 / 12 */
  private sideGap(): number {
    const v = Number(this.sideGapStr);
    return (v >= 0 && v <= 24 && !isNaN(v)) ? v : 0;
  }

  /** 长按触发时长（ms）：320 / 500 */
  private longPressDuration(): number {
    const v = Number(this.longPressStr);
    return (v >= 200 && v <= 1000 && !isNaN(v)) ? v : 320;
  }

  /** 配色皮肤（danran / xh）与日夜模式独立组合，淡然为默认 */
  private applyPalette(): void {
    const xh: boolean = this.skinId === 'xh';
    this.palette = this.dark
      ? (xh ? XH_NIGHT_PALETTE : NIGHT_PALETTE)
      : (xh ? XH_DAY_PALETTE : DAY_PALETTE);
    this.icons = this.dark
      ? (xh ? XH_NIGHT_ICONS : NIGHT_ICONS)
      : (xh ? XH_DAY_ICONS : DAY_ICONS);
    console.warn(`[FlyPY] panel dark=${this.dark} skin=${this.skinId} palette=${this.palette.id}`);
  }

  private onDarkChange(): void {
    this.applyPalette();
  }

  private onSkinIdChange(): void {
    this.applyPalette();
    this.preloadSkinImages();
  }

  /** 换层时按需挂载目标层子树（已挂载层不重复创建、不销毁），清按下态防高亮残留 */
  private onActiveLayerChange(): void {
    this.clearPressed();
    this.mountLayer(this.activeLayer);
  }

  /** 首次进入某层才创建其独立键区子树，后续切回只改 visibility */
  private mountLayer(layer: string): void {
    if (layer === 'clip' || this.mountedLayers.indexOf(layer) >= 0) {
      return;
    }
    this.mountedLayers = [...this.mountedLayers, layer];
    console.info(`[FlyPY] layer subtree mounted=${layer} total=${this.mountedLayers.length}`);
  }

  private onPunctSwapChange(): void {
    // 标点互换由 $$ 按引用传 punct 状态驱动各层键面刷新，无需重建键区
  }

  /** 中英切换均解除大写锁定/临时大写，保证切到英文键盘自动回到小写字母 */
  private onChineseModeChange(): void {
    this.clearPressed();
    this.shiftLocked = false;
    this.shiftOnce = false;
    this.lastTapTime = 0;
    this.lastTapId = '';
    console.warn('[FlyPY] chinese mode reset shiftLocked/shiftOnce');
  }

  aboutToAppear(): void {
    this.preloadSkinImages();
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
    if (AppStorage.get<boolean>('flypy_clip_auto_on') === undefined) {
      AppStorage.setOrCreate<boolean>('flypy_clip_auto_on', true);
    }
    WindCoreBridge.getInstance().syncSettingsOnResume();
    this.onDarkChange();
    if (this.autoNum) {
      this.switchLayer('num');
    }
    this.mountLayer(this.activeLayer);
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

  /** 每次读取到编辑框属性都按最新值同步一次层，覆盖同值写入与复位先后顺序 */
  private onAutoNumSeq(): void {
    const needNum: boolean = AppStorage.get<boolean>('flypy_auto_num') ?? false;
    if (needNum && this.activeLayer !== 'num') {
      this.switchLayer('num');
    } else if (!needNum && this.activeLayer === 'num') {
      this.switchLayer('letter');
    }
  }

  /** 切应用/新输入框：关闭功能页选单与候选展开页，按当前编辑框属性复位到主键盘或数字层 */
  private onResetLayer(): void {
    this.funcMenu = '';
    if (this.expanded) {
      AppStorage.setOrCreate<boolean>('flypy_candidate_expanded', false);
    }
    const needNum: boolean = AppStorage.get<boolean>('flypy_auto_num') ?? false;
    const target: string = needNum ? 'num' : 'letter';
    if (this.activeLayer !== target) {
      this.switchLayer(target);
    }
    console.warn(`[FlyPY] panel reset to ${target} layer seq=${this.resetLayerSeq} autoNum=${needNum}`);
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

  /** 背景层图片名：非空时由调用方直接铺 Image，空串时回落纯色 */
  private layerImageName(p: PaintSpec): string {
    return p.image === null ? '' : p.image.name;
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
      case 'xh_bar': return $r('app.media.xh_bar');
      case 'xh_bar_ye': return $r('app.media.xh_bar_ye');
      case 'xh_bdb': return $r('app.media.xh_bdb');
      case 'xh_bdb_ax': return $r('app.media.xh_bdb_ax');
      case 'xh_bdb_ax_ye': return $r('app.media.xh_bdb_ax_ye');
      case 'xh_bdb_ye': return $r('app.media.xh_bdb_ye');
      case 'xh_bg': return $r('app.media.xh_bg');
      case 'xh_bg_ye': return $r('app.media.xh_bg_ye');
      case 'xh_bj': return $r('app.media.xh_bj');
      case 'xh_bj_ye': return $r('app.media.xh_bj_ye');
      case 'xh_dxb': return $r('app.media.xh_dxb');
      case 'xh_dxb_ax': return $r('app.media.xh_dxb_ax');
      case 'xh_dxb_ax_ye': return $r('app.media.xh_dxb_ax_ye');
      case 'xh_dxb_ye': return $r('app.media.xh_dxb_ye');
      case 'xh_gnb': return $r('app.media.xh_gnb');
      case 'xh_gnb_ax': return $r('app.media.xh_gnb_ax');
      case 'xh_gnb_ax_ye': return $r('app.media.xh_gnb_ax_ye');
      case 'xh_gnb_ye': return $r('app.media.xh_gnb_ye');
      case 'xh_hcb': return $r('app.media.xh_hcb');
      case 'xh_hcb_ax': return $r('app.media.xh_hcb_ax');
      case 'xh_hcb_ax_ye': return $r('app.media.xh_hcb_ax_ye');
      case 'xh_hcb_ye': return $r('app.media.xh_hcb_ye');
      case 'xh_hsb': return $r('app.media.xh_hsb');
      case 'xh_hsb_ax': return $r('app.media.xh_hsb_ax');
      case 'xh_hsb_ax_ye': return $r('app.media.xh_hsb_ax_ye');
      case 'xh_hsb_ye': return $r('app.media.xh_hsb_ye');
      case 'xh_key': return $r('app.media.xh_key');
      case 'xh_key_ax': return $r('app.media.xh_key_ax');
      case 'xh_key_ax_ye': return $r('app.media.xh_key_ax_ye');
      case 'xh_key_ye': return $r('app.media.xh_key_ye');
      case 'xh_kgb': return $r('app.media.xh_kgb');
      case 'xh_kgb_ax': return $r('app.media.xh_kgb_ax');
      case 'xh_kgb_ax_ye': return $r('app.media.xh_kgb_ax_ye');
      case 'xh_kgb_ye': return $r('app.media.xh_kgb_ye');
      case 'xh_szb': return $r('app.media.xh_szb');
      case 'xh_szb_ax': return $r('app.media.xh_szb_ax');
      case 'xh_szb_ax_ye': return $r('app.media.xh_szb_ax_ye');
      case 'xh_szb_ye': return $r('app.media.xh_szb_ye');
      case 'xh_tb_caps': return $r('app.media.xh_tb_caps');
      case 'xh_tb_caps_ye': return $r('app.media.xh_tb_caps_ye');
      case 'xh_tb_dx': return $r('app.media.xh_tb_dx');
      case 'xh_tb_dx_ye': return $r('app.media.xh_tb_dx_ye');
      case 'xh_tb_dy': return $r('app.media.xh_tb_dy');
      case 'xh_tb_dy_ye': return $r('app.media.xh_tb_dy_ye');
      case 'xh_tb_en': return $r('app.media.xh_tb_en');
      case 'xh_tb_en_ye': return $r('app.media.xh_tb_en_ye');
      case 'xh_tb_esc': return $r('app.media.xh_tb_esc');
      case 'xh_tb_esc_ye': return $r('app.media.xh_tb_esc_ye');
      case 'xh_tb_fh': return $r('app.media.xh_tb_fh');
      case 'xh_tb_fh_ye': return $r('app.media.xh_tb_fh_ye');
      case 'xh_tb_hc': return $r('app.media.xh_tb_hc');
      case 'xh_tb_hc_ye': return $r('app.media.xh_tb_hc_ye');
      case 'xh_tb_hs': return $r('app.media.xh_tb_hs');
      case 'xh_tb_hs_ye': return $r('app.media.xh_tb_hs_ye');
      case 'xh_tb_kg': return $r('app.media.xh_tb_kg');
      case 'xh_tb_kg_ye': return $r('app.media.xh_tb_kg_ye');
      case 'xh_tb_kgyz': return $r('app.media.xh_tb_kgyz');
      case 'xh_tb_kgyz_ye': return $r('app.media.xh_tb_kgyz_ye');
      case 'xh_vt_back': return $r('app.media.xh_vt_back');
      case 'xh_vt_back_ye': return $r('app.media.xh_vt_back_ye');
      case 'xh_vt_clip': return $r('app.media.xh_vt_clip');
      case 'xh_vt_clip_ye': return $r('app.media.xh_vt_clip_ye');
      case 'xh_vt_cn': return $r('app.media.xh_vt_cn');
      case 'xh_vt_cn_ye': return $r('app.media.xh_vt_cn_ye');
      case 'xh_vt_day': return $r('app.media.xh_vt_day');
      case 'xh_vt_day_ye': return $r('app.media.xh_vt_day_ye');
      case 'xh_vt_emoji': return $r('app.media.xh_vt_emoji');
      case 'xh_vt_emoji_ye': return $r('app.media.xh_vt_emoji_ye');
      case 'xh_vt_en': return $r('app.media.xh_vt_en');
      case 'xh_vt_en_ye': return $r('app.media.xh_vt_en_ye');
      case 'xh_vt_hide': return $r('app.media.xh_vt_hide');
      case 'xh_vt_hide_ye': return $r('app.media.xh_vt_hide_ye');
      case 'xh_vt_logo': return $r('app.media.xh_vt_logo');
      case 'xh_vt_logo_ye': return $r('app.media.xh_vt_logo_ye');
      case 'xh_vt_open': return $r('app.media.xh_vt_open');
      case 'xh_vt_open_ye': return $r('app.media.xh_vt_open_ye');
      case 'xh_vt_urf': return $r('app.media.xh_vt_urf');
      case 'xh_vt_urf_ye': return $r('app.media.xh_vt_urf_ye');
      default: return $r('app.media.bdb');
    }
  }

  /** 优先返回预解码的 PixelMap，未命中时退回 Resource */
  private imageSrcOf(name: string): image.PixelMap | Resource {
    const pm: image.PixelMap | undefined = this.pixelCache.get(name);
    return pm === undefined ? this.resourceOf(name) : pm;
  }

  /** 键盘创建时一次性把皮肤 .9 背景与前景图标解码进内存，消除切层/切主题时的 Image 异步解码闪帧 */
  private preloadSkinImages(): void {
      const xhNames: string[] = [
      'xh_bar', 'xh_bar_ye', 'xh_bdb', 'xh_bdb_ax', 'xh_bdb_ax_ye', 'xh_bdb_ye', 'xh_bg',
      'xh_bg_ye', 'xh_bj', 'xh_bj_ye', 'xh_dxb', 'xh_dxb_ax', 'xh_dxb_ax_ye', 'xh_dxb_ye',
      'xh_gnb', 'xh_gnb_ax', 'xh_gnb_ax_ye', 'xh_gnb_ye', 'xh_hcb', 'xh_hcb_ax', 'xh_hcb_ax_ye',
      'xh_hcb_ye', 'xh_hsb', 'xh_hsb_ax', 'xh_hsb_ax_ye', 'xh_hsb_ye', 'xh_key', 'xh_key_ax',
      'xh_key_ax_ye', 'xh_key_ye', 'xh_kgb', 'xh_kgb_ax', 'xh_kgb_ax_ye', 'xh_kgb_ye', 'xh_szb',
      'xh_szb_ax', 'xh_szb_ax_ye', 'xh_szb_ye', 'xh_tb_caps', 'xh_tb_caps_ye', 'xh_tb_dx', 'xh_tb_dx_ye',
      'xh_tb_dy', 'xh_tb_dy_ye', 'xh_tb_en', 'xh_tb_en_ye', 'xh_tb_esc', 'xh_tb_esc_ye', 'xh_tb_fh',
      'xh_tb_fh_ye', 'xh_tb_hc', 'xh_tb_hc_ye', 'xh_tb_hs', 'xh_tb_hs_ye', 'xh_tb_kg', 'xh_tb_kg_ye',
      'xh_tb_kgyz', 'xh_tb_kgyz_ye', 'xh_vt_back', 'xh_vt_back_ye', 'xh_vt_clip', 'xh_vt_clip_ye', 'xh_vt_cn',
      'xh_vt_cn_ye', 'xh_vt_day', 'xh_vt_day_ye', 'xh_vt_emoji', 'xh_vt_emoji_ye', 'xh_vt_en', 'xh_vt_en_ye',
      'xh_vt_hide', 'xh_vt_hide_ye', 'xh_vt_logo', 'xh_vt_logo_ye', 'xh_vt_open', 'xh_vt_open_ye', 'xh_vt_urf',
      'xh_vt_urf_ye'
      ];
      const names: string[] = this.skinId === 'xh' ? xhNames : [
      'bdb', 'bdb_ax', 'bdb_ax_ye', 'bdb_ye', 'gnb', 'gnb_ax', 'gnb_ax_ye', 'gnb_ye',
      'hcb', 'hcb_ax', 'hcb_ye', 'key', 'key_ax', 'kgb', 'kgb_ax', 'kgb_ax_ye', 'kgb_ye',
      'tb_caps', 'tb_caps_ye', 'tb_dx', 'tb_dx_ye', 'tb_dy', 'tb_dy_ye', 'tb_en', 'tb_en_ye',
      'tb_esc', 'tb_esc_ye', 'tb_fh', 'tb_fh_ye', 'tb_hc', 'tb_hc_ye', 'tb_hs', 'tb_hs_ye',
      'tb_kg', 'tb_kg_ye', 'tb_kgyz', 'tb_kgyz_ye', 'vt_back', 'vt_back_ye', 'vt_clip',
      'vt_clip_ye', 'vt_cn', 'vt_cn_ye', 'vt_day', 'vt_day_ye', 'vt_en', 'vt_en_ye',
      'vt_hide', 'vt_hide_ye', 'vt_open', 'vt_open_ye', 'vt_urf', 'vt_urf_ye'
      ];
    try {
      const ctx = getContext(this) as common.ExtensionContext;
      const rm = ctx.resourceManager;
      for (let i = 0; i < names.length; i++) {
        const name: string = names[i];
        if (this.pixelCache.has(name)) {
          continue;
        }
        try {
          const res: Resource = this.resourceOf(name);
          const buf: ArrayBuffer = rm.getMediaContentSync(Number(res.id)).buffer as ArrayBuffer;
          const src: image.ImageSource = image.createImageSource(buf);
          this.pixelCache.set(name, src.createPixelMapSync());
        } catch (err) {
          console.warn(`[FlyPY] preload skin image ${name} failed: ${JSON.stringify(err)}`);
        }
      }
      console.info(`[FlyPY] skin images preloaded=${this.pixelCache.size}/${names.length}`);
    } catch (err) {
      console.error(`[FlyPY] preloadSkinImages failed: ${JSON.stringify(err)}`);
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
    // 数字键盘半角句点键在中文态同样要按 smart_after_digit 出 '.' 而非 '。'
    if (ch === '.' && this.shouldDigitDot()) {
      bridge.commitDigitDot();
      return;
    }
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

  /**
   * 数字后中文句号直出英文句点：移动核心 dispatch_key 恒传 prev_char=0，
   * 桌面 input.punct.smart_after_digit 在鸿蒙侧拿不到上下文，故由宿主按光标前字符判定。
   */
  private shouldDigitDot(): boolean {
    if (!this.chineseMode || this.convenienceGuide ||
      this.frame.preedit.length > 0 || this.candidates.length > 0) {
      return false;
    }
    const prev = WindCoreBridge.getInstance().lastCharBeforeCursor();
    return prev >= 0x30 && prev <= 0x39;
  }

  /** 标点顶屏：送 ASCII 标点给 core，首选文字 + 标点一起上屏 */
  private onSymbol(text: string): void {
    if (text === '.' && this.shouldDigitDot()) {
      WindCoreBridge.getInstance().commitDigitDot();
      return;
    }
    const cp = text.codePointAt(0);
    if (cp !== undefined) {
      WindCoreBridge.getInstance().press(0, cp, 0, 0);
    }
  }

  /** 固定字符直通：有编码时先上屏首选，再插符号；首选命中鸿蒙直通命令则直接返回 */
  private onRawChar(text: string): void {
    const bridge = WindCoreBridge.getInstance();
    if (this.candidates.length > 0) {
      if (this.tryDirectCandidate()) {
        return;
      }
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
      if (this.tryDirectCandidate()) {
        return;
      }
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
      if (this.tryDirectCandidate()) {
        return;
      }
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
    const nextDark = !this.dark;
    // 直接写 @StorageLink：双向同步回 AppStorage 且可靠触发 @Watch('onDarkChange')
    this.themeMode = nextDark ? 'night' : 'day';
    this.dark = nextDark;
    WindCoreBridge.getInstance().saveFunctionState('flypy_theme_mode', this.themeMode);
    console.warn(`[FlyPY] theme toggle -> ${this.themeMode} dark=${this.dark}`);
  }

  private resetThemeAuto(): void {
    this.themeMode = 'auto';
    let dark: boolean = false;
    try {
      const ctx = getContext(this) as common.ExtensionContext;
      dark = ctx.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    } catch (_err) {
      dark = false;
    }
    this.dark = dark;
    WindCoreBridge.getInstance().saveFunctionState('flypy_theme_mode', 'auto');
    console.warn(`[FlyPY] theme reset -> auto dark=${dark}`);
    this.feedback('跟随系统');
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
    if (changesLayout) {
      this.lastTapId = '';
      this.lastSwipeUpId = '';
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
        // 便捷引导态（中文逗号上滑 / num_dy 单击）下，上档数字与 +-*/^.() 必须送核心
        // quick_mix 参与编码，不能被当成固定上档字符直接上屏：
        // 数字进日期/农历/金额大写/算式，+-*/^.() 进算式求值（与主键盘 q~p / s,d,h,k 上档一致）
        if (this.convenienceGuide && /^[0-9+\-*/^.()]$/.test(action.value)) {
          this.smartArm = undefined;
          this.onChar(action.value);
        } else if (isUpperSmart) {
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
        // 便捷引导态下句号是小数点/日期分隔符，必须送核心 quick_mix 缓冲，
        // 不能被「候选≥2选次选」截走；普通态仍按句号≥2选次选、逗号≥3选三选
        if (!(this.convenienceGuide && action.value === '.') &&
          this.candidates.length > action.alt) {
          this.pickCandidate(action.alt);
        } else {
          this.onSymbol(action.value);
        }
        break;
      case 'candidate':
        this.pickCandidate(action.alt + 1);
        break;
      case 'candidatePick':
        this.pickCandidate(Number(action.value));
        break;
      case 'code':
        if (action.value === 'space') {
          // 便捷引导态核心无候选时，UI 显示的唯一候选是占位的「1 =」；空格须与点击它一致，
          // 直接清引导并上屏 '='（核心没有这条真候选，press(Space) 只会清空组合）
          if (this.convenienceGuide && this.candidates.length === 0) {
            this.commitEqualsRaw();
          } else if (this.candidates.length > 0 && this.tryDirectCandidate()) {
            // 直通命令已消费编码并清码
          } else if (this.frame.preedit === '联想输入' && this.candidates.length > 0) {
            // 鸿蒙打包副本 [mobile.association] space_commits=false，核心在联想态不消费空格；
            // 宿主在「联想输入」态直接选联想首选，避免空格只上屏空白。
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
        // 便捷引导态下 shift 转为清屏键：清引导帧/候选/编码并退出引导，不切换大小写
        if (this.convenienceGuide) {
          WindCoreBridge.getInstance().clearCode(this.frame.preedit.length);
          console.warn('[FlyPY] shift clear on convenience guide');
          break;
        }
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
        WindCoreBridge.getInstance().setFloatingMode(!this.floating);
        break;
      case 'preeditMode':
        AppStorage.setOrCreate<boolean>('flypy_embed_preedit', !this.embed);
        WindCoreBridge.getInstance().saveFunctionState('flypy_embed_preedit', !this.embed);
        break;
      case 'expand':
        if (this.candidates.length > 2) {
          this.openExpanded();
        } else if (!(this.candidates.length > 0 && this.tryDirectCandidate())) {
          bridge.press(1, 0, 0, 0);
        }
        break;
      case 'convenience': {
        // 进入引导时先清掉上一次中文编码的 UI 残影：核心随单引号发来的 hide_candidates
        // 若看到残留 frame/candidates，会把刚置起的 flypy_convenience_guide 误清，
        // 使引导态连续字母与 shift 清屏图标失效。
        const guideFrame: FlypyFrame = {
          preedit: "'",
          modeLabel: '',
          composing: true,
          hasCandidates: false,
          page: 1,
          totalPages: 1
        };
        AppStorage.setOrCreate<FlypyFrame>('flypy_frame', guideFrame);
        // 不建独立引导页：送单引号进入核心 quick_mix 便捷模式，编码区固定显示单引号前缀，
        // 候选区无核心候选时显示 1.=，有核心候选则有什么出什么（日期/农历/金额大写/算式）
        bridge.press(0, 0x27, 0, 0);
        AppStorage.setOrCreate<FlypyCandidateItem[]>('flypy_candidates', []);
        AppStorage.setOrCreate<boolean>('flypy_convenience_guide', true);
        break;
      }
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
    const off = '❅';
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
    // SchemaDictSet 核心已热插拔，免重载；其余写盘类动作保留延迟异步重载
    if (!cmd.startsWith('SchemaDictSet:')) {
      bridge.scheduleReloadConfig();
    }
    AppStorage.setOrCreate<string>('flypy_func_level', level);
    bridge.saveFunctionState('flypy_func_level', level);
  }

  /** 功能键盘页 4×4 菜单功能对应；核心开关走已注册的 MobileCommand / SchemaDictSet */
  private runFunction(name: string): void {
    const bridge = WindCoreBridge.getInstance();
    switch (name) {
      case 'sound': {
        const next = !this.soundOn;
        AppStorage.setOrCreate<boolean>('flypy_sound_on', next);
        bridge.saveFunctionState('flypy_sound_on', next);
        this.feedback(next ? '音效开' : '音效关');
        break;
      }
      case 'vibrate': {
        const next = !this.vibrateOn;
        AppStorage.setOrCreate<boolean>('flypy_vibrate_on', next);
        bridge.saveFunctionState('flypy_vibrate_on', next);
        this.feedback(next ? '震动开' : '震动关');
        break;
      }
      case 'animation': {
        const next = !this.popOn;
        AppStorage.setOrCreate<boolean>('flypy_pop_on', next);
        bridge.saveFunctionState('flypy_pop_on', next);
        this.feedback(next ? '动画开' : '动画关');
        break;
      }
      case 's2t': {
        // 核心 status 事件在本分支不回调，图标状态由功能页与核心命令同步翻转
        const next = !this.s2tOn;
        console.info(`[FlyPY] func s2t -> ${bridge.runCommandResult('ToggleS2t')}`);
        AppStorage.setOrCreate<boolean>('flypy_s2t_on', next);
        bridge.saveFunctionState('flypy_s2t_on', next);
        this.feedback(next ? '简入繁出' : '简体输出');
        break;
      }
      case 'width': {
        const next = !this.fullWidth;
        console.info(`[FlyPY] func width -> ${bridge.runCommandResult('ToggleWidth')}`);
        AppStorage.setOrCreate<boolean>('flypy_full_width', next);
        bridge.saveFunctionState('flypy_full_width', next);
        this.feedback(next ? '全角' : '半角');
        break;
      }
      case 'chinese': {
        // 功能页「中英」切中英标点，核心 status 不回调时由本地翻转保持图标同步
        const next = !this.chinesePunct;
        console.info(`[FlyPY] func punct -> ${bridge.runCommandResult('TogglePunct')}`);
        AppStorage.setOrCreate<boolean>('flypy_chinese_punct', next);
        bridge.saveFunctionState('flypy_chinese_punct', next);
        break;
      }
      case 'split': {
        const next = !this.splitOn;
        console.info(`[FlyPY] func split -> ${bridge.runCommandResult('SchemaSet:engine.codetable.split_input=' + next)}`);
        AppStorage.setOrCreate<boolean>('flypy_split_on', next);
        bridge.saveFunctionState('flypy_split_on', next);
        bridge.scheduleReloadConfig();
        this.feedback(next ? '切分开' : '切分关');
        break;
      }
      case 'darkLib': {
        const next = !this.dualLookupOn;
        console.info(`[FlyPY] func darkLib -> ${bridge.runCommandResult('ConfigSet:input.dual_lookup.enable=' + next)}`);
        AppStorage.setOrCreate<boolean>('flypy_dual_lookup_on', next);
        bridge.saveFunctionState('flypy_dual_lookup_on', next);
        bridge.scheduleReloadConfig();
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
        bridge.setFloatingMode(next);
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
        bridge.openSettingsPage();
        break;
      default:
        break;
    }
  }

  private onMenuPick(label: string): void {
    if (label === '返回功能页') {
      this.funcMenu = '';
      return;
    }
    if (this.funcMenu === 'skin') {
      // 按皮肤组选择：每组自带日/夜两套配色，日夜由顶栏按钮或「跟随系统」在组内切换
      if (label === '淡然' || label === '小鹤') {
        this.skinId = label === '小鹤' ? 'xh' : 'danran';
        WindCoreBridge.getInstance().saveFunctionState('flypy_skin_id', this.skinId);
      } else if (label === '跟随系统') {
        this.resetThemeAuto();
      }
      this.feedback(label);
    }
    // 「键盘结构」「配色皮肤」选中后即回主键盘
    this.funcMenu = '';
    this.switchLayer('letter');
  }

  private switchLayer(name: string): void {
    this.activeLayer = name;
    if (name === 'clip') {
      WindCoreBridge.getInstance().captureSystemClipboard('open');
    }
    this.lastTapId = '';
    this.lastTapTime = 0;
    this.lastSwipeUpId = '';
    if (name !== 'clip' && this.clipInput.length > 0) {
      this.clipInput = '';
    }
  }

  /** 便捷引导/编码态下直接上屏 '='：清核心预编辑但不删编辑框已上屏文本 */
  private commitEqualsRaw(): void {
    const bridge = WindCoreBridge.getInstance();
    const frame: FlypyFrame | undefined = AppStorage.get<FlypyFrame>('flypy_frame');
    this.lastTapTime = 0;
    this.lastTapId = '';
    this.lastSwipeUpId = '';
    AppStorage.setOrCreate<boolean>('flypy_convenience_guide', false);
    this.feedback('=');
    bridge.clearCode(frame === undefined ? 1 : frame.preedit.length);
    bridge.insertTextRaw('=');
  }

  private onTap(key: KeyDef): void {
    this.stopRepeatDelete();
    this.lastSwipeUpId = '';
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
    // 数字键盘 =? 键：双击不限时间间隔，清掉便捷/编码态后直接上屏 '='
    if (key.id === 'num_dy' && this.lastTapId === 'num_dy') {
      this.commitEqualsRaw();
      return;
    }
    // 数字键盘有候选时：行2末 = 首选上屏键，行1末 = 第二候选上屏键
    if (this.activeLayer === 'num' && this.candidates.length > 0) {
      if (key.id === 'num_dy') {
        this.pickCandidate(0);
        return;
      }
      if (key.id === 'num_close') {
        this.pickCandidate(1);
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
    if (key.id === 'shift' && !this.chineseMode && !this.shiftLocked && !this.convenienceGuide &&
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
    this.lastSwipeUpId = '';
    this.lastGesture = 'longPress';
    this.playKeySound(key);
    this.feedback(this.keyFaceLabel(key));
    this.runAction(key.actions.longPress === undefined ? key.actions.tap : key.actions.longPress, key);
  }

  private onSwipe(key: KeyDef, dir: string): void {
    this.stopRepeatDelete();
    this.lastGesture = 'swipe';
    this.lastTapId = '';
    const cnCommaUp: boolean = dir === 'up' && key.id === 'comma' &&
      this.chineseMode && this.activeLayer === 'letter';
    // 中文主键盘连续上滑逗号：第二次（不限间隔）清便捷/编码态后直接出 '='
    if (cnCommaUp && this.lastSwipeUpId === 'comma') {
      this.commitEqualsRaw();
      return;
    }
    this.lastSwipeUpId = cnCommaUp ? 'comma' : '';
    let action: GestureAction | undefined = undefined;
    if (dir === 'up') {
      action = key.actions.swipeUp;
    } else if (dir === 'down') {
      action = key.actions.swipeDown;
    } else if (dir === 'left') {
      action = (key.id === 'space' && !this.spaceSwipeCursor) ? undefined : key.actions.swipeLeft;
    } else if (dir === 'right') {
      action = (key.id === 'space' && !this.spaceSwipeCursor) ? undefined : key.actions.swipeRight;
    }
    if (action !== undefined) {
      this.markNonTapGesture();
      this.playKeySound(key);
      this.runAction(action, key);
    }
  }

  private keyFaceLabel(key: KeyDef): string {
    return this.keyFaceLabelOf(key, this.chineseMode, this.shiftLocked || this.shiftOnce,
      this.punctSwap);
  }

  /** 显式传入中英/shift/标点态，供按引用 @Builder 在局部刷新时重算键面文字 */
  private keyFaceLabelOf(key: KeyDef, chinese: boolean, shifted: boolean, punct: boolean): string {
    if (key.id === 'space') {
      return chinese ? '中文' : 'EN';
    }
    if (key.slot === 'letter') {
      if ((chinese || shifted) && /^[a-z]$/.test(key.label)) {
        return key.label.toUpperCase();
      }
      return key.label;
    }
    if (key.id === 'period' && punct) {
      return chinese ? '，' : ',';
    }
    if (key.id === 'comma' && punct) {
      return chinese ? '。' : '.';
    }
    return key.label;
  }

  /** 逗号句号互换：连带「有候选次选/三选」功能一起对调；layer 缺省取当前层 */
  private effectiveKey(key: KeyDef, layer?: string, punct?: boolean): KeyDef {
    const swap = punct === undefined ? this.punctSwap : punct;
    if (!swap) {
      return key;
    }
    if (key.id === 'period' || key.id === 'comma') {
      const other = key.id === 'period'
        ? this.findKey('comma', layer)
        : this.findKey('period', layer);
      if (other !== undefined) {
        return other;
      }
    }
    return key;
  }

  /** 事件处理始终取所属层当前中英/标点态的最新定义 */
  private liveKey(key: KeyDef, layer?: string): KeyDef {
    const found: KeyDef | undefined = this.findKey(key.id, layer);
    return found === undefined ? key : found;
  }

  private findKey(id: string, layer?: string): KeyDef | undefined {
    const rows = this.rowsOfLayer(layer);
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

  /** 上档提示随中英态切换：中文/英文两套字母行提示表不同，显式按 chinese 取而不依赖全局状态追踪 */
  private hintOf(key: KeyDef, chinese: boolean, layer: string): string {
    if (layer !== 'letter') {
      return key.hint;
    }
    const rows: RowDef[] = chinese ? this.layout.letterRows : this.layout.letterRowsEn;
    for (let r = 0; r < rows.length; r++) {
      const keys: KeyDef[] = rows[r].keys;
      for (let c = 0; c < keys.length; c++) {
        if (keys[c].id === key.id) {
          return keys[c].hint;
        }
      }
    }
    return key.hint;
  }

  private rowsOfLayer(layer?: string, chinese?: boolean): RowDef[] {
    const name = layer === undefined ? this.activeLayer : layer;
    if (name === 'num') {
      return this.layout.numRows;
    }
    if (name === 'zhSymbol') {
      return this.layout.zhSymbolRows;
    }
    if (name === 'enSymbol') {
      return this.layout.enSymbolRows;
    }
    if (name === 'emoji') {
      return this.layout.emojiRows;
    }
    if (name === 'special') {
      return this.layout.specialRows;
    }
    if (name === 'function') {
      return this.layout.functionRows;
    }
    const zh = chinese === undefined ? this.chineseMode : chinese;
    return zh ? this.layout.letterRows : this.layout.letterRowsEn;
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

  /** 上标右内边距：逗号/句号键上标往键心收一点，避免贴边 */
  private hintRightPad($$: PressedState): number {
    if ($$.layer === 'num') {
      return 14;
    }
    return $$.key.id === 'period' || $$.key.id === 'comma' ? 18 : 8;
  }

  /** shift 前景按状态取：便捷引导/有候选清屏 > 大写锁定 > 英文首字母大写 > 常态 */
  private shiftIcon(): string {
    return this.shiftIconOf(this.chineseMode, this.shiftLocked, this.shiftOnce);
  }

  private shiftIconOf(chinese: boolean, locked: boolean, once: boolean): string {
    if (this.convenienceGuide || this.candidates.length > 0 || this.frame.preedit.length > 0) {
      return iconOf(this.icons, 'esc');
    }
    if (locked) {
      return iconOf(this.icons, 'caps');
    }
    if (!chinese && once) {
      return iconOf(this.icons, 'shiftEn');
    }
    return iconOf(this.icons, 'dx');
  }

  private shiftLabel(): string {
    return this.shiftLabelOf(this.chineseMode, this.shiftLocked, this.shiftOnce);
  }

  private shiftLabelOf(chinese: boolean, locked: boolean, once: boolean): string {
    if (this.convenienceGuide || this.candidates.length > 0 || this.frame.preedit.length > 0) {
      return '清';
    }
    if (locked) {
      return 'ABC';
    }
    if (!chinese && once) {
      return 'Aa';
    }
    return '⇧';
  }

  private slotOfKey(key: KeyDef, pal?: PaletteDef): KeySlotPaint {
    const ek = this.effectiveKey(key);
    return resolveSlot(pal === undefined ? this.palette : pal, ek.id, ek.slot);
  }

  private bgOfKey(key: KeyDef, pressedId: string, pal?: PaletteDef): PaintSpec {
    const p = this.slotOfKey(key, pal);
    return pressedId === this.effectiveKey(key).id ? p.pressedBg : p.bg;
  }

  private fgOfKey(key: KeyDef, pressedId: string, pal?: PaletteDef): PaintSpec {
    const p = this.slotOfKey(key, pal);
    return pressedId === this.effectiveKey(key).id ? p.pressedFg : p.fg;
  }

  private hideKeyboard(): void {
    try {
      WindCoreBridge.hideKeyboard()
        .then((): void => { console.info('[FlyPY] hideKeyboard ok'); })
        .catch((err: Object): void => {
          console.error(`[FlyPY] hideKeyboard failed: ${JSON.stringify(err)}`);
        });
    } catch (err) {
      console.error(`[FlyPY] hideKeyboard threw: ${JSON.stringify(err)}`);
    }
  }

  /** 从源图 npTc 九宫格块读出的四角固定像素；ArkUI 不自动读 npTc，需显式 resizable。
   *  小鹤皮肤按钮左右透明边由 7px 收至 4px（裁去左右各 3px 透明列），其固定切片同步各减 3px；
   *  淡然皮肤图未改动，切片保持原值。 */
  private ninePatchSliceOf(name: string): NinePatchSlice {
    const xh: boolean = name.startsWith('xh_');
    if (name.indexOf('kgb') >= 0) {
      const v: string = xh ? '175px' : '178px';
      return { left: v, right: v, top: '47px', bottom: '47px' };
    }
    if (name.indexOf('key') >= 0) {
      return xh
        ? { left: '46px', right: '42px', top: '47px', bottom: '47px' }
        : { left: '49px', right: '45px', top: '47px', bottom: '47px' };
    }
    const v: string = xh ? '52px' : '55px';
    return { left: v, right: v, top: '47px', bottom: '47px' };
  }

  /** 键帽背景绘制参数由普通方法提供：@Builder 内不可声明局部变量，且必须直读 @State
   *  （paintLayer 按值传参 @Builder 会缓存首次参数，导致 _ax 按下高亮与日夜键帽图不刷新） */
  private bgSpecOf($$: PressedState): PaintSpec {
    return this.bgOfKey($$.key, this.pressedId, this.palette);
  }

  private bgImageNameOf($$: PressedState): string {
    const p: PaintSpec = this.bgSpecOf($$);
    return p.image === null ? '' : p.image.name;
  }

  private bgColorOf($$: PressedState): string {
    return this.paintColor(this.bgSpecOf($$));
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

  /** @Builder 内不允许局部变量声明，键面绘制参数改由普通方法提供（返回值非 null，避免 null 收窄） */
  private facePaintOf($$: PressedState, isHint: boolean): PaintSpec {
    return isHint ? this.slotOfKey($$.key, this.palette).hintFg : this.fgOfKey($$.key, this.pressedId, this.palette);
  }

  private faceImageNameOf($$: PressedState, isHint: boolean): string {
    const p: PaintSpec = this.facePaintOf($$, isHint);
    return p.image === null ? '' : p.image.name;
  }

  private faceImageOffsetOf($$: PressedState, isHint: boolean): Offset4 {
    const p: PaintSpec = this.facePaintOf($$, isHint);
    return p.image === null ? { top: 0, bottom: 0, left: 0, right: 0 } : p.image.offset;
  }

  private faceTextOf($$: PressedState, isHint: boolean): string {
    if (isHint && !this.swipeHints) {
      return '';
    }
    return isHint
      ? this.hintOf(this.effectiveKey($$.key, $$.layer, this.punctSwap), this.chineseMode, $$.layer)
      : this.keyFaceLabelOf($$.key, this.chineseMode, this.shiftLocked || this.shiftOnce, this.punctSwap);
  }

  /** 上标独立叠在右上，主标签统一底部对齐，保证同排字符底边在一条水平线上 */
  @Builder
  private keyFace($$: PressedState) {
    Stack() {
      if (this.faceTextOf($$, true).length > 0) {
        Column() {
          Row() {
            // 内联绘制上标，绕开多参数按值 @Builder 缓存：切中英时上档符号随 chineseMode 局部刷新
            if (this.faceImageNameOf($$, true).length > 0) {
              Image(this.imageSrcOf(this.faceImageNameOf($$, true)))
                .width(24)
                .height(24)
                .objectFit(ImageFit.Contain)
                .margin({
                  top: this.faceImageOffsetOf($$, true).top,
                  bottom: this.faceImageOffsetOf($$, true).bottom,
                  left: this.faceImageOffsetOf($$, true).left,
                  right: this.faceImageOffsetOf($$, true).right
                })
            } else {
              Text(this.faceTextOf($$, true))
                .fontSize(this.faceFontSize(this.faceTextOf($$, true), true))
                .fontColor(this.paintColor(this.facePaintOf($$, true)))
                .fontFamily('HarmonyOS Sans')
                .fontWeight(FontWeight.Normal)
            }
          }
          .width('100%')
          .justifyContent(FlexAlign.End)
          .padding({ top: 7.5, right: this.hintRightPad($$) })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Start)
      }
      Column() {
        // 内联绘制主键面，绕开多参数按值 @Builder 缓存：切英文自动变小写、英文 shift 大小写随状态刷新
        if (this.faceImageNameOf($$, false).length > 0) {
          Image(this.imageSrcOf(this.faceImageNameOf($$, false)))
            .width(32)
            .height(32)
            .objectFit(ImageFit.Contain)
            .margin({
              top: this.faceImageOffsetOf($$, false).top,
              bottom: this.faceImageOffsetOf($$, false).bottom,
              left: this.faceImageOffsetOf($$, false).left,
              right: this.faceImageOffsetOf($$, false).right
            })
        } else {
          Text(this.faceTextOf($$, false))
            .fontSize(this.faceFontSize(this.faceTextOf($$, false), false))
            .fontColor(this.paintColor(this.facePaintOf($$, false)))
            .fontFamily('HarmonyOS Sans')
            .fontWeight(FontWeight.Medium)
        }
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.End)
      .padding({ bottom: 16 })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private foreground(text: string, p: PaintSpec, isHint: boolean) {
    if (p.image !== null) {
      Image(this.imageSrcOf(p.image.name))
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

  /** 前景图标名直读 @State icons：供 keyButton 内联绘制绕开多参数按值 @Builder 缓存 */
  private keyIconNameOf(kind: string): string {
    return iconOf(this.icons, kind);
  }

  /** 按键前景图标统一 32vp（顶栏图标仍 28vp），与按下高亮键帽尺寸比例一致 */
  @Builder
  private keyIcon(icon: string, label: string) {
    if (icon.length > 0) {
      Image(this.imageSrcOf(icon))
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
      Image(this.imageSrcOf(icon))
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

  /** 功能页返回键与数字键盘共用前景箭头图标（tb_fh / tb_fh_ye） */
  private isFunctionBackKey(key: KeyDef): boolean {
    const tap = key.actions.tap;
    return tap !== undefined && tap.value === 'back';
  }

  /** 功能键盘页单元格：透明底、符号在上文字在下。
   *  符号行与文字行各自固定高度（22 / 18vp），全部选项以文字行为底座落在同一水平线；
   *  开关态切换只改符号字形与颜色，不影响底座位置；返回键另走 keyIcon 与符号键盘同尺寸。 */
  @Builder
  private functionCell(key: KeyDef) {
    Column() {
      Row() {
        if (this.functionStateOfKey(key).symbol.length > 0) {
          Text(this.functionStateOfKey(key).symbol)
            .fontSize(this.functionStateOfKey(key).symbol.length > 1 ? 12 : 14)
            .fontColor(this.functionStateOfKey(key).on
              ? '#008080' : this.paintColor(this.slotOfKey(key).fg))
            .fontFamily('HarmonyOS Sans')
            .fontWeight(FontWeight.Medium)
        }
      }
      .width('100%')
      .height(22)
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
      Row() {
        if (key.label.length > 0) {
          Text(key.label)
            .fontSize(13)
            .fontColor(this.paintColor(this.slotOfKey(key).fg))
            .fontFamily('HarmonyOS Sans')
            .fontWeight(FontWeight.Medium)
        }
      }
      .width('100%')
      .height(18)
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    // 每项（符号+文字）作为整体向格内收，使相邻项之间保持行/列间距；点击热区仍是整格
    .padding({ top: 4, bottom: 4, left: 6, right: 6 })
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
    .height(40)
    .justifyContent(FlexAlign.SpaceBetween)
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.onMenuPick(label);
    })
  }

  /** 功能页「键盘结构 / 配色皮肤」选单：结构与配色两层独立，超出键盘区可手指上下滑动 */
  @Builder
  private functionMenuOverlay() {
    Stack() {
      // 铺当前皮肤键盘区背景：淡然为纯色，小鹤为 xh_bj 图片；
      // 图片型 layerBase 经 paintColor 会得到全透明，只设 backgroundColor 会让下层功能键盘透出重叠
      if (this.layerImageName(this.palette.layerTop).length > 0) {
        Image(this.imageSrcOf(this.layerImageName(this.palette.layerTop)))
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Fill)
      } else {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(this.paintColor(this.palette.layerTop))
      }
      Scroll() {
        Column() {
          Text(this.funcMenu === 'keyboard' ? '键盘结构' : '配色皮肤')
            .fontSize(20)
            .fontColor(this.paintColor(this.palette.candidateFirstFg))
            .fontFamily('HarmonyOS Sans')
            .fontWeight(FontWeight.Medium)
            .margin({ bottom: 8 })
          if (this.funcMenu === 'keyboard') {
            this.menuOption('小鹤键盘', true)
            Text('当前仅内置 1 套键盘结构')
              .fontSize(12)
              .fontColor(this.paintColor(this.palette.candidateHintFg))
              .margin({ top: 4, bottom: 10 })
          } else {
            this.menuOption('淡然', this.skinId === 'danran')
            this.menuOption('小鹤', this.skinId === 'xh')
            this.menuOption('跟随系统', this.themeMode === 'auto')
          }
          this.menuOption('返回功能页', false)
        }
        .width('100%')
        .padding({ top: 16, bottom: 24 })
        .alignItems(HorizontalAlign.Center)
      }
      .width('100%')
      .height('100%')
      .scrollable(ScrollDirection.Vertical)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private keyButton($$: PressedState) {
    Button() {
      Stack({ alignContent: Alignment.Center }) {
        Stack() {
          // 功能键盘页按钮背景透明，仅画符号+文字
          if ($$.layer !== 'function') {
            // 内联绘制键帽背景：绕开按值 @Builder 缓存，随 pressedId / palette 局部刷新
            if (this.bgImageNameOf($$).length > 0) {
              Image(this.imageSrcOf(this.bgImageNameOf($$)))
                .width('100%')
                .height('100%')
                .objectFit(ImageFit.Fill)
                .resizable({ slice: this.ninePatchSliceOf(this.bgImageNameOf($$)) })
            } else {
              Column()
                .width('100%')
                .height('100%')
                .backgroundColor(this.bgColorOf($$))
            }
          }
          // 功能页返回键与符号键盘共用 keyIcon 32vp 箭头，其余 15 项走「符号+文字」底座对齐
          if ($$.layer === 'function' &&
            !this.isFunctionBackKey($$.key)) {
            this.functionCell($$.key)
          } else if ($$.layer === 'num' && this.candidates.length > 0 &&
            $$.key.id === 'num_close') {
            Text('2')
              .fontSize(20)
              .fontColor(this.paintColor(this.fgOfKey($$.key, this.pressedId, this.palette)))
              .fontFamily('HarmonyOS Sans')
              .fontWeight(FontWeight.Medium)
          } else if ($$.layer === 'num' && this.candidates.length > 0 &&
            $$.key.id === 'num_dy') {
            Text('1')
              .fontSize(20)
              .fontColor(this.paintColor(this.fgOfKey($$.key, this.pressedId, this.palette)))
              .fontFamily('HarmonyOS Sans')
              .fontWeight(FontWeight.Medium)
          } else if ($$.layer === 'num' && $$.key.id === 'num_dy') {
            // 内联绘制，绕开 keyIcon(icon,label) 多参数按值 Builder 缓存：日夜图标随 @State icons 局部刷新
            if (this.keyIconNameOf('dy').length > 0) {
              Image(this.imageSrcOf(this.keyIconNameOf('dy')))
                .width(32)
                .height(32)
                .objectFit(ImageFit.Contain)
            } else {
              Text($$.key.label)
                .fontSize(15)
                .fontColor(this.paintColor(this.palette.slots.letter.fg))
                .fontFamily('HarmonyOS Sans')
                .fontWeight(FontWeight.Medium)
            }
          } else if (this.isFunctionBackKey($$.key) ||
            ($$.key.label === '返回' && $$.key.slot === 'function')) {
            // 功能页返回键 label 为空、返回图标存于 hint('↗')，必须按 tap.value==='back'
            // 识别后内联绘制 32vp 居中箭头，否则会落到 keyFace 把 hint 当成右上角 8vp 上标
            if (this.keyIconNameOf('back').length > 0) {
              Image(this.imageSrcOf(this.keyIconNameOf('back')))
                .width(32)
                .height(32)
                .objectFit(ImageFit.Contain)
            } else {
              Text('返回')
                .fontSize(15)
                .fontColor(this.paintColor(this.palette.slots.letter.fg))
                .fontFamily('HarmonyOS Sans')
                .fontWeight(FontWeight.Medium)
            }
          } else if ($$.key.label === '回删' ||
            $$.key.slot === 'backspace') {
            // 内联绘制：回删图标 tb_hs / tb_hs_ye 随日夜切换刷新
            if (this.keyIconNameOf('hs').length > 0) {
              Image(this.imageSrcOf(this.keyIconNameOf('hs')))
                .width(32)
                .height(32)
                .objectFit(ImageFit.Contain)
            } else {
              Text('⌫')
                .fontSize(15)
                .fontColor(this.paintColor(this.palette.slots.letter.fg))
                .fontFamily('HarmonyOS Sans')
                .fontWeight(FontWeight.Medium)
            }
          } else if (this.effectiveKey($$.key, $$.layer, this.punctSwap).slot === 'enter') {
            // 内联绘制：回车图标 tb_hc / tb_hc_ye 随日夜切换刷新
            if (this.keyIconNameOf('hc').length > 0) {
              Image(this.imageSrcOf(this.keyIconNameOf('hc')))
                .width(32)
                .height(32)
                .objectFit(ImageFit.Contain)
            } else {
              Text('↵')
                .fontSize(15)
                .fontColor(this.paintColor(this.palette.slots.letter.fg))
                .fontFamily('HarmonyOS Sans')
                .fontWeight(FontWeight.Medium)
            }
          } else if ($$.layer === 'letter' &&
            this.effectiveKey($$.key, $$.layer, this.punctSwap).id === 'shift') {
            // 内联绘制，绕开 keyIcon(icon,label) 多参数按值 Builder 的基本类型参数缓存：
            // 直接依赖 chineseMode/shiftLocked/shiftOnce/candidates/frame 局部刷新四态图标
            if (this.shiftIconOf(this.chineseMode, this.shiftLocked, this.shiftOnce).length > 0) {
              Image(this.imageSrcOf(
                this.shiftIconOf(this.chineseMode, this.shiftLocked, this.shiftOnce)))
                .width(32)
                .height(32)
                .objectFit(ImageFit.Contain)
            } else {
              Text(this.shiftLabelOf(this.chineseMode, this.shiftLocked, this.shiftOnce))
                .fontSize(15)
                .fontColor(this.paintColor(this.palette.slots.letter.fg))
                .fontFamily('HarmonyOS Sans')
                .fontWeight(FontWeight.Medium)
            }
          } else if ($$.layer === 'letter' &&
            this.effectiveKey($$.key, $$.layer, this.punctSwap).id === 'num') {
            // 内联绘制，绕开 foreground(text,p,isHint) 多参数按值 Builder 缓存：ϟ12 前景随 palette/pressedId 刷新
            if (this.faceImageNameOf($$, false).length > 0) {
              Image(this.imageSrcOf(this.faceImageNameOf($$, false)))
                .width(32)
                .height(32)
                .objectFit(ImageFit.Contain)
                .margin({
                  top: this.faceImageOffsetOf($$, false).top,
                  bottom: this.faceImageOffsetOf($$, false).bottom,
                  left: this.faceImageOffsetOf($$, false).left,
                  right: this.faceImageOffsetOf($$, false).right
                })
            } else {
              Text('ϟ12')
                .fontSize(this.faceFontSize('ϟ12', false))
                .fontColor(this.paintColor(this.facePaintOf($$, false)))
                .fontFamily('HarmonyOS Sans')
                .fontWeight(FontWeight.Medium)
            }
          } else if ($$.layer === 'letter' &&
            (this.effectiveKey($$.key, $$.layer, this.punctSwap).id === 'period' ||
              this.effectiveKey($$.key, $$.layer, this.punctSwap).id === 'comma')) {
            this.keyFace({
              key: $$.key, layer: $$.layer, pal: this.palette, pressedId: this.pressedId,
              chinese: this.chineseMode, locked: this.shiftLocked, once: this.shiftOnce, punct: this.punctSwap
            })
          } else if ($$.layer === 'letter' &&
            this.effectiveKey($$.key, $$.layer, this.punctSwap).id === 'space') {
            Stack({ alignContent: Alignment.Center }) {
              // 前景图可选，与右上角「中文 / EN」状态独立显示，二者不是互换关系
              if (iconOf(this.icons, 'space').length > 0) {
                Image(this.imageSrcOf(iconOf(this.icons, 'space')))
                  .width(140)
                  .height(70)
                  .objectFit(ImageFit.Contain)
              }
              Stack({ alignContent: Alignment.TopEnd }) {
                Text(this.keyFaceLabelOf($$.key, this.chineseMode, this.shiftLocked || this.shiftOnce, this.punctSwap))
                  .fontSize(11)
                  .fontColor(this.paintColor(
                    this.slotOfKey($$.key, this.palette).hintFg))
                  .margin({ top: 6, right: 12 })
              }
              .width('100%')
              .height('100%')
            }
            .width('100%')
            .height('100%')
          } else {
            this.keyFace({
              key: $$.key, layer: $$.layer, pal: this.palette, pressedId: this.pressedId,
              chinese: this.chineseMode, locked: this.shiftLocked, once: this.shiftOnce, punct: this.punctSwap
            })
          }
          if (this.popText.length > 0 &&
            this.pressedId === this.effectiveKey($$.key, $$.layer, this.punctSwap).id) {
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
      .width('100%')
      .height('100%')
    }
    .padding(0)
    .backgroundColor(Color.Transparent)
    .stateEffect(false)
    .layoutWeight($$.key.weight)
    .height(this.rowHeight())
    .onTouch((event: TouchEvent): void => {
      const id = this.effectiveKey(this.liveKey($$.key, $$.layer), $$.layer, this.punctSwap).id;
      if (event.type === TouchType.Down) {
        this.markPressed(id);
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.releasePressed(id);
      }
    })
    .gesture(
      GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ duration: this.longPressDuration(), repeat: false })
          .onAction((): void => {
            this.onLongPress(this.effectiveKey(this.liveKey($$.key, $$.layer), $$.layer, this.punctSwap));
          })
          .onActionEnd((): void => {
            this.releasePressed(this.effectiveKey(this.liveKey($$.key, $$.layer), $$.layer, this.punctSwap).id);
            this.stopRepeatDelete();
          })
          .onActionCancel((): void => {
            this.releasePressed(this.effectiveKey(this.liveKey($$.key, $$.layer), $$.layer, this.punctSwap).id);
            this.stopRepeatDelete();
          }),
        PanGesture({ distance: 20 }).onActionEnd((e: GestureEvent): void => {
          this.releasePressed(this.effectiveKey(this.liveKey($$.key, $$.layer), $$.layer, this.punctSwap).id);
          const dx = e.offsetX;
          const dy = e.offsetY;
          if (Math.abs(dx) > Math.abs(dy)) {
            this.onSwipe(this.effectiveKey(this.liveKey($$.key, $$.layer), $$.layer, this.punctSwap),
              dx < 0 ? 'left' : 'right');
          } else {
            this.onSwipe(this.effectiveKey(this.liveKey($$.key, $$.layer), $$.layer, this.punctSwap),
              dy < 0 ? 'up' : 'down');
          }
        }).onActionCancel((): void => {
          this.releasePressed(this.effectiveKey(this.liveKey($$.key, $$.layer), $$.layer, this.punctSwap).id);
          this.stopRepeatDelete();
        }),
        TapGesture({ count: 1 }).onAction((): void => {
          // 点击会消耗 shiftOnce，必须在动作前同步清按下态，防止高亮残留
          this.clearPressed();
          this.onTap(this.effectiveKey(this.liveKey($$.key, $$.layer), $$.layer, this.punctSwap));
        })
      )
    )
  }

  @Builder
  private topBar() {
    Row() {
      if (this.frame.preedit.length > 0 || this.candidates.length > 0 || this.convenienceGuide) {
        if (!this.embed && (this.frame.preedit.length > 0 || this.convenienceGuide)) {
          // 核心便捷引导态的 preedit 已自带单引号前缀，不再手工拼接（避免 ''a 双引号）；
          // 仅核心尚无编码时由 UI 补一个 ' 作引导提示
          Text(this.frame.preedit.length > 0 ? this.frame.preedit : (this.convenienceGuide ? "'" : ''))
            .fontSize(14)
            .fontColor(this.paintColor(this.palette.preeditFg))
            .margin({ left: 12, right: 6 })
        }
        // 多渲染若干候选由可用宽度自然裁切：能显示几个就显示几个，右侧展开/收起键始终露出
        Row() {
          if (this.convenienceGuide && this.candidates.length === 0) {
            // 刚进入便捷引导、核心尚未出候选时，候选区给出 1.=，点它直接上屏等号
            Row() {
              Text('1')
                .fontSize(14)
                .fontColor(this.paintColor(this.palette.candidateHintFg))
                .margin({ right: 4 })
              Text('=')
                .fontSize(18)
                .fontColor(this.paintColor(this.palette.candidateFirstFg))
            }
            .alignItems(VerticalAlign.Center)
            .padding({ left: 6, right: 12 })
            .flexShrink(0)
            .onClick(() => {
              this.commitEqualsRaw();
            })
          } else {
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
                this.pickCandidate(item.index);
              })
            }, (item: FlypyCandidateItem) => this.palette.id + '_' +
              item.index.toString() + '_' + item.text + '_' + item.comment)
          }
        }
        .justifyContent(FlexAlign.Start)
        .layoutWeight(1)
        .clip(true)
        .margin({ right: 12 })
        // 候选超过规定显示数 5：右侧 hide 位换 open 展开键
        if (this.candidates.length > 5) {
          this.topBarItem({ item: TOP_EXPAND_ITEM, cn: this.chineseMode, dark: this.dark })
        } else {
          this.topBarItem({ item: HIDE_ITEM, cn: this.chineseMode, dark: this.dark })
        }
      } else {
        // 顶栏 key 恒定：中英图标/文字由 Builder 内直读组件状态局部刷新，避免整条顶栏重建闪烁
        ForEach(TOP_BAR_ITEMS, (item: TopBarItem) => {
          this.topBarItem({ item: item, cn: this.chineseMode, dark: this.dark })
        }, (item: TopBarItem) => 'tb_' + this.palette.id + '_' + item.id + '_' + this.dark.toString())
        Blank()
        this.topBarItem({ item: HIDE_ITEM, cn: this.chineseMode, dark: this.dark })
      }
    }
    .width('100%')
    .height(this.layout.topHeight)
    .alignItems(VerticalAlign.Center)
    .backgroundColor(this.paintColor(
      this.frame.preedit.length > 0 || this.convenienceGuide ? this.palette.candidateBg : this.palette.statusBg))
  }

  private topBarMarginLeft(id: string): number {
    return id === 'menu' ? EDGE_ALIGN_MARGIN : 0;
  }

  private topBarMarginRight(id: string): number {
    return id === 'hide' || id === 'open' ? EDGE_ALIGN_MARGIN : 0;
  }

  private topBarIcon(id: string, cn: boolean): string {
    if (id === 'cn') {
      return iconOf(this.icons, cn ? 'cn' : 'en');
    }
    if (id === 'day') {
      return iconOf(this.icons, 'day');
    }
    return iconOf(this.icons, id);
  }

  private topBarLabel(id: string, label: string, cn: boolean, dark: boolean): string {
    if (id === 'cn') {
      return cn ? '中' : '英';
    }
    if (id === 'day') {
      return dark ? '夜' : '日';
    }
    return label;
  }

  /** 顶栏功能位：中英/日夜图标与文字直读组件状态，避免二层 Builder 参数缓存 */
  @Builder
  private topBarItem($$: TopBarState) {
    Row() {
      // 内联绘制，绕开 iconOrText 多参数按值 Builder 缓存；中英图标直读组件状态局部刷新
      // 顶栏图片图标 24vp；☰ 为纯文字图标，字形重心偏上，下移 3vp 与图片视觉居中对齐
      if (this.topBarIcon($$.item.id, this.chineseMode).length > 0) {
        Image(this.imageSrcOf(this.topBarIcon($$.item.id, this.chineseMode)))
          .width(24)
          .height(24)
          .objectFit(ImageFit.Contain)
      } else {
        Text(this.topBarLabel($$.item.id, $$.item.label, this.chineseMode, this.dark))
          .fontSize(18)
          .fontColor(this.paintColor(this.palette.slots.letter.fg))
          .fontFamily('HarmonyOS Sans')
          .fontWeight(FontWeight.Medium)
          .translate({ y: $$.item.id === 'menu' ? 3 : 0 })
      }
    }
    .width($$.item.id === 'cn' ? 52 : 44)
    .height(this.layout.topHeight)
    .margin({ left: this.topBarMarginLeft($$.item.id), right: this.topBarMarginRight($$.item.id) })
    .justifyContent(FlexAlign.Center)
    .flexShrink(0)
    .gesture(
      GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ duration: 500, repeat: false }).onAction((): void => {
          if ($$.item.id === 'day') {
            this.resetThemeAuto();
          }
        }),
        TapGesture({ count: 1 }).onAction((): void => {
          if ($$.item.id === 'menu') {
            // ☰ 作为功能键盘开关：已在功能页时再点回主键盘
            if (this.activeLayer === 'function') {
              this.funcMenu = '';
              this.switchLayer('letter');
            } else {
              this.switchLayer('function');
            }
          } else if ($$.item.id === 'cn') {
            WindCoreBridge.getInstance().toggleChinese();
          } else if ($$.item.id === 'clip') {
            this.switchLayer('clip');
          } else if ($$.item.id === 'day') {
            this.toggleTheme();
          } else if ($$.item.id === 'hide') {
            this.hideKeyboard();
          } else if ($$.item.id === 'open') {
            this.openExpanded();
          }
        })
      )
    )
  }

  private openExpanded(): void {
    this.expandedOffset = 0;
    AppStorage.setOrCreate<boolean>('flypy_candidate_expanded', true);
  }

  private expandedPageNo(): string {
    return (Math.floor(this.expandedOffset / EXPANDED_PAGE_SIZE) + 1).toString();
  }

  private turnExpandedPage(delta: number): void {
    const next: number = this.expandedOffset + delta * EXPANDED_PAGE_SIZE;
    if (next < 0) {
      return;
    }
    const items: FlypyCandidateItem[] =
      WindCoreBridge.getInstance().loadCandidatesAt(next, EXPANDED_PAGE_SIZE);
    if (items.length > 0) {
      this.expandedOffset = next;
    }
  }

  private clearAndCloseExpanded(): void {
    WindCoreBridge.getInstance().clearCode(this.frame.preedit.length);
    AppStorage.setOrCreate<FlypyFrame>('flypy_frame', EMPTY_FRAME);
    AppStorage.setOrCreate<FlypyCandidateItem[]>('flypy_candidates', []);
    this.expandedOffset = 0;
    AppStorage.setOrCreate<boolean>('flypy_candidate_expanded', false);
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
            this.expandedOffset = 0;
            AppStorage.setOrCreate<boolean>('flypy_candidate_expanded', false);
          })
      }
      .width('100%')
      .height(36)
      Scroll() {
        Flex({ wrap: FlexWrap.Wrap, direction: FlexDirection.Row }) {
          ForEach(this.candidates, (item: FlypyCandidateItem, idx: number) => {
            Row() {
              Text((this.expandedOffset + idx + 1).toString())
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
              this.pickCandidate(item.index);
              this.expandedOffset = 0;
              AppStorage.setOrCreate<boolean>('flypy_candidate_expanded', false);
            })
          }, (item: FlypyCandidateItem) => 'exp_' + this.palette.id + '_' +
            item.index.toString() + '_' + item.text)
        }
        .width('100%')
      }
      .width('100%')
      .layoutWeight(1)
      .scrollable(ScrollDirection.Vertical)
      Row() {
        Text('上一页')
          .fontSize(15)
          .fontColor(this.paintColor(this.palette.slots.letter.fg))
          .padding({ left: 16, right: 16, top: 8, bottom: 8 })
          .onClick(() => {
            this.turnExpandedPage(-1);
          })
        Text('第 ' + this.expandedPageNo() + ' 页')
          .fontSize(14)
          .fontColor(this.paintColor(this.palette.candidateHintFg))
        Text('下一页')
          .fontSize(15)
          .fontColor(this.paintColor(this.palette.slots.letter.fg))
          .padding({ left: 16, right: 16, top: 8, bottom: 8 })
          .onClick(() => {
            this.turnExpandedPage(1);
          })
        Blank()
        Text('清屏返回')
          .fontSize(15)
          .fontColor(this.paintColor(this.palette.candidateFirstFg))
          .padding({ left: 16, right: 16, top: 8, bottom: 8 })
          .onClick(() => {
            this.clearAndCloseExpanded();
          })
      }
      .width('100%')
      .height(44)
      .alignItems(VerticalAlign.Center)
      .backgroundColor(this.paintColor(this.palette.layerTop))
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
        Scroll() {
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
          .justifyContent(FlexAlign.Start)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollable(ScrollDirection.Vertical)
        .scrollBar(BarState.Auto)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.paintColor(this.palette.candidateBg))
  }

  /** 单层独立键区子树：组件只属于本层，切层仅切 visibility，不跨层换内容 */
  @Builder
  private layerKeys($$: LayerState) {
    Column() {
      ForEach(this.rowsOfLayer($$.layer, this.chineseMode),
        (row: RowDef, rowIdx: number) => {
          Row() {
            if (row.leadWeight > 0) {
              Row().layoutWeight(row.leadWeight)
            }
            ForEach(row.keys, (key: KeyDef) => {
              this.keyButton({
                key: key,
                layer: $$.layer,
                pal: this.palette,
                pressedId: this.pressedId,
                chinese: this.chineseMode,
                locked: this.shiftLocked,
                once: this.shiftOnce,
                punct: this.punctSwap
              })
            }, (key: KeyDef) => 'k_' + $$.layer + '_' + rowIdx.toString() + '_' + key.id)
            if (row.tailWeight > 0) {
              Row().layoutWeight(row.tailWeight)
            }
          }
          .width('100%')
          .height(this.rowHeight())
        }, (row: RowDef, rowIdx: number) => 'r_' + $$.layer + '_' + rowIdx.toString())
    }
    .width('100%')
    .visibility($$.active === $$.layer ? Visibility.Visible : Visibility.None)
  }

  @Builder
  private keyArea() {
    Stack() {
      // 顶层键盘区背景图直接读 @State palette（bg/bar 在最外层铺满全高，这里从键区顶部铺下来）
      if (this.layerImageName(this.palette.layerTop).length > 0) {
        Image(this.imageSrcOf(this.layerImageName(this.palette.layerTop)))
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Fill)
      } else {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(this.paintColor(this.palette.layerTop))
      }
      if (this.expanded) {
        this.expandedView()
      } else if (this.activeLayer === 'clip') {
        this.clipPanel()
      } else {
        Column() {
          // 按需常驻：已挂载各层子树永久保留，ForEach key 恒为层名；切层只改 visibility
          ForEach(this.mountedLayers, (layer: string) => {
            this.layerKeys({
              layer: layer,
              active: this.activeLayer,
              pal: this.palette,
              pressedId: this.pressedId,
              chinese: this.chineseMode,
              locked: this.shiftLocked,
              once: this.shiftOnce,
              punct: this.punctSwap
            })
          }, (layer: string) => 'layer_' + layer)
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

  /** 直通命令（如 ohx）出现固定/浮动候选窗选项时，即使浮动态也临时露出顶栏保证能点回固定 */
  private isDirectCommandCandidates(): boolean {
    for (let i = 0; i < this.candidates.length; i++) {
      const text: string = this.candidates[i].text;
      if (text === '[固定候选]' || text === '[浮动候选]') {
        return true;
      }
    }
    return false;
  }

  /** 按 UI 当前帧与候选词面前置分发鸿蒙直通：命中即消费编码并返回 true，避免落到核心 $CC 报未登记键 */
  private tryDirectCandidate(): boolean {
    if (this.candidates.length === 0) {
      return false;
    }
    const bridge: WindCoreBridge = WindCoreBridge.getInstance();
    const code: string = this.frame.preedit;
    const first: FlypyCandidateItem = this.candidates[0];
    if (bridge.dispatchHarmonyCandidate(code, first.text, code.length)) {
      this.lastTapId = '';
      this.lastSwipeUpId = '';
      AppStorage.setOrCreate<boolean>('flypy_convenience_guide', false);
      return true;
    }
    return false;
  }

  /** 候选上屏统一入口：先按 UI 当前帧与候选词面前置分发鸿蒙直通，避免落到核心 $CC 报未登记键 */
  private pickCandidate(index: number): void {
    const bridge: WindCoreBridge = WindCoreBridge.getInstance();
    const code: string = this.frame.preedit;
    const found: FlypyCandidateItem | undefined = this.candidates.find(
      (item: FlypyCandidateItem): boolean => item.index === index);
    if (found !== undefined && bridge.dispatchHarmonyCandidate(code, found.text, code.length)) {
      this.lastTapId = '';
      this.lastSwipeUpId = '';
      AppStorage.setOrCreate<boolean>('flypy_convenience_guide', false);
      return;
    }
    bridge.selectCandidate(index);
  }

  build() {
    Column() {
      // 浮动候选窗态彻底隐藏固定候选窗（主面板同步减去 topHeight，按键尺寸与位置不变）；
      // 直通候选临时露出顶栏以点回固定；候选展开态隐藏顶栏，整块面板交给展开候选/键盘区
      Stack() {
        Image(this.imageSrcOf(this.layerImageName(this.palette.layerBase)))
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Fill)
        Image(this.imageSrcOf(this.layerImageName(this.palette.layerMiddle)))
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Fill)
        Column() {
          if (this.funcReady && !this.expanded &&
            (!this.floating || this.isDirectCommandCandidates())) {
            this.topBar()
          }
          this.keyArea()
          if (!this.isPhone) {
            this.bottomBar()
          }
        }
        .width('100%')
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: this.sideGap(), right: this.sideGap() })
  }
}

import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { inputMethod } from '@kit.IMEKit';
import { vibrator } from '@kit.SensorServiceKit';
import { FlypyFrame, FlypyCandidateItem, WindCoreBridge } from '../inputmethod/WindCoreBridge';
import { DEFAULT_LAYOUT, GestureAction, KeyDef, LayoutDef, RowDef } from './KeyboardLayout';
import {
  DAY_ICONS, DAY_PALETTE, NIGHT_ICONS, NIGHT_PALETTE,
  KeySlotPaint, PaintSpec, PaletteDef, TopIcons, resolveSlot
} from './SkinPalette';

const EMPTY_FRAME: FlypyFrame = {
  preedit: '',
  modeLabel: '',
  composing: false,
  hasCandidates: false,
  page: 1,
  totalPages: 1
};

@Entry
@Component
struct KeyboardPanel {
  @StorageLink('flypy_frame') frame: FlypyFrame = EMPTY_FRAME;
  @StorageLink('flypy_candidates') candidates: FlypyCandidateItem[] = [];
  @StorageLink('flypy_chinese') chineseMode: boolean = true;
  @StorageProp('flypy_dark') @Watch('onDarkChange') dark: boolean = false;
  @StorageProp('flypy_is_phone') isPhone: boolean = false;
  @StorageProp('flypy_floating') floating: boolean = false;
  @StorageProp('flypy_embed_preedit') embed: boolean = false;
  @StorageProp('flypy_punct_swap') punctSwap: boolean = false;
  @StorageProp('flypy_candidate_expanded') expanded: boolean = false;
  @StorageProp('flypy_theme_mode') themeMode: string = 'auto';
  @State private palette: PaletteDef = DAY_PALETTE;
  @State private icons: TopIcons = DAY_ICONS;
  @State private numeric: boolean = false;
  @State private shiftLocked: boolean = false;
  @State private shiftOnce: boolean = false;
  @State private pressedId: string = '';
  @State private popText: string = '';

  private readonly layout: LayoutDef = DEFAULT_LAYOUT;
  private lastTapTime: number = 0;
  private lastTapId: string = '';
  private shiftOnceAt: number = 0;
  private suppressTap: boolean = false;
  private popTimer: number = -1;
  private repeatTimer: number = -1;

  private onDarkChange(): void {
    this.palette = this.dark ? NIGHT_PALETTE : DAY_PALETTE;
    this.icons = this.dark ? NIGHT_ICONS : DAY_ICONS;
    console.warn(`[FlyPY] panel dark=${this.dark} palette=${this.palette.id}`);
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
    this.onDarkChange();
  }

  aboutToDisappear(): void {
    if (this.popTimer >= 0) {
      clearTimeout(this.popTimer);
      this.popTimer = -1;
    }
    this.stopRepeatDelete();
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
      case 'kgb': return $r('app.media.kgb');
      case 'kgb_ax': return $r('app.media.kgb_ax');
      case 'kgb_ax_ye': return $r('app.media.kgb_ax_ye');
      case 'kgb_ye': return $r('app.media.kgb_ye');
      case 'key': return $r('app.media.key');
      case 'key_ax': return $r('app.media.key_ax');
      case 'tb_caps': return $r('app.media.tb_caps');
      case 'tb_caps_ye': return $r('app.media.tb_caps_ye');
      case 'tb_dx': return $r('app.media.tb_dx');
      case 'tb_dx_ye': return $r('app.media.tb_dx_ye');
      case 'tb_hc': return $r('app.media.tb_hc');
      case 'tb_hc_ye': return $r('app.media.tb_hc_ye');
      case 'tb_hs': return $r('app.media.tb_hs');
      case 'tb_hs_ye': return $r('app.media.tb_hs_ye');
      case 'tb_kgyz': return $r('app.media.tb_kgyz');
      case 'tb_kgyz_ye': return $r('app.media.tb_kgyz_ye');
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

  /** 按键提示浮标 + 震动（按键音素材后续补） */
  private feedback(text: string): void {
    this.popText = text;
    if (this.popTimer >= 0) {
      clearTimeout(this.popTimer);
    }
    this.popTimer = setTimeout((): void => {
      this.popText = '';
      this.popTimer = -1;
    }, 180);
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

  private onSymbol(text: string): void {
    const cp = text.codePointAt(0);
    if (cp !== undefined) {
      WindCoreBridge.getInstance().press(0, cp, 0, 0);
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
      this.feedback('abc');
      return;
    }
    this.shiftOnce = true;
    this.shiftOnceAt = now;
    this.feedback('Abc');
  }

  /** shift 英文态双击（300ms 内）：进入大写锁定，再点回日常 */
  private onShiftEnglishDoubleTap(): void {
    this.shiftOnce = false;
    this.shiftLocked = !this.shiftLocked;
    this.feedback(this.shiftLocked ? 'ABC' : 'abc');
  }

  private runAction(action: GestureAction | undefined, key: KeyDef): void {
    if (action === undefined || action.kind === 'none') {
      return;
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
      case 'punct':
        if (action.alt > 0 && this.candidates.length > 0) {
          bridge.selectCandidateAt(action.alt - 1);
        } else {
          this.onSymbol(action.value);
        }
        break;
      case 'candidate':
        bridge.selectCandidateAt(action.alt);
        break;
      case 'code':
        if (action.value === 'space') {
          bridge.press(1, 0, 0, 0);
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
        if (action.value === 'num') {
          this.numeric = true;
        } else if (action.value === 'letter') {
          this.numeric = false;
        } else if (action.value === 'function') {
          console.info('[FlyPY] function layer reserved');
        }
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
  }

  private onTap(key: KeyDef): void {
    if (this.suppressTap) {
      this.suppressTap = false;
      return;
    }
    const now = Date.now();
    if (key.id === 'shift' && !this.chineseMode &&
      this.lastTapId === 'shift' && now - this.lastTapTime <= 300) {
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
    this.suppressTap = true;
    this.stopRepeatDelete();
    this.feedback(this.keyFaceLabel(key));
    this.runAction(key.actions.longPress === undefined ? key.actions.tap : key.actions.longPress, key);
  }

  private onSwipe(key: KeyDef, dir: string): void {
    this.suppressTap = true;
    this.stopRepeatDelete();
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
      this.runAction(action, key);
    }
  }

  private keyFaceLabel(key: KeyDef): string {
    if (key.id === 'space') {
      return this.chineseMode ? '中文' : 'En';
    }
    if (key.slot === 'letter') {
      if ((this.chineseMode || this.shiftLocked || this.shiftOnce) && /^[a-z]$/.test(key.label)) {
        return key.label.toUpperCase();
      }
      return key.label;
    }
    if (key.id === 'period' && this.punctSwap) {
      return '，';
    }
    if (key.id === 'comma' && this.punctSwap) {
      return '。';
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

  private findKey(id: string): KeyDef | undefined {
    const rows = this.numeric ? this.layout.numRows : this.layout.letterRows;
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

  private slotOfKey(key: KeyDef): KeySlotPaint {
    const ek = this.effectiveKey(key);
    return resolveSlot(this.palette, ek.id, ek.slot);
  }

  private bgOfKey(key: KeyDef): PaintSpec {
    const p = this.slotOfKey(key);
    return this.pressedId === this.effectiveKey(key).id ? p.pressedBg : p.bg;
  }

  private fgOfKey(key: KeyDef): PaintSpec {
    const p = this.slotOfKey(key);
    return this.pressedId === this.effectiveKey(key).id ? p.pressedFg : p.fg;
  }

  private async switchIme(): Promise<void> {
    try {
      const list: Array<inputMethod.InputMethodProperty> =
        await inputMethod.getSetting().getInputMethods(true);
      if (list.length <= 1) {
        console.info('[FlyPY] switchIme: only one enabled ime');
        return;
      }
      const cur = inputMethod.getCurrentInputMethod();
      let idx = -1;
      for (let i = 0; i < list.length; i++) {
        if (list[i].name === cur.name && list[i].id === cur.id) {
          idx = i;
          break;
        }
      }
      const next = list[(idx + 1) % list.length];
      const ok = await inputMethod.switchInputMethod(next);
      console.info(`[FlyPY] switchIme -> ${next.name}/${next.id} ok=${ok}`);
    } catch (err) {
      console.error(`[FlyPY] switchIme failed: ${JSON.stringify(err)}`);
    }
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

  @Builder
  private foreground(text: string, p: PaintSpec, isHint: boolean) {
    if (p.image !== null) {
      Image(this.resourceOf(p.image.name))
        .width(28)
        .height(28)
        .objectFit(ImageFit.Contain)
        .margin({
          top: p.image.offset.top,
          bottom: p.image.offset.bottom,
          left: p.image.offset.left,
          right: p.image.offset.right
        })
    } else {
      Text(text)
        .fontSize(isHint ? 10 : 21)
        .fontColor(this.paintColor(p))
        .fontFamily('HarmonyOS Sans')
        .fontWeight(isHint ? FontWeight.Normal : FontWeight.Medium)
    }
  }

  @Builder
  private keyButton(key: KeyDef) {
    Button() {
      Stack({ alignContent: Alignment.Center }) {
        this.paintLayer(this.bgOfKey(key))
        if (this.effectiveKey(key).id === 'num') {
          this.foreground('ϟ12', this.fgOfKey(key), false)
        } else if (this.effectiveKey(key).id === 'period' || this.effectiveKey(key).id === 'comma') {
          Column() {
            this.foreground(this.effectiveKey(key).hint, this.slotOfKey(key).hintFg, true)
            this.foreground(this.keyFaceLabel(key), this.fgOfKey(key), false)
          }
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
          .height(40)
        } else if (this.effectiveKey(key).id === 'space') {
          Stack({ alignContent: Alignment.TopEnd }) {
            Text(this.keyFaceLabel(key))
              .fontSize(13)
              .fontColor(this.paintColor(this.slotOfKey(key).hintFg))
              .margin({ top: 6, right: 12 })
          }
          .width('100%')
          .height('100%')
        } else if (this.effectiveKey(key).slot === 'enter') {
          Image(this.icons.hc).width(28).height(28).objectFit(ImageFit.Contain)
        } else if (this.effectiveKey(key).id === 'shift') {
          Image(this.shiftLocked ? this.icons.caps : this.icons.dx)
            .width(28).height(28).objectFit(ImageFit.Contain)
        } else if (this.effectiveKey(key).id === 'backspace') {
          Image(this.icons.hs).width(28).height(28).objectFit(ImageFit.Contain)
        } else {
          Column() {
            if (this.effectiveKey(key).hint.length > 0) {
              this.foreground(this.effectiveKey(key).hint, this.slotOfKey(key).hintFg, true)
            }
            this.foreground(this.keyFaceLabel(key), this.fgOfKey(key), false)
          }
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
        }
        if (this.popText.length > 0 && this.pressedId === this.effectiveKey(key).id) {
          Text(this.popText)
            .fontSize(28)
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
    .layoutWeight(this.effectiveKey(key).weight)
    .height(this.layout.rowHeight)
    .gesture(
      GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ duration: 320, repeat: false }).onAction((): void => {
          this.pressedId = this.effectiveKey(key).id;
          this.onLongPress(this.effectiveKey(key));
        }),
        PanGesture({ distance: 20 }).onActionEnd((e: GestureEvent): void => {
          this.pressedId = '';
          const dx = e.offsetX;
          const dy = e.offsetY;
          if (Math.abs(dx) > Math.abs(dy)) {
            this.onSwipe(this.effectiveKey(key), dx < 0 ? 'left' : 'right');
          } else {
            this.onSwipe(this.effectiveKey(key), dy < 0 ? 'up' : 'down');
          }
        }),
        TapGesture({ count: 1 }).onAction((): void => {
          this.pressedId = this.effectiveKey(key).id;
          this.onTap(this.effectiveKey(key));
          this.pressedId = '';
        })
      )
    )
  }

  @Builder
  private topBar() {
    Row() {
      if (this.frame.preedit.length > 0 || this.candidates.length > 0) {
        if (this.frame.preedit.length > 0) {
          Text(this.frame.preedit)
            .fontSize(14)
            .fontColor(this.paintColor(this.palette.preeditFg))
            .margin({ left: 12, right: 6 })
        }
        Row() {
          ForEach(this.candidates, (item: FlypyCandidateItem, idx: number) => {
            Row() {
              Text((idx + 1).toString())
                .fontSize(12)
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
            .alignItems(VerticalAlign.Bottom)
            .padding({ left: 6, right: 12 })
            .onClick(() => {
              WindCoreBridge.getInstance().selectCandidate(item.index);
            })
          }, (item: FlypyCandidateItem) => this.palette.id + '_' +
            item.index.toString() + '_' + item.text + '_' + item.comment)
        }
        .justifyContent(FlexAlign.Start)
        .layoutWeight(1)
      } else {
        this.topIcon(this.icons.open, 44, 0)
        Stack({ alignContent: Alignment.Center }) {
          Image(this.chineseMode ? this.icons.cn : this.icons.en)
            .height(40)
            .width(52)
            .objectFit(ImageFit.Contain)
        }
        .width(52)
        .height(40)
        .onClick(() => {
          WindCoreBridge.getInstance().toggleChinese();
        })
        this.topIcon(this.icons.clip, 44, 0)
        this.topIcon(this.icons.urf, 44, 0)
        this.topIcon(this.icons.day, 44, 1)
        Blank()
        this.topIcon(this.icons.hide, 44, 2)
      }
    }
    .width('100%')
    .height(this.layout.topHeight)
    .backgroundColor(this.paintColor(this.frame.preedit.length > 0 ? this.palette.candidateBg : this.palette.statusBg))
  }

  /** mode: 0=普通 1=日夜切换(长按回自动) 2=隐藏键盘 */
  @Builder
  private topIcon(icon: string, width: number, mode: number) {
    Row() {
      Image(this.resourceOf(icon))
        .height(40)
        .width(width)
        .objectFit(ImageFit.Contain)
    }
    .width(width)
    .height(40)
    .justifyContent(FlexAlign.Center)
    .gesture(
      GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ duration: 500, repeat: false }).onAction((): void => {
          if (mode === 1) {
            this.resetThemeAuto();
          }
        }),
        TapGesture({ count: 1 }).onAction((): void => {
          if (mode === 1) {
            this.toggleTheme();
          } else if (mode === 2) {
            this.hideKeyboard();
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
              .fontSize(12)
              .fontColor(this.paintColor(this.palette.candidateHintFg))
              .margin({ right: 4 })
            Text(item.text)
              .fontSize(20)
              .fontColor(this.paintColor(idx === 0 ? this.palette.candidateFirstFg : this.palette.candidateFg))
            if (item.comment.length > 0) {
              Text(item.comment)
                .fontSize(13)
                .fontColor(this.paintColor(this.palette.candidateHintFg))
                .margin({ left: 4 })
            }
          }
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

  @Builder
  private keyArea() {
    Stack() {
      this.paintLayer(this.palette.layerBase)
      this.paintLayer(this.palette.layerMiddle)
      this.paintLayer(this.palette.layerTop)
      if (this.expanded) {
        this.expandedView()
      } else {
        Column() {
          ForEach(this.numeric ? this.layout.numRows : this.layout.letterRows,
            (row: RowDef, rowIdx: number) => {
              Row() {
                if (row.leadWeight > 0) {
                  Row().layoutWeight(row.leadWeight)
                }
                ForEach(row.keys, (key: KeyDef) => {
                  this.keyButton(key)
                }, (key: KeyDef) => this.palette.id + '_' + key.id + '_' + this.chineseMode)
                if (row.tailWeight > 0) {
                  Row().layoutWeight(row.tailWeight)
                }
              }
              .width('100%')
              .height(this.layout.rowHeight)
            }, (row: RowDef, rowIdx: number) => 'row_' + this.palette.id + '_' +
              (this.numeric ? 'n' : 'l') + '_' + rowIdx.toString())
        }
        .width('100%')
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private bottomBar() {
    Column() {
      Row() {
        Text('🌐')
          .fontSize(22)
          .fontColor(this.paintColor(this.palette.candidateHintFg))
          .margin({ left: 28 })
          .onClick(() => {
            this.switchIme();
          })
        Blank()
        Text('音形')
          .fontSize(13)
          .fontColor(this.paintColor(this.palette.candidateHintFg))
          .margin({ right: 12 })
        Image(this.resourceOf(this.icons.hide))
          .height(28)
          .width(38)
          .objectFit(ImageFit.Contain)
          .margin({ right: 28 })
          .onClick(() => {
            this.hideKeyboard();
          })
      }
      .width('100%')
      .height(40)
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
      if (!this.floating) {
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

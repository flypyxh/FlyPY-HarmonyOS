import { display } from '@kit.ArkUI';
import { inputMethodEngine } from '@kit.IMEKit';
import { FloatingWindowMetrics, floatingWindowMetrics, FlypyCandidateItem, FlypyFrame, WindCoreBridge } from '../inputmethod/WindCoreBridge';
import { DAY_PALETTE, NIGHT_PALETTE, PaintSpec, PaletteDef } from './SkinPalette';

/** 浮窗左缘对齐光标时的额外右移量（vp）：0 表示左缘严格贴齐光标。 */
const FOLLOW_SHIFT_VP: number = 0;

const EMPTY_FRAME: FlypyFrame = {
  preedit: '',
  modeLabel: '',
  composing: false,
  hasCandidates: false,
  page: 1,
  totalPages: 1
};

interface CandidateBgSlice {
  left: string;
  right: string;
  top: string;
  bottom: string;
}

/** 跟随光标的浮动候选窗：挂在 STATUS_BAR 辅助面板上，编码与候选合体浮卡。 */
@Entry
@Component
struct FloatingCandidate {
  @StorageLink('flypy_frame') @Watch('syncPanel') frame: FlypyFrame = EMPTY_FRAME;
  @StorageLink('flypy_candidates') @Watch('syncPanel') candidates: FlypyCandidateItem[] = [];
  @StorageLink('flypy_convenience_guide') @Watch('syncPanel') convenienceGuide: boolean = false;
  @StorageProp('flypy_dark') @Watch('onDarkChange') dark: boolean = false;
  @StorageProp('flypy_floating') @Watch('syncPanel') floating: boolean = false;
  @StorageProp('flypy_candidate_expanded') @Watch('syncPanel') expanded: boolean = false;
  @StorageProp('flypy_embed_preedit') embed: boolean = false;
  @StorageProp('flypy_cursor') @Watch('onCursorChange') cursor: string = '';
  @StorageProp('flypy_floating_seq') @Watch('syncPanel') reviveSeq: number = 0;
  @StorageProp('flypy_is_phone') isPhone: boolean = false;
  @State private palette: PaletteDef = DAY_PALETTE;
  private lastDirect: boolean = false;
  private lastVisible: boolean = false;

  private onDarkChange(): void {
    this.palette = this.dark ? NIGHT_PALETTE : DAY_PALETTE;
  }

  private paintColor(p: PaintSpec): string {
    return p.image === null && p.color.length > 0 ? p.color : '#00000000';
  }

  /** 浮窗底图：小圆角（14px）专用浮卡，保留 kgb 立体阴影与描边，按皮肤与日夜取对应资源 */
  private candidateBgResource(): Resource {
    const xh: boolean = this.palette.candidateBg.color.length === 0;
    if (xh) {
      return this.dark ? $r('app.media.float_xh_kgb_ye') : $r('app.media.float_xh_kgb');
    }
    return this.dark ? $r('app.media.float_kgb_ye') : $r('app.media.float_kgb');
  }

  /** 浮窗专用底图九宫格固定角，尺寸同 kgb（小鹤 410×164，淡然 416×164），圆角 14px 落在固定角内 */
  private candidateBgSlice(): CandidateBgSlice {
    const xh: boolean = this.palette.candidateBg.color.length === 0;
    const v: string = xh ? '175px' : '178px';
    return { left: v, right: v, top: '47px', bottom: '47px' };
  }

  /** 只有正在输入（编码/候选/引导态）时才需要露出浮窗 */
  private hasInput(): boolean {
    return this.frame.preedit.length > 0 || this.candidates.length > 0 || this.convenienceGuide;
  }

  /** 直通命令候选（固定/浮动候选窗）交给主键盘顶栏临时露出，保证一定能点回固定态 */
  private isDirectCommand(): boolean {
    for (let i = 0; i < this.candidates.length; i++) {
      const text: string = this.candidates[i].text;
      if (text === '[固定候选]' || text === '[浮动候选]') {
        return true;
      }
    }
    return false;
  }

  private metrics(): FloatingWindowMetrics {
    const disp = display.getDefaultDisplaySync();
    const density = disp.densityPixels > 0 ? disp.densityPixels : (disp.yDPI / 160);
    return floatingWindowMetrics(density, this.candidates, this.frame.preedit,
      this.embed, this.convenienceGuide);
  }

  /** 按光标坐标定位：浮窗左缘对齐光标；手机优先光标上方，上方空间不足放下方；平板放光标下方。 */
  private reposition(panel: inputMethodEngine.Panel): void {
    try {
      const disp = display.getDefaultDisplaySync();
      const density = disp.densityPixels > 0 ? disp.densityPixels : (disp.yDPI / 160);
      const m: FloatingWindowMetrics = this.metrics();
      const parts = this.cursor.split(',');
      let x = Math.round(disp.width * 0.05);
      let y = Math.round(disp.height * 0.3);
      if (parts.length === 3) {
        const cx = Number(parts[0]);
        const cy = Number(parts[1]);
        const ch = Number(parts[2]);
        if (!isNaN(cx) && !isNaN(cy) && !isNaN(ch)) {
          x = Math.max(0, Math.min(cx + Math.round(FOLLOW_SHIFT_VP * density), disp.width - m.w));
          const above = cy - m.h - Math.round(8 * density);
          const below = cy + ch + Math.round(8 * density);
          y = this.isPhone
            ? (above >= 0 ? above : Math.min(disp.height - m.h, below))
            : Math.min(disp.height - m.h, below);
        }
      }
      panel.resize(m.w, m.h)
        .then((): Promise<void> => panel.moveTo(Math.round(x), Math.round(y)))
        .catch((err: Object): void => {
          console.error(`[FlyPY] floating reposition failed: ${JSON.stringify(err)}`);
        });
    } catch (err) {
      console.error(`[FlyPY] reposition threw: ${JSON.stringify(err)}`);
    }
  }

  /** 浮窗显隐：浮动态、有输入、候选未展开、非直通候选时显示；切应用重建后由 reviveSeq 重新同步 */
  private syncPanel(): void {
    const panel = WindCoreBridge.getFloatingPanel();
    if (panel === undefined) {
      this.lastVisible = false;
      return;
    }
    // 对齐清风安卓版：直通动作生效后本轮编码与候选已清空，浮窗按空态立即收起，
    // 避免留下空白窗口；但 directHold 期间迟到的旧编码 candidates 不能再把浮窗弹出，
    // 以此杜绝「收敛再弹出」抽搐。
    if (WindCoreBridge.isDirectHold()) {
      const directVisible: boolean = this.floating && !this.expanded &&
        !this.isDirectCommand() && this.hasInput();
      if (!directVisible && this.lastVisible) {
        this.lastVisible = false;
        panel.hide()
          .catch((err: Object): void => {
            console.error(`[FlyPY] floating panel hide failed during direct action: ${JSON.stringify(err)}`);
          });
      }
      return;
    }
    this.lastDirect = this.isDirectCommand();
    const visible: boolean = this.floating && !this.expanded && !this.lastDirect && this.hasInput();
    if (visible) {
      this.reposition(panel);
      if (!this.lastVisible) {
        this.lastVisible = true;
        panel.show()
          .then((): void => { console.info('[FlyPY] floating panel show'); })
          .catch((err: Object): void => {
            this.lastVisible = false;
            console.error(`[FlyPY] floating panel show failed: ${JSON.stringify(err)}`);
          });
      }
    } else if (this.lastVisible) {
      this.lastVisible = false;
      panel.hide()
        .catch((err: Object): void => {
          console.error(`[FlyPY] floating panel hide failed: ${JSON.stringify(err)}`);
        });
    }
  }

  private onCursorChange(): void {
    const panel = WindCoreBridge.getFloatingPanel();
    if (panel !== undefined && this.floating && !this.expanded && !this.lastDirect && this.hasInput()) {
      this.reposition(panel);
    }
  }

  aboutToAppear(): void {
    this.onDarkChange();
    this.lastVisible = false;
    this.syncPanel();
  }

  private pick(item: FlypyCandidateItem): void {
    AppStorage.setOrCreate<boolean>('flypy_convenience_guide', false);
    if (!WindCoreBridge.getInstance().dispatchHarmonyCandidate(
      this.frame.preedit, item.text, this.frame.preedit.length)) {
      WindCoreBridge.getInstance().selectCandidate(item.index);
    }
  }

  @Builder
  private candidateItem(item: FlypyCandidateItem, idx: number): void {
    Row() {
      Text((idx + 1).toString())
        .fontSize(12)
        .fontColor(this.paintColor(this.palette.candidateHintFg))
        .margin({ right: 3 })
      Text(item.text)
        .fontSize(18)
        .fontColor(this.paintColor(idx === 0 ? this.palette.candidateFirstFg : this.palette.candidateFg))
      if (item.comment.length > 0) {
        Text(item.comment)
          .fontSize(12)
          .fontColor(this.paintColor(this.palette.candidateHintFg))
          .margin({ left: 3 })
      }
    }
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.pick(item);
    })
  }

  @Builder
  private preeditLine(): void {
    if (!this.embed && (this.frame.preedit.length > 0 || this.convenienceGuide)) {
      Text(this.frame.preedit.length > 0 ? this.frame.preedit : (this.convenienceGuide ? "'" : ''))
        .fontSize(15)
        .fontColor(this.paintColor(this.palette.preeditFg))
        .margin({ left: 8, right: 8 })
    }
  }

  @Builder
  private guideItem(): void {
    Row() {
      Text('1')
        .fontSize(12)
        .fontColor(this.paintColor(this.palette.candidateHintFg))
        .margin({ right: 3 })
      Text('=')
        .fontSize(18)
        .fontColor(this.paintColor(this.palette.candidateFirstFg))
    }
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      AppStorage.setOrCreate<boolean>('flypy_convenience_guide', false);
      WindCoreBridge.getInstance().clearCode(this.frame.preedit.length);
      WindCoreBridge.getInstance().insertTextRaw('=');
    })
  }

  build() {
    Stack() {
      Image(this.candidateBgResource())
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Fill)
        .resizable({ slice: this.candidateBgSlice() })
      Column() {
      if (this.metrics().vertical) {
        // 超过两个候选改竖排：编码单独占首行，候选逐行排列（最多 5 条）
        this.preeditLine()
        ForEach(this.candidates.slice(0, 5), (item: FlypyCandidateItem, idx: number) => {
          Row() {
            this.candidateItem(item, idx)
          }
          .width('100%')
          .padding({ left: 8, right: 8, top: 2, bottom: 2 })
          .margin({ bottom: 2 })
        }, (item: FlypyCandidateItem) => item.index.toString() + '_' + item.text + '_' + item.comment)
      } else {
        Row() {
          this.preeditLine()
          Row() {
            if (this.convenienceGuide && this.candidates.length === 0) {
              this.guideItem()
            } else {
              ForEach(this.candidates.slice(0, 2), (item: FlypyCandidateItem, idx: number) => {
                Row() {
                  this.candidateItem(item, idx)
                }
                .margin({ right: idx === 0 ? 14 : 0 })
              }, (item: FlypyCandidateItem) => item.index.toString() + '_' + item.text + '_' + item.comment)
            }
          }
          .layoutWeight(1)
          .justifyContent(FlexAlign.Start)
        }
        .width('100%')
        .height('100%')
        .alignItems(VerticalAlign.Center)
      }
      }
      .width('100%')
      .height('100%')
      .padding({ left: 4, right: 4, top: 2, bottom: 2 })
    }
    .width('100%')
    .height('100%')
  }
}

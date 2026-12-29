import { display } from '@kit.ArkUI';
import { inputMethodEngine } from '@kit.IMEKit';
import { FlypyCandidateItem, FlypyFrame, WindCoreBridge } from '../inputmethod/WindCoreBridge';
import { DAY_PALETTE, NIGHT_PALETTE, PaintSpec, PaletteDef } from './SkinPalette';

const EMPTY_FRAME: FlypyFrame = {
  preedit: '',
  modeLabel: '',
  composing: false,
  hasCandidates: false,
  page: 1,
  totalPages: 1
};

/** 跟随光标的浮动候选窗：挂在 STATUS_BAR 辅助面板上，编码与候选合体浮卡。 */
@Entry
@Component
struct FloatingCandidate {
  @StorageLink('flypy_frame') frame: FlypyFrame = EMPTY_FRAME;
  @StorageLink('flypy_candidates') @Watch('onCandidatesChange') candidates: FlypyCandidateItem[] = [];
  @StorageLink('flypy_convenience_guide') convenienceGuide: boolean = false;
  @StorageProp('flypy_dark') @Watch('onDarkChange') dark: boolean = false;
  @StorageProp('flypy_floating') @Watch('syncPanel') floating: boolean = false;
  @StorageProp('flypy_candidate_expanded') @Watch('syncPanel') expanded: boolean = false;
  @StorageProp('flypy_embed_preedit') embed: boolean = false;
  @StorageProp('flypy_cursor') @Watch('onCursorChange') cursor: string = '';
  @StorageProp('flypy_is_phone') isPhone: boolean = false;
  @State private palette: PaletteDef = DAY_PALETTE;
  private lastDirect: boolean = false;

  private onDarkChange(): void {
    this.palette = this.dark ? NIGHT_PALETTE : DAY_PALETTE;
  }

  private paintColor(p: PaintSpec): string {
    return p.image === null && p.color.length > 0 ? p.color : '#00000000';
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

  /** 按光标坐标定位：手机优先光标上方，上方空间不足放下方；平板放光标下方。 */
  private reposition(panel: inputMethodEngine.Panel): void {
    try {
      const disp = display.getDefaultDisplaySync();
      const density = disp.densityPixels > 0 ? disp.densityPixels : (disp.yDPI / 160);
      const winH = Math.round(56 * density);
      const winW = Math.round(disp.width * 0.9);
      const parts = this.cursor.split(',');
      let x = Math.round(disp.width * 0.05);
      let y = Math.round(disp.height * 0.3);
      if (parts.length === 3) {
        const cx = Number(parts[0]);
        const cy = Number(parts[1]);
        const ch = Number(parts[2]);
        if (!isNaN(cx) && !isNaN(cy) && !isNaN(ch)) {
          x = Math.max(0, Math.min(cx - Math.round(winW / 2), disp.width - winW));
          const above = cy - winH - Math.round(8 * density);
          const below = cy + ch + Math.round(8 * density);
          y = this.isPhone
            ? (above >= 0 ? above : Math.min(disp.height - winH, below))
            : Math.min(disp.height - winH, below);
        }
      }
      panel.resize(winW, winH)
        .then((): Promise<void> => panel.moveTo(Math.round(x), Math.round(y)))
        .catch((err: Object): void => {
          console.error(`[FlyPY] floating reposition failed: ${JSON.stringify(err)}`);
        });
    } catch (err) {
      console.error(`[FlyPY] reposition threw: ${JSON.stringify(err)}`);
    }
  }

  /** 浮窗显隐：浮动态且候选未展开、非直通候选时显示；否则隐藏。 */
  private syncPanel(): void {
    const panel = WindCoreBridge.getFloatingPanel();
    if (panel === undefined) {
      return;
    }
    this.lastDirect = this.isDirectCommand();
    if (this.floating && !this.expanded && !this.lastDirect) {
      this.reposition(panel);
      panel.show()
        .then((): void => { console.info('[FlyPY] floating panel show'); })
        .catch((err: Object): void => {
          console.error(`[FlyPY] floating panel show failed: ${JSON.stringify(err)}`);
        });
    } else {
      panel.hide()
        .catch((err: Object): void => {
          console.error(`[FlyPY] floating panel hide failed: ${JSON.stringify(err)}`);
        });
    }
  }

  /** 仅在直通候选出现/消失的边界切换浮窗显隐，避免每次候选刷新重复 show/hide */
  private onCandidatesChange(): void {
    const direct: boolean = this.isDirectCommand();
    if (direct !== this.lastDirect) {
      this.syncPanel();
    }
  }

  private onCursorChange(): void {
    const panel = WindCoreBridge.getFloatingPanel();
    if (panel !== undefined && this.floating && !this.expanded && !this.isDirectCommand()) {
      this.reposition(panel);
    }
  }

  aboutToAppear(): void {
    this.onDarkChange();
    this.syncPanel();
  }

  build() {
    Column() {
      Row() {
        // 非嵌入编码方式：左侧编码区；便捷引导态固定显示单引号前缀
        if (!this.embed && (this.frame.preedit.length > 0 || this.convenienceGuide)) {
          Text(this.convenienceGuide ? "'" + this.frame.preedit : this.frame.preedit)
            .fontSize(16)
            .fontColor(this.paintColor(this.palette.preeditFg))
            .margin({ left: 12, right: 8 })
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
              AppStorage.setOrCreate<boolean>('flypy_convenience_guide', false);
              if (!WindCoreBridge.getInstance().dispatchHarmonyCandidate(
                this.frame.preedit, item.text, this.frame.preedit.length)) {
                WindCoreBridge.getInstance().selectCandidate(item.index);
              }
            })
          }, (item: FlypyCandidateItem) => item.index.toString() + '_' + item.text + '_' + item.comment)
        }
        .justifyContent(FlexAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.paintColor(this.palette.candidateBg))
      .borderRadius(16)
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 10, right: 10, top: 4, bottom: 4 })
  }
}

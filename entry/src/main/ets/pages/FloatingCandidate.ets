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

@Entry
@Component
struct FloatingCandidate {
  @StorageLink('flypy_frame') frame: FlypyFrame = EMPTY_FRAME;
  @StorageLink('flypy_candidates') candidates: FlypyCandidateItem[] = [];
  @StorageProp('flypy_dark') @Watch('onDarkChange') dark: boolean = false;
  @StorageProp('flypy_floating') @Watch('onFloatingChange') floating: boolean = false;
  @StorageProp('flypy_candidate_expanded') @Watch('onFloatingChange') expanded: boolean = false;
  @StorageProp('flypy_embed_preedit') embed: boolean = false;
  @StorageProp('flypy_cursor') cursor: string = '';
  @StorageProp('flypy_is_phone') isPhone: boolean = false;
  @State private palette: PaletteDef = DAY_PALETTE;

  private onDarkChange(): void {
    this.palette = this.dark ? NIGHT_PALETTE : DAY_PALETTE;
  }

  private paintColor(p: PaintSpec): string {
    return p.image === null && p.color.length > 0 ? p.color : '#00000000';
  }

  /** 按光标坐标定位：手机在光标上方，平板在光标下方。 */
  private reposition(panel: inputMethodEngine.Panel): void {
    try {
      const disp = display.getDefaultDisplaySync();
      const density = disp.densityPixels > 0 ? disp.densityPixels : (disp.yDPI / 160);
      const winH = Math.round(56 * density);
      const winW = Math.round(disp.width * 0.9);
      panel.resize(winW, winH)
        .then((): void => {
          const parts = this.cursor.split(',');
          let x = Math.round(disp.width * 0.05);
          let y = this.isPhone ? Math.round(disp.height * 0.3) : Math.round(disp.height * 0.4);
          if (parts.length === 3) {
            const cx = Number(parts[0]);
            const cy = Number(parts[1]);
            const ch = Number(parts[2]);
            if (!isNaN(cx) && !isNaN(cy) && !isNaN(ch)) {
              x = Math.max(0, Math.min(cx - Math.round(winW / 2), disp.width - winW));
              y = this.isPhone
                ? Math.max(0, cy - winH - Math.round(8 * density))
                : Math.min(disp.height - winH, cy + ch + Math.round(8 * density));
            }
          }
          panel.moveTo(Math.round(x), Math.round(y))
            .catch((err: Object): void => {
              console.error(`[FlyPY] floating moveTo failed: ${JSON.stringify(err)}`);
            });
        })
        .catch((err: Object): void => {
          console.error(`[FlyPY] floating resize failed: ${JSON.stringify(err)}`);
        });
    } catch (err) {
      console.error(`[FlyPY] reposition threw: ${JSON.stringify(err)}`);
    }
  }

  private onFloatingChange(): void {
    const panel = WindCoreBridge.getFloatingPanel();
    if (panel === undefined) {
      return;
    }
    // 展开候选占满键盘面板时不再另显浮动候选窗，避免双份候选
    if (this.floating && !this.expanded) {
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

  aboutToAppear(): void {
    this.onDarkChange();
    this.onFloatingChange();
  }

  build() {
    Row() {
      // 非嵌入编码方式：左侧编码区；嵌入编码时编码进输入窗，此区不显示
      if (!this.embed && this.frame.preedit.length > 0) {
        Text(this.frame.preedit)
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
            WindCoreBridge.getInstance().selectCandidate(item.index);
          })
        }, (item: FlypyCandidateItem) => item.index.toString() + '_' + item.text + '_' + item.comment)
      }
      .justifyContent(FlexAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.paintColor(this.palette.candidateBg))
    .alignItems(VerticalAlign.Center)
  }
}

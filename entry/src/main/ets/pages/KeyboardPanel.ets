import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { inputMethod } from '@kit.IMEKit';
import { FlypyFrame, FlypyCandidateItem, WindCoreBridge } from '../inputmethod/WindCoreBridge';

const EMPTY_FRAME: FlypyFrame = {
  preedit: '',
  modeLabel: '',
  composing: false,
  hasCandidates: false,
  page: 1,
  totalPages: 1
};

/** 配色取自「淡然」皮肤 0_淡然.ini [color] 的日/夜成对值。 */
interface SkinColors {
  statusBg: string;
  candidateBg: string;
  keyRegionBg: string;
  footerBg: string;
  fg: string;
  hintFg: string;
  candidateFg: string;
  firstCandidateFg: string;
  preeditFg: string;
  shiftOnFg: string;
  gestureBar: string;
  bdb: Resource;
  bdbAx: Resource;
  gnb: Resource;
  gnbAx: Resource;
  kgb: Resource;
  hcb: Resource;
  tbDx: Resource;
  tbCaps: Resource;
  tbHs: Resource;
  tbHc: Resource;
  vtOpen: Resource;
  vtCn: Resource;
  vtEn: Resource;
  vtClip: Resource;
  vtUrf: Resource;
  vtDay: Resource;
  vtHide: Resource;
}

const DAY_SKIN: SkinColors = {
  statusBg: '#ECEFF8',
  candidateBg: '#E5EAF3',
  keyRegionBg: '#DCE0EB',
  footerBg: '#ECEFF8',
  fg: '#1B2927',
  hintFg: '#7B8987',
  candidateFg: '#666666',
  firstCandidateFg: '#D75642',
  preeditFg: '#7B8987',
  shiftOnFg: '#008080',
  gestureBar: '#B4BCC8',
  bdb: $r('app.media.bdb'),
  bdbAx: $r('app.media.bdb_ax'),
  gnb: $r('app.media.gnb'),
  gnbAx: $r('app.media.gnb_ax'),
  kgb: $r('app.media.kgb'),
  hcb: $r('app.media.hcb'),
  tbDx: $r('app.media.tb_dx'),
  tbCaps: $r('app.media.tb_caps'),
  tbHs: $r('app.media.tb_hs'),
  tbHc: $r('app.media.tb_hc'),
  vtOpen: $r('app.media.vt_open'),
  vtCn: $r('app.media.vt_cn'),
  vtEn: $r('app.media.vt_en'),
  vtClip: $r('app.media.vt_clip'),
  vtUrf: $r('app.media.vt_urf'),
  vtDay: $r('app.media.vt_day'),
  vtHide: $r('app.media.vt_hide')
};

const NIGHT_SKIN: SkinColors = {
  statusBg: '#0C101B',
  candidateBg: '#141925',
  keyRegionBg: '#1C202B',
  footerBg: '#0C101B',
  fg: '#FAFAFA',
  hintFg: '#BDBABE',
  candidateFg: '#aaaaaa',
  firstCandidateFg: '#FFB5B0',
  preeditFg: '#888888',
  shiftOnFg: '#0099FF',
  gestureBar: '#3A3D40',
  bdb: $r('app.media.bdb_ye'),
  bdbAx: $r('app.media.bdb_ax_ye'),
  gnb: $r('app.media.gnb_ye'),
  gnbAx: $r('app.media.gnb_ax_ye'),
  kgb: $r('app.media.kgb_ye'),
  hcb: $r('app.media.hcb_ye'),
  tbDx: $r('app.media.tb_dx_ye'),
  tbCaps: $r('app.media.tb_caps_ye'),
  tbHs: $r('app.media.tb_hs_ye'),
  tbHc: $r('app.media.tb_hc_ye'),
  vtOpen: $r('app.media.vt_open_ye'),
  vtCn: $r('app.media.vt_cn_ye'),
  vtEn: $r('app.media.vt_en_ye'),
  vtClip: $r('app.media.vt_clip_ye'),
  vtUrf: $r('app.media.vt_urf_ye'),
  vtDay: $r('app.media.vt_day_ye'),
  vtHide: $r('app.media.vt_hide_ye')
};

@Entry
@Component
struct KeyboardPanel {
  @StorageLink('flypy_frame') frame: FlypyFrame = EMPTY_FRAME;
  @StorageLink('flypy_candidates') candidates: FlypyCandidateItem[] = [];
  @StorageLink('flypy_chinese') chineseMode: boolean = true;
  @StorageProp('flypy_dark') @Watch('onDarkChange') dark: boolean = false;
  @StorageProp('flypy_is_phone') isPhone: boolean = false;
  @State private skin: SkinColors = DAY_SKIN;
  @State private shiftOn: boolean = false;
  @State private numeric: boolean = false;

  /** 字母键各占 10% 宽，功能键各占 14%，空格 44%。 */
  private readonly letterRows: string[][] = [
    ['q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p'],
    ['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l'],
    ['z', 'x', 'c', 'v', 'b', 'n', 'm']
  ];

  private readonly letterHints: string[][] = [
    ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0'],
    ['☑', '*', '/', ';', '!', '-', '#', '+', '@'],
    ['♀', '✂', '□', '▫', '_', '\\', ':']
  ];

  /** 数字键盘 5 列 × 4 行，按小胖数字层结构：主字符 / 右上角标。 */
  private readonly numRow1: string[] = ['+', '1', '2', '3', '↖'];
  private readonly numRow1Hints: string[] = ['@', '', '', '', '▣'];
  private readonly numRow2: string[] = ['-', '4', '5', '6', '='];
  private readonly numRow2Hints: string[] = ['%', '', '', '', ''];
  private readonly numRow3: string[] = ['*', '7', '8', '9', ''];
  private readonly numRow3Hints: string[] = ['#', '', '', '', ''];
  private readonly numRow4: string[] = ['/', ',', '0', '.', ''];
  private readonly numRow4Hints: string[] = [':', '¥', '$', '€', ''];

  private onDarkChange(): void {
    this.skin = this.dark ? NIGHT_SKIN : DAY_SKIN;
    console.warn(`[FlyPY] panel dark=${this.dark}`);
  }

  aboutToAppear(): void {
    // Ability 通常已写入 flypy_dark；此处兜底避免 setUiContent 独立上下文漏读系统色。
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

  private visibleChar(ch: string): string {
    if (this.chineseMode || this.shiftOn) {
      return ch.toUpperCase();
    }
    return ch;
  }

  private onChar(ch: string): void {
    const cp = ch.codePointAt(0);
    if (cp === undefined) {
      return;
    }
    const shifted = !this.chineseMode && this.shiftOn ? 1 : 0;
    console.warn(`[FlyPY] key ${ch} cp=${cp} shifted=${shifted}`);
    WindCoreBridge.getInstance().press(0, cp, shifted, 0);
    if (this.shiftOn) {
      this.shiftOn = false;
    }
  }

  private onSymbol(text: string): void {
    const cp = text.codePointAt(0);
    if (cp !== undefined) {
      WindCoreBridge.getInstance().press(0, cp, 0, 0);
    }
  }

  private topKeyLabel(ch: string, rowIdx: number, colIdx: number): string {
    return this.letterHints[rowIdx][colIdx];
  }

  /** 平板底栏左侧地球：轮换切换到下一个已启用输入法（当前输入法应用可调用 switchInputMethod）。 */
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

  /** 平板底栏右侧：结束输入会话以隐藏软键盘。 */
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

  /** 皮肤键帽 PNG 原始态铺满，不做圆角裁剪；缝隙由图片周围透明区提供。 */
  @Builder
  private keyCap(bg: Resource) {
    Image(bg)
      .width('100%')
      .height('100%')
      .objectFit(ImageFit.Fill)
  }

  @Builder
  private topIcon(icon: Resource, width: number) {
    Row() {
      Image(icon)
        .height(40)
        .width(width)
        .objectFit(ImageFit.Contain)
    }
    .width(width)
    .height(40)
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  private letterKey(ch: string, hint: string, colIdx: number) {
    Button() {
      Stack({ alignContent: Alignment.Center }) {
        this.keyCap(this.skin.bdb)
        Column() {
          Text(hint)
            .fontSize(10)
            .fontColor(this.skin.hintFg)
            .fontFamily('HarmonyOS Sans')
            .height(14)
          Text(this.visibleChar(ch))
            .fontSize(21)
            .fontColor(this.skin.fg)
            .fontFamily('HarmonyOS Sans')
            .fontWeight(FontWeight.Medium)
            .height(26)
        }
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      }
      .width('100%')
      .height('100%')
    }
    .padding(0)
    .backgroundColor(Color.Transparent)
    .layoutWeight(10)
    .height(54)
    .onClick(() => {
      this.onChar(ch);
    })
  }

  @Builder
  private numKey(main: string, hint: string, colIdx: number) {
    Button() {
      Stack({ alignContent: Alignment.Center }) {
        this.keyCap(this.skin.bdb)
        Stack({ alignContent: Alignment.Center }) {
          Text(main)
            .fontSize(24)
            .fontColor(this.skin.fg)
            .fontFamily('HarmonyOS Sans')
            .fontWeight(FontWeight.Medium)
        }
        .width('100%')
        .height('100%')
        if (hint.length > 0) {
          Stack({ alignContent: Alignment.TopEnd }) {
            Text(hint)
              .fontSize(12)
              .fontColor(this.skin.hintFg)
              .fontFamily('HarmonyOS Sans')
              .margin({ top: 6, right: 8 })
          }
          .width('100%')
          .height('100%')
        }
      }
      .width('100%')
      .height('100%')
    }
    .padding(0)
    .backgroundColor(Color.Transparent)
    .layoutWeight(20)
    .height(54)
    .onClick(() => {
      if (colIdx === 4) {
        this.numeric = false;
      } else {
        this.onSymbol(main);
      }
    })
  }

  build() {
    Column() {
      // 图标栏与候选栏共用同一行：无编码时显示图标，输入时原地切换为编码+序号+候选；不含品牌版本行
      Row() {
        if (this.frame.preedit.length > 0 || this.candidates.length > 0) {
          if (this.frame.preedit.length > 0) {
            Text(this.frame.preedit)
              .fontSize(14)
              .fontColor(this.skin.preeditFg)
              .margin({ left: 12, right: 6 })
          }
          Scroll() {
            Row() {
              ForEach(this.candidates, (item: FlypyCandidateItem, idx: number) => {
                Row() {
                  Text((idx + 1).toString())
                    .fontSize(12)
                    .fontColor(this.skin.hintFg)
                    .margin({ right: 4 })
                  Text(item.text)
                    .fontSize(18)
                    .fontColor(idx === 0 ? this.skin.firstCandidateFg : this.skin.candidateFg)
                  if (item.comment.length > 0) {
                    Text(item.comment)
                      .fontSize(13)
                      .fontColor(this.skin.hintFg)
                      .margin({ left: 4 })
                  }
                }
                .alignItems(VerticalAlign.Bottom)
                .padding({ left: 6, right: 12 })
                .onClick(() => {
                  this.shiftOn = false;
                  WindCoreBridge.getInstance().selectCandidate(item.index);
                })
              }, (item: FlypyCandidateItem) => item.index.toString() + '_' + item.text + '_' + item.comment)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .layoutWeight(1)
        } else {
          this.topIcon(this.skin.vtOpen, 44)
          Stack({ alignContent: Alignment.Center }) {
            Image(this.chineseMode ? this.skin.vtCn : this.skin.vtEn)
              .height(40)
              .width(52)
              .objectFit(ImageFit.Contain)
          }
          .width(52)
          .height(40)
          .onClick(() => {
            WindCoreBridge.getInstance().toggleChinese();
          })
          this.topIcon(this.skin.vtClip, 44)
          this.topIcon(this.skin.vtUrf, 44)
          this.topIcon(this.skin.vtDay, 44)
          Blank()
          this.topIcon(this.skin.vtHide, 44)
        }
      }
      .width('100%')
      .height(40)
      .backgroundColor(this.frame.preedit.length > 0 ? this.skin.candidateBg : this.skin.statusBg)

      // 键区：无行列缝隙，键帽图片按原始态铺满
      Column() {
        if (this.numeric) {
          // 数字键盘：5 列 × 4 行，每列 20%
          Row() {
            ForEach(this.numRow1, (main: string, colIdx: number) => {
              this.numKey(main, this.numRow1Hints[colIdx], colIdx)
            }, (main: string) => 'n1_' + main)
          }
          .width('100%')
          .height(54)

          Row() {
            ForEach(this.numRow2, (main: string, colIdx: number) => {
              this.numKey(main, this.numRow2Hints[colIdx], -1)
            }, (main: string) => 'n2_' + main)
          }
          .width('100%')
          .height(54)

          Row() {
            ForEach(this.numRow3, (main: string, colIdx: number) => {
              if (colIdx === 4) {
                Button() {
                  Stack({ alignContent: Alignment.Center }) {
                    this.keyCap(this.skin.gnb)
                    Image(this.skin.tbHs)
                      .width(28)
                      .height(28)
                      .objectFit(ImageFit.Contain)
                  }
                  .width('100%')
                  .height('100%')
                }
                .padding(0)
                .backgroundColor(Color.Transparent)
                .layoutWeight(20)
                .height(54)
                .onClick(() => {
                  WindCoreBridge.getInstance().press(2, 0, 0, 0);
                })
              } else {
                this.numKey(main, this.numRow3Hints[colIdx], -1)
              }
            }, (main: string) => 'n3_' + main)
          }
          .width('100%')
          .height(54)

          Row() {
            ForEach(this.numRow4, (main: string, colIdx: number) => {
              if (colIdx === 4) {
                Button() {
                  Stack({ alignContent: Alignment.Center }) {
                    this.keyCap(this.skin.hcb)
                    Image(this.skin.tbHc)
                      .width(28)
                      .height(28)
                      .objectFit(ImageFit.Contain)
                  }
                  .width('100%')
                  .height('100%')
                }
                .padding(0)
                .backgroundColor(Color.Transparent)
                .layoutWeight(20)
                .height(54)
                .onClick(() => {
                  WindCoreBridge.getInstance().press(3, 0, 0, 0);
                })
              } else {
                this.numKey(main, this.numRow4Hints[colIdx], -1)
              }
            }, (main: string) => 'n4_' + main)
          }
          .width('100%')
          .height(54)
        } else {
          // 字母第一行：10 × 10%
          Row() {
            ForEach(this.letterRows[0], (ch: string, colIdx: number) => {
              this.letterKey(ch, this.topKeyLabel(ch, 0, colIdx), colIdx)
            }, (ch: string) => 'r1_' + ch)
          }
          .width('100%')
          .height(54)

          // 字母第二行：左右各 5% 缩进 + 9 × 10%
          Row() {
            Row().layoutWeight(5)
            ForEach(this.letterRows[1], (ch: string, colIdx: number) => {
              this.letterKey(ch, this.topKeyLabel(ch, 1, colIdx), colIdx)
            }, (ch: string) => 'r2_' + ch)
            Row().layoutWeight(5)
          }
          .width('100%')
          .height(54)

          // 第三行：大写锁定 14% + 7 字母 × 10% + 退格 14%
          Row() {
            Button() {
              Stack({ alignContent: Alignment.Center }) {
                this.keyCap(this.skin.gnb)
                Image(this.shiftOn ? this.skin.tbCaps : this.skin.tbDx)
                  .width(28)
                  .height(28)
                  .objectFit(ImageFit.Contain)
              }
              .width('100%')
              .height('100%')
            }
            .padding(0)
            .backgroundColor(Color.Transparent)
            .layoutWeight(14)
            .height(54)
            .onClick(() => {
              this.shiftOn = !this.shiftOn;
            })
            ForEach(this.letterRows[2], (ch: string, colIdx: number) => {
              this.letterKey(ch, this.topKeyLabel(ch, 2, colIdx), colIdx)
            }, (ch: string) => 'r3_' + ch)
            Button() {
              Stack({ alignContent: Alignment.Center }) {
                this.keyCap(this.skin.gnb)
                Image(this.skin.tbHs)
                  .width(28)
                  .height(28)
                  .objectFit(ImageFit.Contain)
              }
              .width('100%')
              .height('100%')
            }
            .padding(0)
            .backgroundColor(Color.Transparent)
            .layoutWeight(14)
            .height(54)
            .onClick(() => {
              WindCoreBridge.getInstance().press(2, 0, 0, 0);
            })
          }
          .width('100%')
          .height(54)

          // 第四行：123 14% / 句号 14% / 空格 44% / 逗号 14% / 回车 14%
          Row() {
            Button() {
              Stack({ alignContent: Alignment.Center }) {
                this.keyCap(this.skin.gnb)
                Text('123')
                  .fontSize(18)
                  .fontColor(this.skin.fg)
                  .fontFamily('HarmonyOS Sans')
              }
              .width('100%')
              .height('100%')
            }
            .padding(0)
            .backgroundColor(Color.Transparent)
            .layoutWeight(14)
            .height(54)
            .onClick(() => {
              this.numeric = true;
            })
            Button() {
              Stack({ alignContent: Alignment.Center }) {
                this.keyCap(this.skin.gnb)
                Column() {
                  Text(this.chineseMode ? '?' : '=')
                    .fontSize(10)
                    .fontColor(this.skin.hintFg)
                    .height(14)
                  Text(this.chineseMode ? '。' : '.')
                    .fontSize(20)
                    .fontColor(this.skin.fg)
                    .fontFamily('HarmonyOS Sans')
                    .height(26)
                }
                .justifyContent(FlexAlign.Center)
              }
              .width('100%')
              .height('100%')
            }
            .padding(0)
            .backgroundColor(Color.Transparent)
            .layoutWeight(14)
            .height(54)
            .onClick(() => {
              this.onSymbol(this.chineseMode ? '。' : '.');
            })
            Button() {
              Stack({ alignContent: Alignment.Center }) {
                this.keyCap(this.skin.kgb)
                Stack({ alignContent: Alignment.TopEnd }) {
                  Text(this.chineseMode ? '中文' : 'En')
                    .fontSize(13)
                    .fontColor(this.skin.hintFg)
                    .fontFamily('HarmonyOS Sans')
                    .margin({ top: 6, right: 12 })
                }
                .width('100%')
                .height('100%')
              }
              .width('100%')
              .height('100%')
            }
            .padding(0)
            .backgroundColor(Color.Transparent)
            .layoutWeight(44)
            .height(54)
            .onClick(() => {
              WindCoreBridge.getInstance().press(1, 0, 0, 0);
            })
            Button() {
              Stack({ alignContent: Alignment.Center }) {
                this.keyCap(this.skin.gnb)
                Column() {
                  Text(this.chineseMode ? '=' : '?')
                    .fontSize(10)
                    .fontColor(this.skin.hintFg)
                    .height(14)
                  Text(this.chineseMode ? '，' : ',')
                    .fontSize(20)
                    .fontColor(this.skin.fg)
                    .fontFamily('HarmonyOS Sans')
                    .height(26)
                }
                .justifyContent(FlexAlign.Center)
              }
              .width('100%')
              .height('100%')
            }
            .padding(0)
            .backgroundColor(Color.Transparent)
            .layoutWeight(14)
            .height(54)
            .onClick(() => {
              this.onSymbol(this.chineseMode ? '，' : ',');
            })
            Button() {
              Stack({ alignContent: Alignment.Center }) {
                this.keyCap(this.skin.hcb)
                Image(this.skin.tbHc)
                  .width(28)
                  .height(28)
                  .objectFit(ImageFit.Contain)
              }
              .width('100%')
              .height('100%')
            }
            .padding(0)
            .backgroundColor(Color.Transparent)
            .layoutWeight(14)
            .height(54)
            .onClick(() => {
              WindCoreBridge.getInstance().press(3, 0, 0, 0);
            })
          }
          .width('100%')
          .height(54)
        }
      }
      .width('100%')
      .backgroundColor(this.skin.keyRegionBg)

      // 平板 / 2in1 底部功能栏 + 系统手势条留白：手机端隐藏（系统底栏已存在）
      if (!this.isPhone) {
        Column() {
          Row() {
            Text('🌐')
              .fontSize(22)
              .fontColor(this.skin.candidateFg)
              .margin({ left: 28 })
              .onClick(() => {
                this.switchIme();
              })
            Blank()
            Text('音形')
              .fontSize(13)
              .fontColor(this.skin.candidateFg)
              .margin({ right: 12 })
            Image(this.skin.vtHide)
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
                .backgroundColor(this.skin.gestureBar)
            }
            .justifyContent(FlexAlign.Center)
          }
          .width('100%')
          .height(18)
          .justifyContent(FlexAlign.Center)
        }
        .width('100%')
        .backgroundColor(this.skin.footerBg)
      }
    }
    .width('100%')
    .backgroundColor(this.skin.keyRegionBg)
  }
}

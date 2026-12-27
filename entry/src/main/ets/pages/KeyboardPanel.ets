import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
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
  brandFg: string;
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
  brandFg: '#9AA4B5',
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
  brandFg: '#777E8C',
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
  @State private skin: SkinColors = DAY_SKIN;
  @State private shiftOn: boolean = false;
  @State private numeric: boolean = false;

  private readonly isPhone: boolean = deviceInfo.deviceType === 'phone';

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

  private readonly numMainRows: string[][] = [
    ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0'],
    ['@', '#', '¥', '%', '&', '*', '(', ')', '_', '+']
  ];

  private readonly numThirdRow: string[] = ['-', '=', '/', ':', ';', '?', '!'];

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
    if (this.numeric) {
      return '';
    }
    return this.letterHints[rowIdx][colIdx];
  }

  /** 把皮肤键帽 PNG 铺满按键，圆角由容器裁剪。 */
  @Builder
  private keyCap(bg: Resource, radius: number = 24) {
    Stack({ alignContent: Alignment.Center }) {
      Image(bg)
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Fill)
    }
    .width('100%')
    .height(54)
    .borderRadius(radius)
    .clip(true)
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

  build() {
    Column() {
      // 顶部工具条：≡ / 中英 / 剪贴板 / 刷新 / 日夜 / 收起（淡然皮肤 vt_* 图标）
      Row() {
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
      .width('100%')
      .height(40)
      .backgroundColor(this.skin.statusBg)

      // 编码 / 候选条
      Row() {
        if (this.frame.preedit.length > 0) {
          Text(this.frame.preedit)
            .fontSize(14)
            .fontColor(this.skin.preeditFg)
            .margin({ left: 12, right: 6 })
        }
        Scroll() {
          Row() {
            ForEach(this.candidates, (item: FlypyCandidateItem, idx: number) => {
              Text(item.text)
                .fontSize(18)
                .fontColor(idx === 0 ? this.skin.firstCandidateFg : this.skin.candidateFg)
                .padding({ left: 12, right: 12 })
                .onClick(() => {
                  this.shiftOn = false;
                  WindCoreBridge.getInstance().selectCandidate(item.index);
                })
            }, (item: FlypyCandidateItem) => item.index.toString())
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .layoutWeight(1)
        if (this.candidates.length === 0) {
          Text('小鹤音形')
            .fontSize(13)
            .fontColor(this.skin.brandFg)
            .margin({ right: 12 })
        }
        Text('v0.1.4')
          .fontSize(9)
          .fontColor(this.skin.brandFg)
          .margin({ right: 8 })
      }
      .width('100%')
      .height(32)
      .backgroundColor(this.skin.candidateBg)

      // 主字母区 / 数字符号区
      Column() {
        ForEach(this.numeric ? this.numMainRows : this.letterRows.slice(0, 2), (row: string[], rowIdx: number) => {
          Row() {
            if (!this.numeric && rowIdx === 1) {
              Row().layoutWeight(0.45)
            }
            ForEach(row, (ch: string, colIdx: number) => {
              Button() {
                Stack({ alignContent: Alignment.Center }) {
                  this.keyCap(this.skin.bdb)
                  Column() {
                    Text(this.topKeyLabel(ch, rowIdx, colIdx))
                      .fontSize(10)
                      .fontColor(this.skin.hintFg)
                      .fontFamily('HarmonyOS Sans')
                      .height(14)
                    Text(this.numeric ? ch : this.visibleChar(ch))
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
              .borderRadius(24)
              .layoutWeight(1)
              .height(54)
              .margin({ left: 2, right: 2 })
              .onClick(() => {
                if (this.numeric) {
                  this.onSymbol(ch);
                } else {
                  this.onChar(ch);
                }
              })
            }, (ch: string) => rowIdx.toString() + '_' + ch)
            if (!this.numeric && rowIdx === 1) {
              Row().layoutWeight(0.45)
            }
          }
          .width('100%')
          .height(58)
        }, (_row: string[], idx: number) => idx.toString())

        // 第三行：Shift + 7 字母/符号 + 退格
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
          .borderRadius(24)
          .layoutWeight(1.45)
          .height(54)
          .margin({ left: 3, right: 3 })
          .onClick(() => {
            this.shiftOn = !this.shiftOn;
          })
          ForEach(this.numeric ? this.numThirdRow : this.letterRows[2], (ch: string, colIdx: number) => {
            Button() {
              Stack({ alignContent: Alignment.Center }) {
                this.keyCap(this.skin.bdb)
                Column() {
                  Text(this.numeric ? '' : this.letterHints[2][colIdx])
                    .fontSize(10)
                    .fontColor(this.skin.hintFg)
                    .fontFamily('HarmonyOS Sans')
                    .height(14)
                  Text(this.numeric ? ch : this.visibleChar(ch))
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
            .borderRadius(24)
            .layoutWeight(1)
            .height(54)
            .margin({ left: 2, right: 2 })
            .onClick(() => {
              if (this.numeric) {
                this.onSymbol(ch);
              } else {
                this.onChar(ch);
              }
            })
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
          .borderRadius(24)
          .layoutWeight(1.45)
          .height(54)
          .margin({ left: 3, right: 3 })
          .onClick(() => {
            WindCoreBridge.getInstance().press(2, 0, 0, 0);
          })
        }
        .width('100%')
        .height(58)

        // 第四行：123 / 句号 / 空格（音形） / 逗号 / 回车
        Row() {
          Button() {
            Stack({ alignContent: Alignment.Center }) {
              this.keyCap(this.skin.gnb)
              Text(this.numeric ? 'ABC' : '123')
                .fontSize(18)
                .fontColor(this.skin.fg)
                .fontFamily('HarmonyOS Sans')
            }
            .width('100%')
            .height('100%')
          }
          .padding(0)
          .backgroundColor(Color.Transparent)
          .borderRadius(24)
          .layoutWeight(1.45)
          .height(54)
          .margin({ left: 3, right: 3 })
          .onClick(() => {
            this.numeric = !this.numeric;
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
          .borderRadius(24)
          .layoutWeight(1.2)
          .height(54)
          .margin({ left: 2, right: 2 })
          .onClick(() => {
            this.onSymbol(this.chineseMode ? '。' : '.');
          })
          Button() {
            Stack({ alignContent: Alignment.Center }) {
              this.keyCap(this.skin.kgb)
              Row() {
                Blank()
                Text('音形')
                  .fontSize(13)
                  .fontColor(this.skin.hintFg)
                  .margin({ right: 16 })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
            }
            .width('100%')
            .height('100%')
          }
          .padding(0)
          .backgroundColor(Color.Transparent)
          .borderRadius(24)
          .layoutWeight(4.2)
          .height(54)
          .margin({ left: 2, right: 2 })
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
          .borderRadius(24)
          .layoutWeight(1.2)
          .height(54)
          .margin({ left: 2, right: 2 })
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
          .borderRadius(24)
          .layoutWeight(1.45)
          .height(54)
          .margin({ left: 3, right: 3 })
          .onClick(() => {
            WindCoreBridge.getInstance().press(3, 0, 0, 0);
          })
        }
        .width('100%')
        .height(58)
      }
      .width('100%')
      .backgroundColor(this.skin.keyRegionBg)

      // 底部功能栏 + 系统手势条安全留白：手机端隐藏（面板高度同步 372→314vp）
      if (!this.isPhone) {
        Column() {
          Row() {
            Text('🌐')
              .fontSize(22)
              .fontColor(this.skin.candidateFg)
              .margin({ left: 28 })
            Blank()
            Text('音形')
              .fontSize(13)
              .fontColor(this.skin.candidateFg)
              .margin({ right: 12 })
            Text('⚙')
              .fontSize(22)
              .fontColor(this.skin.candidateFg)
              .margin({ right: 28 })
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

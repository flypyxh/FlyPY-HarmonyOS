import { FlypyFrame, FlypyCandidateItem, WindCoreBridge } from '../inputmethod/WindCoreBridge';

const EMPTY_FRAME: FlypyFrame = {
  preedit: '',
  modeLabel: '',
  composing: false,
  hasCandidates: false,
  page: 1,
  totalPages: 1
};

const BG: string = '#E5EAF3';
const TOOL_BG: string = '#EAEEF6';
const KEY_BG: string = '#FFFFFF';
const FUNC_BG: string = '#D9DFEA';
const FG: string = '#151922';
const HINT_FG: string = '#8A94A6';
const BORDER: string = '#D3DAE6';

@Entry
@Component
struct KeyboardPanel {
  @StorageLink('flypy_frame') frame: FlypyFrame = EMPTY_FRAME;
  @StorageLink('flypy_candidates') candidates: FlypyCandidateItem[] = [];
  @StorageLink('flypy_chinese') chineseMode: boolean = true;
  @State private shiftOn: boolean = false;
  @State private numeric: boolean = false;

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

  build() {
    Column() {
      // 顶部工具条：菜单 / 中英标识 / 剪贴板 / 键盘 / 收起
      Row() {
        Text('≡')
          .fontSize(24)
          .fontColor('#4A5568')
          .width(44)
          .textAlign(TextAlign.Center)
        Text(this.chineseMode ? 'CH' : 'EN')
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .fontColor('#2D3748')
          .width(52)
          .textAlign(TextAlign.Center)
          .onClick(() => {
            WindCoreBridge.getInstance().toggleChinese();
          })
        Text('▤')
          .fontSize(20)
          .fontColor('#4A5568')
          .width(44)
          .textAlign(TextAlign.Center)
        Text('⌨')
          .fontSize(20)
          .fontColor('#4A5568')
          .width(44)
          .textAlign(TextAlign.Center)
        Blank()
        Text('⌄')
          .fontSize(24)
          .fontColor('#4A5568')
          .width(44)
          .textAlign(TextAlign.Center)
      }
      .width('100%')
      .height(40)
      .backgroundColor(TOOL_BG)

      // 编码 / 候选条
      Row() {
        if (this.frame.preedit.length > 0) {
          Text(this.frame.preedit)
            .fontSize(14)
            .fontColor('#5B6577')
            .margin({ left: 12, right: 6 })
        }
        Scroll() {
          Row() {
            ForEach(this.candidates, (item: FlypyCandidateItem) => {
              Text(item.text)
                .fontSize(18)
                .fontColor(FG)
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
            .fontColor('#9AA4B5')
            .margin({ right: 12 })
        }
        Text('v0.1.2')
          .fontSize(9)
          .fontColor('#AAB3C0')
          .margin({ right: 8 })
      }
      .width('100%')
      .height(32)
      .backgroundColor(BG)

      // 主字母区 / 数字符号区
      Column() {
        ForEach(this.numeric ? this.numMainRows : this.letterRows.slice(0, 2), (row: string[], rowIdx: number) => {
          Row() {
            if (!this.numeric && rowIdx === 1) {
              Row().layoutWeight(0.45)
            }
            ForEach(row, (ch: string, colIdx: number) => {
              Button() {
                Column() {
                  Text(this.topKeyLabel(ch, rowIdx, colIdx))
                    .fontSize(10)
                    .fontColor(HINT_FG)
                    .fontFamily('HarmonyOS Sans')
                    .height(14)
                  Text(this.numeric ? ch : this.visibleChar(ch))
                    .fontSize(21)
                    .fontColor(FG)
                    .fontFamily('HarmonyOS Sans')
                    .fontWeight(FontWeight.Medium)
                    .height(26)
                }
                .justifyContent(FlexAlign.Center)
                .alignItems(HorizontalAlign.Center)
              }
              .padding(0)
              .backgroundColor(KEY_BG)
              .border({ width: 0.5, color: BORDER })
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
            Text('⇧')
              .fontSize(22)
              .fontColor(this.shiftOn ? '#2563EB' : FG)
              .fontFamily('HarmonyOS Sans')
          }
          .padding(0)
          .backgroundColor(this.shiftOn ? '#C7D9FA' : FUNC_BG)
          .border({ width: 0.5, color: BORDER })
          .borderRadius(24)
          .layoutWeight(1.45)
          .height(54)
          .margin({ left: 3, right: 3 })
          .onClick(() => {
            this.shiftOn = !this.shiftOn;
          })
          ForEach(this.numeric ? this.numThirdRow : this.letterRows[2], (ch: string, colIdx: number) => {
            Button() {
              Column() {
                Text(this.numeric ? '' : this.letterHints[2][colIdx])
                  .fontSize(10)
                  .fontColor(HINT_FG)
                  .fontFamily('HarmonyOS Sans')
                  .height(14)
                Text(this.numeric ? ch : this.visibleChar(ch))
                  .fontSize(21)
                  .fontColor(FG)
                  .fontFamily('HarmonyOS Sans')
                  .fontWeight(FontWeight.Medium)
                  .height(26)
              }
              .justifyContent(FlexAlign.Center)
              .alignItems(HorizontalAlign.Center)
            }
            .padding(0)
            .backgroundColor(KEY_BG)
            .border({ width: 0.5, color: BORDER })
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
            Text('⌫')
              .fontSize(22)
              .fontColor(FG)
              .fontFamily('HarmonyOS Sans')
          }
          .padding(0)
          .backgroundColor(FUNC_BG)
          .border({ width: 0.5, color: BORDER })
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
            Text(this.numeric ? 'ABC' : '123')
              .fontSize(18)
              .fontColor(FG)
              .fontFamily('HarmonyOS Sans')
          }
          .padding(0)
          .backgroundColor(FUNC_BG)
          .border({ width: 0.5, color: BORDER })
          .borderRadius(24)
          .layoutWeight(1.45)
          .height(54)
          .margin({ left: 3, right: 3 })
          .onClick(() => {
            this.numeric = !this.numeric;
          })
          Button() {
            Column() {
              Text(this.chineseMode ? '?' : '=')
                .fontSize(10)
                .fontColor(HINT_FG)
                .height(14)
              Text(this.chineseMode ? '。' : '.')
                .fontSize(20)
                .fontColor(FG)
                .fontFamily('HarmonyOS Sans')
                .height(26)
            }
            .justifyContent(FlexAlign.Center)
          }
          .padding(0)
          .backgroundColor(FUNC_BG)
          .border({ width: 0.5, color: BORDER })
          .borderRadius(24)
          .layoutWeight(1.2)
          .height(54)
          .margin({ left: 2, right: 2 })
          .onClick(() => {
            this.onSymbol(this.chineseMode ? '。' : '.');
          })
          Button() {
            Row() {
              Blank()
              Text('音形')
                .fontSize(13)
                .fontColor(HINT_FG)
                .margin({ right: 16 })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }
          .padding(0)
          .backgroundColor(KEY_BG)
          .border({ width: 0.5, color: BORDER })
          .borderRadius(24)
          .layoutWeight(4.2)
          .height(54)
          .margin({ left: 2, right: 2 })
          .onClick(() => {
            WindCoreBridge.getInstance().press(1, 0, 0, 0);
          })
          Button() {
            Column() {
              Text(this.chineseMode ? '=' : '?')
                .fontSize(10)
                .fontColor(HINT_FG)
                .height(14)
              Text(this.chineseMode ? '，' : ',')
                .fontSize(20)
                .fontColor(FG)
                .fontFamily('HarmonyOS Sans')
                .height(26)
            }
            .justifyContent(FlexAlign.Center)
          }
          .padding(0)
          .backgroundColor(FUNC_BG)
          .border({ width: 0.5, color: BORDER })
          .borderRadius(24)
          .layoutWeight(1.2)
          .height(54)
          .margin({ left: 2, right: 2 })
          .onClick(() => {
            this.onSymbol(this.chineseMode ? '，' : ',');
          })
          Button() {
            Text('↵')
              .fontSize(24)
              .fontColor(FG)
              .fontFamily('HarmonyOS Sans')
          }
          .padding(0)
          .backgroundColor(FUNC_BG)
          .border({ width: 0.5, color: BORDER })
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
      .backgroundColor(BG)

      // 底部功能栏 + 系统手势条安全留白
      Column() {
        Row() {
          Text('🌐')
            .fontSize(22)
            .fontColor('#4A5568')
            .margin({ left: 28 })
          Blank()
          Text('音形')
            .fontSize(13)
            .fontColor('#4A5568')
            .margin({ right: 12 })
          Text('⚙')
            .fontSize(22)
            .fontColor('#4A5568')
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
              .backgroundColor('#B4BCC8')
          }
          .justifyContent(FlexAlign.Center)
        }
        .width('100%')
        .height(18)
        .justifyContent(FlexAlign.Center)
      }
      .width('100%')
      .backgroundColor('#EDEFF3')
    }
    .width('100%')
    .backgroundColor(BG)
  }
}

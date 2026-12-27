import { FlypyFrame, FlypyCandidateItem, WindCoreBridge } from '../inputmethod/WindCoreBridge';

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
  private readonly rows: string[][] = [
    ['q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p'],
    ['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l'],
    ['z', 'x', 'c', 'v', 'b', 'n', 'm']
  ];

  private onChar(ch: string): void {
    const cp = ch.codePointAt(0);
    if (cp !== undefined) {
      console.warn(`[FlyPY] key ${ch} cp=${cp}`);
      WindCoreBridge.getInstance().press(0, cp, 0, 0);
    }
  }

  build() {
    Column() {
      // 候选条：编码区 + 模式角标 + 候选列表
      Row() {
        Text(this.frame.modeLabel)
          .fontSize(14)
          .margin({ left: 8, right: 6 })
        Text(this.frame.preedit)
          .fontSize(16)
          .margin({ right: 10 })
        Scroll() {
          Row() {
            ForEach(this.candidates, (item: FlypyCandidateItem) => {
              Text(item.text)
                .fontSize(20)
                .padding({ left: 12, right: 12 })
                .onClick(() => {
                  WindCoreBridge.getInstance().selectCandidate(item.index);
                })
            }, (item: FlypyCandidateItem) => item.index.toString())
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .layoutWeight(1)
        Text('v0.1.1')
          .fontSize(10)
          .fontColor('#9CA3AF')
          .margin({ right: 6 })
      }
      .height(48)
      .width('100%')
      .backgroundColor('#F2F3F5')

      // 字母键区
      ForEach(this.rows, (row: string[], rowIdx: number) => {
        Row() {
          ForEach(row, (ch: string) => {
            Button() {
              Text(ch)
                .fontSize(22)
                .fontColor('#FFFFFF')
                .fontFamily('HarmonyOS Sans')
                .fontWeight(FontWeight.Medium)
                .textAlign(TextAlign.Center)
            }
            .padding(0)
            .backgroundColor('#2563EB')
            .layoutWeight(1)
            .height(48)
            .margin(2)
            .onClick(() => {
              this.onChar(ch);
            })
          }, (ch: string) => ch)
        }
        .width('100%')
        .margin({ top: rowIdx === 0 ? 8 : 2 })
      }, (_row: string[], idx: number) => idx.toString())

      // 功能键行
      Row() {
        Button('中/英')
          .layoutWeight(1)
          .height(44)
          .margin(2)
          .onClick(() => {
            WindCoreBridge.getInstance().runCommand('English');
          })
        Button('空格')
          .layoutWeight(2)
          .height(44)
          .margin(2)
          .onClick(() => {
            WindCoreBridge.getInstance().press(1, 0, 0, 0);
          })
        Button('退格')
          .layoutWeight(1)
          .height(44)
          .margin(2)
          .onClick(() => {
            WindCoreBridge.getInstance().press(2, 0, 0, 0);
          })
        Button('回车')
          .layoutWeight(1)
          .height(44)
          .margin(2)
          .onClick(() => {
            WindCoreBridge.getInstance().press(3, 0, 0, 0);
          })
      }
      .width('100%')
      .margin({ top: 2, bottom: 8 })
    }
    .width('100%')
    .backgroundColor('#E5E7EB')
  }
}

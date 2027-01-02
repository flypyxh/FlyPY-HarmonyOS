// 小鹤音形鸿蒙适配：试打区（对应清风「试一试」页，替换原 TestPadView）。
// 点输入框唤起小鹤键盘，即可直接测试编码、候选与功能键；不自动向真机注入文本。
import { NoteCard, SCard } from './SettingsChrome';
import { SettingsSymbols } from './SettingsSymbols';

@Component
export struct FlypyTrySection {
  @State private tryText: string = '';

  build() {
    Column({ space: 12 }) {
      SCard() {
        Column({ space: 8 }) {
          Row({ space: 8 }) {
            SymbolGlyph(SettingsSymbols.tryIt)
              .fontSize(20)
              .fontColor([$r('app.color.s_primary')])
            Text('试打一下')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.s_title'))
          }
          .width('100%')
          Text('点下方输入框唤起小鹤键盘，试试输入编码并选词；按功能键盘「⚙ 设置」可随时回到本页。')
            .fontSize(13)
            .fontColor($r('app.color.s_summary'))
            .width('100%')
          TextInput({ text: this.tryText, placeholder: '在这里试打小鹤音形…' })
            .onChange((v: string): void => {
              this.tryText = v;
            })
            .fontSize(16)
            .fontColor($r('app.color.s_title'))
            .backgroundColor($r('app.color.s_field_bg'))
            .width('100%')
        }
        .padding(16)
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      NoteCard({ text: '提示：输入「aofe」可试出「鳌」等编码；功能键盘提供简繁、全半、切分、暗库、皮肤等快捷开关。' })
    }
    .width('100%')
  }
}

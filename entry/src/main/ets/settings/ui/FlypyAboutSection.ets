// 小鹤音形鸿蒙适配：关于区块（版本、用户服务协议、帮助与反馈、平台功能说明）。
// 沿用小鹤原 pages/Index.ets 的 about_version / about_terms / about_help / about_pcnote 口径。
import { NoteCard, NavRow, SCard } from './SettingsChrome';
import { SettingsSession } from './SettingsSession';
import { SettingsSymbols } from './SettingsSymbols';

const TERMS_URL: string = 'https://github.com/flypyxh/WindInput/blob/main/TERMS.md';
const HELP_URL: string = 'https://flypy.cc/help';

@Component
export struct FlypyAboutSection {
  build() {
    Column({ space: 12 }) {
      SCard() {
        Column({ space: 4 }) {
          Text('小鹤音形 · 鸿蒙版')
            .fontSize(18)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.s_title'))
          Text('版本 ' + (SettingsSession.get().versionName.length > 0 ?
            SettingsSession.get().versionName : '0.1.4'))
            .fontSize(13)
            .fontColor($r('app.color.s_primary'))
        }
        .padding(16)
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      SCard() {
        Column() {
          NavRow({
            title: '用户服务协议',
            summary: '小鹤音形用户服务协议',
            icon: SettingsSymbols.privacy,
            onTap: (): void => SettingsSession.get().openUrl(TERMS_URL),
          })
          NavRow({
            title: '帮助与反馈',
            summary: '打开 flypy.cc 帮助页',
            icon: SettingsSymbols.website,
            onTap: (): void => SettingsSession.get().openUrl(HELP_URL),
          })
        }
      }
      NoteCard({ text: '平台功能说明：词库管理、按键绑定、WebDAV 同步、备份与统计为 PC 版功能；鸿蒙版暂不包含同步。' })
    }
    .width('100%')
  }
}

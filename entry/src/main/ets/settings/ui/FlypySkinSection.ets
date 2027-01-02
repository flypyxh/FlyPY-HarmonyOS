// 小鹤音形鸿蒙适配：双皮肤（淡然 / 小鹤）预览区块。
// 色值直接取自小鹤原有 pages/SkinPalette.ets，不改 SkinPalette 与 xh_*/danran 图片资源；
// 皮肤与日夜模式的实际开关在清单「主题与外观」页，改动在下次弹出小鹤键盘时生效。
import {
  DAY_PALETTE, NIGHT_PALETTE, XH_DAY_PALETTE, XH_NIGHT_PALETTE, PaletteDef
} from '../../pages/SkinPalette';
import { NoteCard, SCard, SmallTitle } from './SettingsChrome';
import { SettingItem } from '../SettingsManifest';
import { SettingsSession, SettingsState } from './SettingsSession';

/** 单个日/夜配色预览：候选栏 + 一行键帽的配色取自对应 PaletteDef */
@Component
struct SkinSwatch {
  label: string = '';
  palette: PaletteDef = DAY_PALETTE;
  selected: boolean = false;

  build() {
    Column({ space: 4 }) {
      Row() {
        Text(this.label)
          .fontSize(12)
          .fontColor(this.selected ? $r('app.color.s_primary') : $r('app.color.s_summary'))
        if (this.selected) {
          Text('当前')
            .fontSize(11)
            .fontColor($r('app.color.s_primary'))
            .margin({ left: 6 })
        }
      }
      .width('100%')

      Column({ space: 4 }) {
        Text('小鹤音形 · 候选')
          .fontSize(11)
          .fontColor(this.palette.candidateFirstFg.color)
          .padding({ left: 6, top: 3, bottom: 3 })
          .backgroundColor(this.palette.candidateBg.color.length > 0 ?
            this.palette.candidateBg.color : this.palette.gestureBar)
        Row({ space: 3 }) {
          ForEach(['x', 'h', 'z', 'f'], (k: string) => {
            Text(k)
              .fontSize(11)
              .fontColor(this.palette.slots.letter.fg.color)
              .backgroundColor(this.palette.layerBase.color.length > 0 ?
                this.palette.layerBase.color : this.palette.gestureBar)
              .borderRadius(4)
              .padding({ left: 7, right: 7, top: 2, bottom: 2 })
          }, (k: string): string => k)
        }
      }
      .padding(6)
      .width('100%')
      .borderRadius(8)
      .border({ width: this.selected ? 1.5 : 0.5,
        color: this.selected ? $r('app.color.s_primary') : $r('app.color.s_divider') })
    }
    .layoutWeight(1)
  }
}

@Component
export struct FlypySkinSection {
  @Consume('settings') st: SettingsState;

  /** 从清单当前值读配色皮肤与日夜模式，保持与上行控件同一数据源 */
  private choiceOf(key: string): string {
    const s = SettingsSession.get();
    for (let i = 0; i < s.manifest.items.length; i++) {
      const it: SettingItem = s.manifest.items[i];
      if (it.key === key) {
        return s.values.choice(it);
      }
    }
    return key === 'flypy_skin_id' ? 'danran' : 'auto';
  }

  /** ArkTS 的 build() 根节点前不能声明局部变量，统一走私有取值方法 */
  private isXh(): boolean {
    return this.choiceOf('flypy_skin_id') === 'xh';
  }

  private isDanran(): boolean {
    return this.choiceOf('flypy_skin_id') === 'danran';
  }

  private isDay(): boolean {
    return this.choiceOf('flypy_theme_mode') === 'day';
  }

  private isNight(): boolean {
    return this.choiceOf('flypy_theme_mode') === 'night';
  }

  private currentLabel(): string {
    const skinName: string = this.isXh() ? '小鹤' : '淡然';
    const mode: string = this.choiceOf('flypy_theme_mode');
    const themeName: string = mode === 'day' ? '日间' : (mode === 'night' ? '夜间' : '跟随系统');
    return skinName + ' · ' + themeName;
  }

  build() {
    Column({ space: 12 }) {
      SmallTitle({ text: '皮肤预览' })
      SCard() {
        Column({ space: 10 }) {
          // 读 st.version：清单开关改动后预览的「当前」标记跟着重算
          if (this.st.version >= 0) {
            Text('当前：' + this.currentLabel())
              .fontSize(13)
              .fontColor($r('app.color.s_summary'))
          }
          Row({ space: 10 }) {
            SkinSwatch({ label: '淡然 · 日', palette: DAY_PALETTE,
              selected: this.isDanran() && this.isDay() })
            SkinSwatch({ label: '淡然 · 夜', palette: NIGHT_PALETTE,
              selected: this.isDanran() && this.isNight() })
          }
          .width('100%')
          Row({ space: 10 }) {
            SkinSwatch({ label: '小鹤 · 日', palette: XH_DAY_PALETTE,
              selected: this.isXh() && this.isDay() })
            SkinSwatch({ label: '小鹤 · 夜', palette: XH_NIGHT_PALETTE,
              selected: this.isXh() && this.isNight() })
          }
          .width('100%')
        }
        .padding(16)
        .width('100%')
      }
      NoteCard({ text: '配色皮肤与日夜模式由上方清单项控制；每套皮肤自带日 / 夜两色，改动后下次弹出小鹤键盘生效。' })
    }
    .width('100%')
  }
}

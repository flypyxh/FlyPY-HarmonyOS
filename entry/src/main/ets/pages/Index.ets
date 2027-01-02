// 设置 App 首页（桌面图标进来）：Navigation 根是首页，各层设置页是 NavDestination（settings/ui/）。
// 小鹤适配版：保留清风 UI 骨架与分栏逻辑；小鹤 EntryAbility 不写 settingsDeepLink/settingsFocus，
// 因此去掉直达与窗口焦点联动，页面可见时读 preferences，离开时无需释放绑定。
import { common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { defaultPage, isLargeDeviceType, navWidth, splitLayout } from '../settings/SettingsLayout';
import { HomeScreen } from '../settings/ui/HomeScreen';
import { SettingsScreen } from '../settings/ui/SettingsScreen';
import { Route, SettingsNav } from '../settings/ui/SettingsNav';
import { SettingsSession, SettingsState } from '../settings/ui/SettingsSession';
import { registerBuiltinSlots } from '../settings/ui/SettingsSlotTable';
import { TitleBar, showToast } from '../settings/ui/SettingsChrome';

@Entry
@Component
struct Index {
  @Provide('settings') st: SettingsState = SettingsSession.get().state;
  @StorageLink('settingsSplit') split: boolean = false;
  @State navBarWidth: number = 300;
  private session: SettingsSession = SettingsSession.get();
  private largeDevice: boolean = isLargeDeviceType(deviceInfo.deviceType ?? '');

  /** 窗口宽变了：按 SettingsLayout 切分栏 / 单栏（大屏分栏，手机不分栏） */
  private onWidth(widthVp: number): void {
    this.navBarWidth = navWidth(widthVp);
    const s = splitLayout(this.largeDevice, widthVp);
    if (s === this.split) {
      if (s) {
        this.fillSplit();
      }
      return;
    }
    this.split = s;
    if (s) {
      this.fillSplit();
    } else {
      SettingsNav.leaveSplit();
    }
  }

  private fillSplit(): void {
    const id = defaultPage(this.session.manifest.pages);
    let title = id ?? '';
    for (const p of this.session.manifest.pages) {
      if (p.id === id) {
        title = p.title;
      }
    }
    SettingsNav.enterSplit(id, title);
  }

  aboutToAppear(): void {
    this.session.init(this.getUIContext().getHostContext() as common.UIAbilityContext);
    this.session.toast = (msg: string): void => showToast(this.getUIContext(), msg);
    registerBuiltinSlots();
  }

  onPageShow(): void {
    this.session.connect();
  }

  onPageHide(): void {
    this.session.release();
  }

  @Builder
  destination(name: string, param: Object) {
    SettingsScreen({ route: param as Route })
  }

  build() {
    Navigation(this.session.nav) {
      Column() {
        TitleBar({ title: '小鹤音形', showBack: false })
        Scroll() {
          Column({ space: 12 }) {
            HomeScreen()
            Blank().height(24)
          }
          .padding({ left: 12, right: 12, top: 4 })
          .width('100%')
        }
        .layoutWeight(1)
        .width('100%')
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.s_page_bg'))
    }
    .mode(this.split ? NavigationMode.Split : NavigationMode.Stack)
    .navBarWidth(this.navBarWidth)
    .minContentWidth(240)
    .onAreaChange((_old: Area, now: Area): void => this.onWidth(Number(now.width)))
    .hideTitleBar(true)
    .hideToolBar(true)
    .navDestination(this.destination)
    .backgroundColor($r('app.color.s_page_bg'))
  }
}

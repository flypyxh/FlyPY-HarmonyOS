import { common, Want, bundleManager } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { pasteboard, BusinessError } from '@kit.BasicServicesKit';
import { inputMethod } from '@kit.IMEKit';
import {
  SETTING_GROUPS, SETTING_ITEMS, SettingGroup, SettingItem, SettingOption
} from '../settings/settings_manifest';
import { SettingsStore } from '../settings/SettingsStore';

/** 小鹤音形设置页：与 PC wind-setting 分组术语对齐，能力对齐鸿蒙真实现状。
 *  状态真相源为 preferences（flypy_function_state/switches 与 flypy_clipboard/clipboard_items），
 *  与输入法扩展进程共享；AppStorage 不跨进程，故改动后提示「返回键盘生效」。 */
@Entry
@Component
struct Index {
  @State s2tOn: boolean = false;
  @State fullWidth: boolean = false;
  @State chinesePunct: boolean = true;
  @State splitOn: boolean = false;
  @State dualLookupOn: boolean = true;
  @State funcLevel: string = 'beginner';
  @State skinId: string = 'danran';
  @State themeMode: string = 'auto';
  @State floating: boolean = false;
  @State soundOn: boolean = false;
  @State vibrateOn: boolean = false;
  @State popOn: boolean = false;
  @State clipAutoOn: boolean = true;
  @State clipItems: string[] = [];
  @State versionName: string = '';
  @State pasteboardNote: string = '授权状态请在系统设置中核对';
  @State imeEnabled: boolean = false;
  @State imeCurrent: boolean = false;
  @State imeGuideNote: string = '';

  private store: SettingsStore = SettingsStore.getInstance();
  private static readonly IME_BUNDLE: string = 'cc.flypy.hime';

  aboutToAppear(): void {
    this.reload();
    this.refreshImeState();
    try {
      inputMethod.getSetting().on('imeChange', (prop: inputMethod.InputMethodProperty) => {
        this.imeCurrent = prop.name === Index.IME_BUNDLE;
        this.refreshImeState();
      });
    } catch (err) {
      console.error(`[FlyPY] settings subscribe imeChange failed: ${JSON.stringify(err)}`);
    }
  }

  aboutToDisappear(): void {
    try {
      inputMethod.getSetting().off('imeChange');
    } catch (err) {
      console.error(`[FlyPY] settings unsubscribe imeChange failed: ${JSON.stringify(err)}`);
    }
  }

  onPageShow(): void {
    this.refreshImeState();
  }

  private async reload(): Promise<void> {
    try {
      const ctx = getContext(this) as Context;
      await this.store.init(ctx);
      const st = await this.store.readSwitches();
      this.s2tOn = st['flypy_s2t_on'] === true;
      this.fullWidth = st['flypy_full_width'] === true;
      this.chinesePunct = st['flypy_chinese_punct'] === true;
      this.splitOn = st['flypy_split_on'] === true;
      this.dualLookupOn = st['flypy_dual_lookup_on'] === true;
      this.funcLevel = typeof st['flypy_func_level'] === 'string' ? st['flypy_func_level'] as string : 'beginner';
      this.skinId = typeof st['flypy_skin_id'] === 'string' ? st['flypy_skin_id'] as string : 'danran';
      this.themeMode = typeof st['flypy_theme_mode'] === 'string' ? st['flypy_theme_mode'] as string : 'auto';
      this.floating = st['flypy_floating'] === true;
      this.soundOn = st['flypy_sound_on'] === true;
      this.vibrateOn = st['flypy_vibrate_on'] === true;
      this.popOn = st['flypy_pop_on'] === true;
      this.clipAutoOn = st['flypy_clip_auto_on'] === true;
      this.clipItems = await this.store.readClipboard();
    } catch (err) {
      console.error(`[FlyPY] settings reload failed: ${JSON.stringify(err)}`);
    }
    try {
      const info = await bundleManager.getBundleInfoForSelf(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION |
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_REQUESTED_PERMISSION);
      this.versionName = info.versionName ?? '';
      const details = info.reqPermissionDetails ?? [];
      const states = info.permissionGrantStates ?? [];
      let found: boolean = false;
      let granted: boolean = false;
      for (let i = 0; i < details.length; i++) {
        if (details[i].name === 'ohos.permission.READ_PASTEBOARD') {
          found = true;
          granted = states[i] === 0;
        }
      }
      if (found) {
        this.pasteboardNote = granted
          ? '剪贴板权限：已允许（READ_PASTEBOARD）'
          : '剪贴板权限：未允许，请前往系统设置授权';
      } else {
        this.pasteboardNote = '未声明剪贴板权限，请前往系统设置核对';
      }
    } catch (err) {
      console.error(`[FlyPY] settings bundle info failed: ${JSON.stringify(err)}`);
    }
  }

  private boolOf(key: string): boolean {
    switch (key) {
      case 'flypy_s2t_on': return this.s2tOn;
      case 'flypy_full_width': return this.fullWidth;
      case 'flypy_chinese_punct': return this.chinesePunct;
      case 'flypy_split_on': return this.splitOn;
      case 'flypy_dual_lookup_on': return this.dualLookupOn;
      case 'flypy_floating': return this.floating;
      case 'flypy_sound_on': return this.soundOn;
      case 'flypy_vibrate_on': return this.vibrateOn;
      case 'flypy_pop_on': return this.popOn;
      default: return false;
    }
  }

  private strOf(key: string): string {
    switch (key) {
      case 'flypy_func_level': return this.funcLevel;
      case 'flypy_skin_id': return this.skinId;
      case 'flypy_theme_mode': return this.themeMode;
      default: return '';
    }
  }

  private applyState(key: string, val: boolean | string): void {
    const on: boolean = val === true;
    switch (key) {
      case 'flypy_s2t_on': this.s2tOn = on; break;
      case 'flypy_full_width': this.fullWidth = on; break;
      case 'flypy_chinese_punct': this.chinesePunct = on; break;
      case 'flypy_split_on': this.splitOn = on; break;
      case 'flypy_dual_lookup_on': this.dualLookupOn = on; break;
      case 'flypy_func_level': this.funcLevel = val as string; break;
      case 'flypy_skin_id': this.skinId = val as string; break;
      case 'flypy_theme_mode': this.themeMode = val as string; break;
      case 'flypy_floating': this.floating = on; break;
      case 'flypy_sound_on': this.soundOn = on; break;
      case 'flypy_vibrate_on': this.vibrateOn = on; break;
      case 'flypy_pop_on': this.popOn = on; break;
      default: break;
    }
  }

  private async setBool(key: string, on: boolean): Promise<void> {
    await this.store.writeSwitch(key, on);
    this.applyState(key, on);
    this.toast('已保存，返回键盘生效');
  }

  private async setStr(key: string, val: string): Promise<void> {
    await this.store.writeSwitch(key, val);
    this.applyState(key, val);
    this.toast('已保存，返回键盘生效');
  }

  private async setClipAuto(on: boolean): Promise<void> {
    await this.store.writeSwitch('flypy_clip_auto_on', on);
    this.clipAutoOn = on;
    this.toast('已保存，返回键盘生效');
  }

  private toast(msg: string): void {
    try {
      promptAction.showToast({ message: msg, duration: 1600 });
    } catch (err) {
      console.error(`[FlyPY] settings toast failed: ${JSON.stringify(err)}`);
    }
  }

  private async removeClipItem(idx: number): Promise<void> {
    if (idx < 0 || idx >= this.clipItems.length) {
      return;
    }
    const next: string[] = [];
    for (let i = 0; i < this.clipItems.length; i++) {
      if (i !== idx) {
        next.push(this.clipItems[i]);
      }
    }
    this.clipItems = next;
    await this.store.writeClipboard(next);
    this.toast('已删除');
  }

  private clearClipboard(): void {
    AlertDialog.show({
      title: '清空剪贴板历史',
      message: '将删除全部已收录的剪贴板条目，确定继续吗？',
      primaryButton: {
        value: '取消',
        action: () => {}
      },
      secondaryButton: {
        value: '清空',
        action: () => {
          this.clipItems = [];
          this.store.writeClipboard([]);
          this.toast('已清空');
        }
      }
    });
  }

  private copyClipItem(text: string): void {
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setDataSync(data);
      this.toast('已复制');
    } catch (err) {
      console.error(`[FlyPY] settings copy clipboard failed: ${JSON.stringify(err)}`);
      this.toast('复制失败');
    }
  }

  private openUri(uri: string): void {
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      const want: Want = { action: 'ohos.want.action.viewData', uri: uri };
      ctx.startAbility(want).then(() => {
        console.info(`[FlyPY] settings openUri ok: ${uri}`);
      }).catch((err: BusinessError) => {
        console.error(`[FlyPY] settings openUri failed: ${uri} code=${err.code}`);
        this.toast('打开失败');
      });
    } catch (err) {
      console.error(`[FlyPY] settings openUri threw: ${JSON.stringify(err)}`);
      this.toast('打开失败');
    }
  }

  private openSystemSettings(): void {
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      const want: Want = {
        bundleName: 'com.huawei.hmos.settings',
        abilityName: 'com.huawei.hmos.settings.MainAbility',
        uri: 'application_info_entry',
        parameters: { pushParams: 'cc.flypy.hime' }
      };
      ctx.startAbility(want).then(() => {
        console.info('[FlyPY] settings openSystemSettings ok');
      }).catch((err: BusinessError) => {
        console.error(`[FlyPY] settings openSystemSettings failed code=${err.code}`);
        this.toast('跳转系统设置失败');
      });
    } catch (err) {
      console.error(`[FlyPY] settings openSystemSettings threw: ${JSON.stringify(err)}`);
      this.toast('跳转系统设置失败');
    }
  }

  /** 实时检测「已启用」「当前输入法」两步状态，决定新装引导是否显示 */
  private async refreshImeState(): Promise<void> {
    try {
      const enabled: Array<inputMethod.InputMethodProperty> =
        await inputMethod.getSetting().getInputMethods(true);
      this.imeEnabled = enabled.some((p: inputMethod.InputMethodProperty) =>
        p.name === Index.IME_BUNDLE);
    } catch (err) {
      console.error(`[FlyPY] settings getInputMethods failed: ${JSON.stringify(err)}`);
    }
    try {
      const cur: inputMethod.InputMethodProperty = inputMethod.getCurrentInputMethod();
      this.imeCurrent = cur !== undefined && cur.name === Index.IME_BUNDLE;
    } catch (err) {
      console.error(`[FlyPY] settings getCurrentInputMethod failed: ${JSON.stringify(err)}`);
    }
    if (!this.imeEnabled) {
      this.imeGuideNote = '第 1 步：在系统「输入法」中启用小鹤音形';
    } else if (!this.imeCurrent) {
      this.imeGuideNote = '第 2 步：将当前输入法切换为小鹤音形';
    } else {
      this.imeGuideNote = '小鹤音形已启用并处于当前输入法';
    }
    console.info(`[FlyPY] settings imeState enabled=${this.imeEnabled} current=${this.imeCurrent}`);
  }

  /** 引导第 1 步：拉起系统输入法设置页（优先由输入法框架返回 Ability，失败回退固定 uri） */
  private openImeConfigPage(): void {
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      const elem = inputMethod.getSystemInputMethodConfigAbility();
      const want: Want = {
        bundleName: elem.bundleName,
        moduleName: elem.moduleName,
        abilityName: elem.abilityName
      };
      ctx.startAbility(want).then(() => {
        console.info('[FlyPY] settings openImeConfigPage ok');
      }).catch((err: BusinessError) => {
        console.error(`[FlyPY] settings openImeConfigPage failed code=${err.code}`);
        this.openImeConfigFallback();
      });
    } catch (err) {
      console.error(`[FlyPY] settings openImeConfigPage threw: ${JSON.stringify(err)}`);
      this.openImeConfigFallback();
    }
  }

  private openImeConfigFallback(): void {
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      const want: Want = {
        bundleName: 'com.huawei.hmos.settings',
        abilityName: 'com.huawei.hmos.settings.MainAbility',
        uri: 'set_input'
      };
      ctx.startAbility(want).then(() => {
        console.info('[FlyPY] settings openImeConfigFallback ok');
      }).catch((err: BusinessError) => {
        console.error(`[FlyPY] settings openImeConfigFallback failed code=${err.code}`);
        this.toast('请到系统设置 > 输入法中启用');
      });
    } catch (err) {
      console.error(`[FlyPY] settings openImeConfigFallback threw: ${JSON.stringify(err)}`);
      this.toast('请到系统设置 > 输入法中启用');
    }
  }

  /** 引导第 2 步：拉起系统输入法选择弹窗；失败时回退到系统输入法设置页 */
  private showImePicker(): void {
    try {
      inputMethod.getSetting().displayOptionalInputMethod().then(() => {
        console.info('[FlyPY] settings showImePicker ok');
        this.refreshImeState();
      }).catch((err: BusinessError) => {
        console.error(`[FlyPY] settings showImePicker failed code=${err.code}`);
        this.openImeConfigPage();
      });
    } catch (err) {
      console.error(`[FlyPY] settings showImePicker threw: ${JSON.stringify(err)}`);
      this.openImeConfigPage();
    }
  }

  build() {
    Column() {
      Row() {
        Text('小鹤音形 · 设置')
          .fontSize(22)
          .fontWeight(FontWeight.Medium)
          .fontColor('#1F2329')
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 20, bottom: 12 })
      .backgroundColor('#F5F7FA')

      Scroll() {
        Column() {
          if (!this.imeEnabled || !this.imeCurrent) {
            Column() {
              Text('新装引导 · 2 步启用小鹤音形')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor('#1F2329')
              Text(this.imeGuideNote)
                .fontSize(11)
                .fontColor('#8A94A6')
                .margin({ top: 3, bottom: 10 })

              Row() {
                Text(this.imeEnabled ? '✓ 1. 已启用小鹤音形' : '1. 在系统输入法中启用小鹤音形')
                  .fontSize(13)
                  .fontColor(this.imeEnabled ? '#0A59F7' : '#1F2329')
                  .layoutWeight(1)
                if (!this.imeEnabled) {
                  Button('去启用')
                    .fontSize(12)
                    .height(30)
                    .padding({ left: 12, right: 12 })
                    .backgroundColor('#0A59F7')
                    .fontColor('#FFFFFF')
                    .onClick(() => {
                      this.openImeConfigPage();
                    })
                }
              }
              .width('100%')
              .padding({ top: 8, bottom: 8 })
              .justifyContent(FlexAlign.SpaceBetween)
              .border({ width: { bottom: 0.5 }, color: '#EDF0F4' })

              Row() {
                Text(this.imeCurrent ? '✓ 2. 已切换为小鹤音形' : '2. 切换当前输入法为小鹤音形')
                  .fontSize(13)
                  .fontColor(this.imeCurrent ? '#0A59F7' : '#1F2329')
                  .layoutWeight(1)
                if (!this.imeCurrent) {
                  Button('去切换')
                    .fontSize(12)
                    .height(30)
                    .padding({ left: 12, right: 12 })
                    .backgroundColor(this.imeEnabled ? '#0A59F7' : '#C9D2E0')
                    .fontColor('#FFFFFF')
                    .enabled(this.imeEnabled)
                    .onClick(() => {
                      this.showImePicker();
                    })
                }
              }
              .width('100%')
              .padding({ top: 8, bottom: 2 })
              .justifyContent(FlexAlign.SpaceBetween)
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 14, bottom: 12 })
            .backgroundColor('#FFFFFF')
            .borderRadius(12)
            .margin({ bottom: 12 })
            .alignItems(HorizontalAlign.Start)
          }

          ForEach(SETTING_GROUPS, (g: SettingGroup) => {
            Column() {
              Text(g.label)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor('#1F2329')
                .margin({ bottom: 2 })
              Text(g.hint)
                .fontSize(12)
                .fontColor('#8A94A6')
                .margin({ bottom: 10 })

              ForEach(SETTING_ITEMS.filter((it: SettingItem) => it.group === g.key),
                (item: SettingItem) => {
                  Column() {
                    Row() {
                      Column() {
                        Text(item.label)
                          .fontSize(14)
                          .fontColor('#1F2329')
                        // info / pcnote 项在下方以深色正文单独渲染 hint，避免重复显示
                        if (item.kind !== 'info' && item.kind !== 'pcnote') {
                          Text(item.hint)
                            .fontSize(11)
                            .fontColor('#8A94A6')
                            .margin({ top: 3 })
                            .maxLines(2)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                        }
                      }
                      .layoutWeight(1)
                      .alignItems(HorizontalAlign.Start)

                      if (item.control === 'toggle') {
                        Toggle({ type: ToggleType.Switch, isOn: this.boolOf(item.key) })
                          .onChange((on: boolean) => {
                            this.setBool(item.key, on);
                          })
                      }
                    }
                    .width('100%')
                    .padding({ top: 10, bottom: 10 })
                    .justifyContent(FlexAlign.SpaceBetween)

                    if (item.control === 'radio') {
                      Row() {
                        ForEach(item.options, (opt: SettingOption) => {
                          Button(opt.label)
                            .fontSize(12)
                            .height(30)
                            .padding({ left: 12, right: 12 })
                            .backgroundColor(this.strOf(item.key) === opt.value ? '#0A59F7' : '#E5E9F0')
                            .fontColor(this.strOf(item.key) === opt.value ? '#FFFFFF' : '#1F2329')
                            .onClick(() => {
                              this.setStr(item.key, opt.value);
                            })
                        }, (opt: SettingOption) => opt.value)
                      }
                      .width('100%')
                      .padding({ bottom: 10 })
                      .justifyContent(FlexAlign.Start)
                    }

                    if (item.kind === 'clipAuto') {
                      Row() {
                        Text(this.clipAutoOn ? '已开启' : '已关闭')
                          .fontSize(12)
                          .fontColor('#0A59F7')
                        Toggle({ type: ToggleType.Switch, isOn: this.clipAutoOn })
                          .onChange((on: boolean) => {
                            this.setClipAuto(on);
                          })
                      }
                      .width('100%')
                      .padding({ top: 10, bottom: 10 })
                      .justifyContent(FlexAlign.SpaceBetween)
                    }

                    if (item.kind === 'clipboard') {
                      Column() {
                        Row() {
                          Text(`共 ${this.clipItems.length} 条`)
                            .fontSize(12)
                            .fontColor('#8A94A6')
                          Blank()
                          Button('清空')
                            .fontSize(12)
                            .height(28)
                            .backgroundColor('#F0F2F5')
                            .fontColor('#D93025')
                            .onClick(() => {
                              this.clearClipboard();
                            })
                        }
                        .width('100%')
                        .padding({ bottom: 6 })
                        ForEach(this.clipItems, (text: string, idx: number) => {
                          Row() {
                            Text(text)
                              .fontSize(13)
                              .fontColor('#1F2329')
                              .maxLines(1)
                              .textOverflow({ overflow: TextOverflow.Ellipsis })
                              .layoutWeight(1)
                              .onClick(() => {
                                this.copyClipItem(text);
                              })
                            Button('删')
                              .fontSize(11)
                              .height(26)
                              .padding({ left: 8, right: 8 })
                              .backgroundColor('#F0F2F5')
                              .fontColor('#8A94A6')
                              .onClick(() => {
                                this.removeClipItem(idx);
                              })
                          }
                          .width('100%')
                          .padding({ top: 6, bottom: 6 })
                          .border({ width: { bottom: 0.5 }, color: '#E5E9F0' })
                        }, (text: string, idx: number) => idx.toString())
                      }
                      .width('100%')
                      .padding({ bottom: 8 })
                    }

                    if (item.kind === 'permission') {
                      Column() {
                        Text(this.pasteboardNote)
                          .fontSize(11)
                          .fontColor('#8A94A6')
                          .margin({ bottom: 8 })
                        Button('前往系统设置 · 权限与隐私访问记录')
                          .fontSize(12)
                          .height(30)
                          .backgroundColor('#E5E9F0')
                          .fontColor('#1F2329')
                          .onClick(() => {
                            this.openSystemSettings();
                          })
                      }
                      .width('100%')
                      .padding({ bottom: 10 })
                      .alignItems(HorizontalAlign.Start)
                    }

                    if (item.kind === 'version') {
                      Text(this.versionName.length > 0 ? this.versionName : '0.1.4')
                        .fontSize(13)
                        .fontColor('#0A59F7')
                        .margin({ bottom: 10 })
                    }

                    if (item.kind === 'link') {
                      Button(item.label)
                        .fontSize(12)
                        .height(30)
                        .backgroundColor('#E5E9F0')
                        .fontColor('#0A59F7')
                        .margin({ bottom: 10 })
                        .onClick(() => {
                          this.openUri(item.uri);
                        })
                    }

                    if (item.kind === 'info' || item.kind === 'pcnote') {
                      Text(item.hint)
                        .fontSize(11)
                        .fontColor('#5C6675')
                        .lineHeight(18)
                        .margin({ top: 4, bottom: 8 })
                    }
                  }
                  .width('100%')
                  .padding({ left: 14, right: 14 })
                  .border({ width: { bottom: 0.5 }, color: '#EDF0F4' })
                }, (item: SettingItem) => item.key)
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 14, bottom: 8 })
            .backgroundColor('#FFFFFF')
            .borderRadius(12)
            .margin({ bottom: 12 })
            .alignItems(HorizontalAlign.Start)
          }, (g: SettingGroup) => g.key)
          Text('小鹤音形 · 鸿蒙版')
            .fontSize(11)
            .fontColor('#8A94A6')
            .margin({ bottom: 24 })
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 12 })
      }
      .width('100%')
      .layoutWeight(1)
      .scrollable(ScrollDirection.Vertical)
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F5F7FA')
  }
}

// 小鹤音形鸿蒙适配：剪贴板历史与权限说明区块（原 pages/Index.ets 的 clip_items / clip_permission）。
// 用清风 SCard / NoteCard 控件重画，读写仍走 FlypyPrefs 的 flypy_clipboard/clipboard_items，
// 与输入法扩展进程共享；自动收录开关在清单的「剪贴板与隐私」页。
import { common, bundleManager, Want } from '@kit.AbilityKit';
import { pasteboard, BusinessError } from '@kit.BasicServicesKit';
import { FlypyPrefs } from '../FlypyPrefs';
import { NoteCard, SCard, SmallTitle, showConfirmDialog, showToast } from './SettingsChrome';
import { SettingsSession } from './SettingsSession';
import { SettingsSymbols } from './SettingsSymbols';

@Component
export struct FlypyClipboardSection {
  @State private items: string[] = [];
  @State private permissionNote: string = '授权状态请在系统设置中核对';

  aboutToAppear(): void {
    this.reload();
  }

  private async reload(): Promise<void> {
    this.items = await FlypyPrefs.getInstance().readClipboard();
    try {
      const info = await bundleManager.getBundleInfoForSelf(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION |
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_REQUESTED_PERMISSION);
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
        this.permissionNote = granted
          ? '剪贴板权限：已允许（READ_PASTEBOARD）'
          : '剪贴板权限：未允许，请前往系统设置授权';
      } else {
        this.permissionNote = '未声明剪贴板权限，请前往系统设置核对';
      }
    } catch (e) {
      this.permissionNote = '授权状态请在系统设置中核对';
    }
  }

  private copyItem(text: string): void {
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setDataSync(data);
      showToast(this.getUIContext(), '已复制');
    } catch (e) {
      showToast(this.getUIContext(), '复制失败');
    }
  }

  private removeItem(idx: number): void {
    if (idx < 0 || idx >= this.items.length) {
      return;
    }
    const next: string[] = [];
    for (let i = 0; i < this.items.length; i++) {
      if (i !== idx) {
        next.push(this.items[i]);
      }
    }
    this.items = next;
    FlypyPrefs.getInstance().writeClipboard(next).catch((): void => {
      showToast(this.getUIContext(), '删除失败');
    });
    showToast(this.getUIContext(), '已删除');
  }

  private clearAll(): void {
    showConfirmDialog(this.getUIContext(), '清空剪贴板历史',
      '将删除全部已收录的剪贴板条目，确定继续吗？', '清空', (): void => {
        this.items = [];
        FlypyPrefs.getInstance().writeClipboard([]).catch((): void => {
          showToast(this.getUIContext(), '清空失败');
        });
        showToast(this.getUIContext(), '已清空');
      });
  }

  /** 跳转系统设置「权限与隐私访问记录」 */
  private openPrivacySettings(): void {
    const ctx: common.UIAbilityContext | null = SettingsSession.get().ctx;
    if (ctx === null) {
      return;
    }
    const want: Want = {
      bundleName: 'com.huawei.hmos.settings',
      abilityName: 'com.huawei.hmos.settings.MainAbility',
      uri: 'application_info_entry',
      parameters: { pushParams: 'cc.flypy.hime' }
    };
    ctx.startAbility(want).catch((e: BusinessError): void => {
      SettingsSession.get().toast('跳转系统设置失败：' + e.message);
    });
  }

  build() {
    Column({ space: 12 }) {
      SmallTitle({ text: '剪贴板历史' })
      SCard() {
        Column() {
          Row() {
            Text('共 ' + this.items.length + ' 条，最多保留 20 条')
              .fontSize(13)
              .fontColor($r('app.color.s_summary'))
            Blank()
            if (this.items.length > 0) {
              Button('清空')
                .fontSize(12)
                .height(28)
                .backgroundColor($r('app.color.s_chip_bg'))
                .fontColor($r('app.color.s_error'))
                .onClick((): void => this.clearAll())
            }
          }
          .width('100%')
          .padding({ bottom: 6 })

          if (this.items.length === 0) {
            Text('暂无历史条目')
              .fontSize(13)
              .fontColor($r('app.color.s_summary'))
              .padding({ top: 10, bottom: 10 })
          }
          ForEach(this.items, (text: string, idx: number) => {
            Row() {
              Text(text)
                .fontSize(14)
                .fontColor($r('app.color.s_title'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
                .onClick((): void => this.copyItem(text))
              Button('删')
                .fontSize(11)
                .height(26)
                .padding({ left: 8, right: 8 })
                .margin({ left: 8 })
                .backgroundColor($r('app.color.s_chip_bg'))
                .fontColor($r('app.color.s_summary'))
                .onClick((): void => this.removeItem(idx))
            }
            .width('100%')
            .padding({ top: 8, bottom: 8 })
            .border({ width: { bottom: 0.5 }, color: $r('app.color.s_divider') })
          }, (text: string, idx: number): string => idx.toString() + '|' + text)
        }
        .padding(16)
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      NoteCard({ text: this.permissionNote + '。读取系统剪贴板需「始终允许」授权，可在系统设置中查看隐私访问记录。' })
      SCard() {
        Column() {
          Text('剪贴板权限与隐私记录')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.s_title'))
          Row() {
            SymbolGlyph(SettingsSymbols.privacy)
              .fontSize(18)
              .fontColor([$r('app.color.s_title')])
              .margin({ right: 8 })
            Text('前往系统设置 · 权限与隐私访问记录')
              .fontSize(13)
              .fontColor($r('app.color.s_primary'))
          }
          .padding({ top: 10 })
          .onClick((): void => this.openPrivacySettings())
        }
        .padding(16)
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
    }
    .width('100%')
  }
}

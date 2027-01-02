// 小鹤音形鸿蒙适配：高级区块（IPC 连接诊断、立即同步设置、恢复默认）。
// 用第一步建立的 CommonEvent IPC 通道直查输入法进程状态与核心配置快照，
// 为第二步 WebDAV 同步页提供现成的连接诊断入口。
import { FlypyRpcClient } from '../../ipc/FlypyRpcClient';
import { M_SYNC_SETTINGS } from '../../ipc/FlypyRpcMethods';
import { NoteCard, SCard, showConfirmDialog } from './SettingsChrome';
import { SettingsSession } from './SettingsSession';
import { SettingsSymbols } from './SettingsSymbols';

@Component
export struct FlypyAdvancedSection {
  @State private statusText: string = '检测中…';
  @State private snapshotText: string = '';

  aboutToAppear(): void {
    this.refresh();
  }

  private async refresh(): Promise<void> {
    const client = FlypyRpcClient.get();
    try {
      const st = await client.ping();
      this.statusText = '已连接 · 进程 ' + st.pid + ' · 核心' + (st.coreReady ? '就绪' : '准备中') +
        ' · 已处理 ' + st.handled + ' 次';
    } catch (e) {
      this.statusText = '未连接：' + (e as Error).message;
      this.snapshotText = '';
      return;
    }
    try {
      const raw = await client.call('core.configSnapshot', '[]');
      const text = JSON.parse(raw) as string;
      this.snapshotText = text.length > 260 ? text.slice(0, 260) + '…' : text;
    } catch (e) {
      this.snapshotText = '读取核心快照失败：' + (e as Error).message;
    }
  }

  private async syncNow(): Promise<void> {
    const s = SettingsSession.get();
    try {
      await FlypyRpcClient.get().call(M_SYNC_SETTINGS, '{}');
      s.toast('已同步设置到输入法');
      this.refresh();
    } catch (e) {
      s.toast('输入法未连接，下次弹出键盘时自动同步');
    }
  }

  private confirmReset(): void {
    const s = SettingsSession.get();
    showConfirmDialog(this.getUIContext(), '恢复默认设置', '将所有设置项恢复为默认值？', '恢复', (): void => {
      s.values.reset(s.manifest.items);
      s.bump();
      this.syncNow();
    });
  }

  build() {
    Column({ space: 12 }) {
      SCard() {
        Column({ space: 8 }) {
          Text('输入法连接状态')
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.s_title'))
            .width('100%')
          Text(this.statusText)
            .fontSize(13)
            .fontColor($r('app.color.s_summary'))
            .width('100%')
          if (this.snapshotText.length > 0) {
            Text('核心配置快照：' + this.snapshotText)
              .fontSize(12)
              .fontColor($r('app.color.s_small_title'))
              .width('100%')
          }
          Row({ space: 8 }) {
            Button('重新检测')
              .fontSize(13)
              .onClick((): void => { this.refresh(); })
            Button('立即同步设置')
              .fontSize(13)
              .onClick((): void => { this.syncNow(); })
          }
          .width('100%')
        }
        .padding(16)
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      SCard() {
        Row() {
          SymbolGlyph(SettingsSymbols.reset)
            .fontSize(22)
            .fontColor([$r('app.color.s_primary')])
          Column({ space: 2 }) {
            Text('恢复默认设置')
              .fontSize(16)
              .fontColor($r('app.color.s_title'))
            Text('把全部偏好写回出厂值')
              .fontSize(13)
              .fontColor($r('app.color.s_summary'))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .padding(16)
        .width('100%')
        .onClick((): void => this.confirmReset())
      }
      NoteCard({ text: 'WebDAV 同步与设备互联将在后续版本接入；当前 IPC 通道已用于设置即时同步与连接诊断。' })
    }
    .width('100%')
  }
}

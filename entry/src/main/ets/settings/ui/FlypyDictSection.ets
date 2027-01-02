// 小鹤音形鸿蒙适配：词库整页（用户词条 / 导入导出 / 附加词库 / 系统统计）。
// 直接复用小鹤核心 wind-mobile 的 dict.* 同一份实现，经第一步 IPC 通道的
// core.runCommand 白名单（Dict: 前缀）调用输入法进程，不在设置 App 内另写词库逻辑。
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { FlypyRpcClient } from '../../ipc/FlypyRpcClient';
import { CORE_PREFIX } from '../../ipc/FlypyRpcMethods';
import { SCard, SmallTitle, showConfirmDialog } from './SettingsChrome';
import { SettingsSession, errText } from './SettingsSession';
import { SettingsSymbols } from './SettingsSymbols';

const PAGE_SIZE: number = 50;
const MAX_IMPORT_BYTES: number = 1024 * 1024;
const STATS_TIMEOUT_MS: number = 60000;

class WordRow {
  code: string = '';
  text: string = '';
  weight: number = 0;
}

class SchemaDictRow {
  id: string = '';
  label: string = '';
  description: string = '';
  enabled: boolean = false;
}

@Component
export struct FlypyDictSection {
  @State private total: number = 0;
  @State private words: WordRow[] = [];
  @State private query: string = '';
  @State private newCode: string = '';
  @State private newText: string = '';
  @State private schemaDicts: SchemaDictRow[] = [];
  @State private statsText: string = '';
  @State private infoText: string = '正在连接输入法核心…';
  @State private busy: boolean = false;

  aboutToAppear(): void {
    this.reload();
  }

  /** 调输入法进程的 Dict:<op> <json> 命令，返回核心 JSON 对象 */
  private async callCore(cmd: string, timeoutMs: number = 12000): Promise<Record<string, Object>> {
    const raw: string = await FlypyRpcClient.get().callWithTimeout(
      CORE_PREFIX + 'runCommand', JSON.stringify([cmd]), timeoutMs);
    return JSON.parse(raw) as Record<string, Object>;
  }

  private fail(msg: string): void {
    SettingsSession.get().toast(msg);
    this.infoText = msg;
  }

  private parseWords(v: Object): WordRow[] {
    const rows: WordRow[] = [];
    if (!Array.isArray(v)) {
      return rows;
    }
    const arr = v as Object[];
    for (let i = 0; i < arr.length; i++) {
      const it = arr[i] as Record<string, Object>;
      const w = new WordRow();
      w.code = String(it['code'] ?? '');
      w.text = String(it['text'] ?? '');
      w.weight = Number(it['weight'] ?? 0);
      rows.push(w);
    }
    return rows;
  }

  private parseSchemaDicts(v: Object): SchemaDictRow[] {
    const rows: SchemaDictRow[] = [];
    if (!Array.isArray(v)) {
      return rows;
    }
    const arr = v as Object[];
    for (let i = 0; i < arr.length; i++) {
      const it = arr[i] as Record<string, Object>;
      const d = new SchemaDictRow();
      d.id = String(it['id'] ?? '');
      d.label = String(it['label'] ?? '');
      d.description = String(it['description'] ?? '');
      d.enabled = it['enabled'] === true;
      rows.push(d);
    }
    return rows;
  }

  private hasError(res: Record<string, Object>): boolean {
    const e = res['error'];
    if (e !== undefined && e !== null) {
      this.fail(String(e));
      return true;
    }
    return false;
  }

  private async reload(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const spec = '{"query":' + JSON.stringify(this.query) + ',"offset":0,"limit":' + PAGE_SIZE + '}';
      const res: Record<string, Object> = await this.callCore('Dict:list ' + spec);
      if (this.hasError(res)) {
        return;
      }
      this.total = Number(res['total'] ?? 0);
      this.words = this.parseWords(res['items'] ?? []);
      this.infoText = '我的词条 ' + this.total + ' 条';
      const dicts: Record<string, Object> = await this.callCore('Dict:schemaDicts {}');
      if (!this.hasError(dicts)) {
        this.schemaDicts = this.parseSchemaDicts(dicts['items'] ?? []);
      }
    } catch (e) {
      this.fail('请先弹出一次小鹤键盘再打开词库：' + errText(e));
    } finally {
      this.busy = false;
    }
  }

  private async loadMore(): Promise<void> {
    try {
      const spec = '{"query":' + JSON.stringify(this.query) +
        ',"offset":' + this.words.length + ',"limit":' + PAGE_SIZE + '}';
      const res: Record<string, Object> = await this.callCore('Dict:list ' + spec);
      if (this.hasError(res)) {
        return;
      }
      const more = this.parseWords(res['items'] ?? []);
      const merged: WordRow[] = this.words.slice();
      for (let i = 0; i < more.length; i++) {
        merged.push(more[i]);
      }
      this.words = merged;
      this.total = Number(res['total'] ?? this.total);
    } catch (e) {
      this.fail(errText(e));
    }
  }

  private async addWord(): Promise<void> {
    if (this.newCode.trim().length === 0 || this.newText.trim().length === 0) {
      SettingsSession.get().toast('请填写编码和词条');
      return;
    }
    const spec = JSON.stringify({ code: this.newCode.trim(), text: this.newText.trim() });
    try {
      const res: Record<string, Object> = await this.callCore('Dict:add ' + spec);
      if (this.hasError(res)) {
        return;
      }
      this.newCode = '';
      this.newText = '';
      SettingsSession.get().toast('已添加，立即生效');
      this.reload();
    } catch (e) {
      this.fail(errText(e));
    }
  }

  private async removeWord(row: WordRow): Promise<void> {
    const spec = JSON.stringify({ code: row.code, text: row.text });
    try {
      const res: Record<string, Object> = await this.callCore('Dict:remove ' + spec);
      if (this.hasError(res)) {
        return;
      }
      SettingsSession.get().toast('已删除');
      this.reload();
    } catch (e) {
      this.fail(errText(e));
    }
  }

  private confirmClear(): void {
    showConfirmDialog(this.getUIContext(), '清空用户词',
      '将清空全部自定义用户词条，系统词库不受影响，确定继续？', '清空', (): void => {
        this.doClear();
      });
  }

  private async doClear(): Promise<void> {
    try {
      const res: Record<string, Object> = await this.callCore('Dict:clear {}');
      if (this.hasError(res)) {
        return;
      }
      SettingsSession.get().toast('已清空 ' + Number(res['removed'] ?? 0) + ' 条');
      this.reload();
    } catch (e) {
      this.fail(errText(e));
    }
  }

  private async doExport(): Promise<void> {
    const ctx = SettingsSession.get().ctx;
    if (ctx === null) {
      this.fail('设置页尚未就绪');
      return;
    }
    try {
      const res: Record<string, Object> = await this.callCore('Dict:export {}');
      if (this.hasError(res)) {
        return;
      }
      const content = String(res['content'] ?? '');
      const opts = new picker.DocumentSaveOptions();
      opts.newFileNames = ['flypy_user_dict.wdict'];
      const uris = await new picker.DocumentViewPicker(ctx).save(opts);
      if (uris.length === 0) {
        return;
      }
      const f = fs.openSync(uris[0], fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(f.fd, content);
      } finally {
        fs.closeSync(f);
      }
      SettingsSession.get().toast('词库已导出，电脑版也认此文件');
    } catch (e) {
      this.fail('导出失败：' + errText(e));
    }
  }

  private async doImport(): Promise<void> {
    const ctx = SettingsSession.get().ctx;
    if (ctx === null) {
      this.fail('设置页尚未就绪');
      return;
    }
    try {
      const opts = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 1;
      const uris = await new picker.DocumentViewPicker(ctx).select(opts);
      if (uris.length === 0) {
        return;
      }
      const f = fs.openSync(uris[0], fs.OpenMode.READ_ONLY);
      const chunks: Uint8Array[] = [];
      let size: number = 0;
      let tooLarge: boolean = false;
      const buf = new Uint8Array(8192);
      try {
        while (true) {
          const n: number = fs.readSync(f.fd, buf.buffer);
          if (n <= 0) {
            break;
          }
          if (size + n > MAX_IMPORT_BYTES) {
            tooLarge = true;
            break;
          }
          chunks.push(buf.slice(0, n));
          size += n;
        }
      } finally {
        fs.closeSync(f);
      }
      if (tooLarge) {
        this.fail('词库文件超过 1 MB 上限，请拆分后导入');
        return;
      }
      const all = new Uint8Array(size);
      let pos: number = 0;
      for (let i = 0; i < chunks.length; i++) {
        all.set(chunks[i], pos);
        pos += chunks[i].length;
      }
      const content: string = util.TextDecoder.create('utf-8').decodeToString(all);
      const spec = JSON.stringify({ content: content, replace: false });
      const res: Record<string, Object> = await this.callCore('Dict:import ' + spec, 60000);
      if (this.hasError(res)) {
        return;
      }
      const sections = res['sections'] ?? [];
      const arr = Array.isArray(sections) ? sections as Object[] : [];
      let added: number = 0;
      for (let i = 0; i < arr.length; i++) {
        const s = arr[i] as Record<string, Object>;
        added += Number(s['added'] ?? 0) + Number(s['updated'] ?? 0);
      }
      SettingsSession.get().toast('导入完成，新增/更新 ' + added + ' 条');
      this.reload();
    } catch (e) {
      this.fail('导入失败：' + errText(e));
    }
  }

  private async toggleSchemaDict(row: SchemaDictRow, on: boolean): Promise<void> {
    try {
      const res: Record<string, Object> = await this.callCore('SchemaDictSet:' + row.id + '=' + (on ? 'on' : 'off'));
      if (this.hasError(res)) {
        return;
      }
      SettingsSession.get().toast((row.label.length > 0 ? row.label : row.id) + (on ? ' 已开启' : ' 已关闭'));
      this.reload();
    } catch (e) {
      this.fail(errText(e));
    }
  }

  private async loadStats(): Promise<void> {
    try {
      this.statsText = '正在统计系统词库…';
      const res: Record<string, Object> =
        await this.callCore('Dict:stats {"top_n":20,"refresh":false}', STATS_TIMEOUT_MS);
      if (this.hasError(res)) {
        this.statsText = '';
        return;
      }
      const text: string = JSON.stringify(res);
      this.statsText = text.length > 600 ? text.slice(0, 600) + '…' : text;
    } catch (e) {
      this.statsText = '';
      this.fail('统计失败：' + errText(e));
    }
  }

  build() {
    Column({ space: 12 }) {
      SmallTitle({ text: '我的词条' })
      SCard() {
        Column({ space: 10 }) {
          Text(this.infoText)
            .fontSize(13)
            .fontColor($r('app.color.s_summary'))
            .width('100%')
          Row({ space: 8 }) {
            TextInput({ placeholder: '搜索编码或词条', text: this.query })
              .fontSize(14)
              .layoutWeight(1)
              .onChange((v: string): void => { this.query = v; })
            Button('搜索')
              .fontSize(13)
              .onClick((): void => { this.reload(); })
          }
          .width('100%')

          ForEach(this.words, (row: WordRow): void => {
            Row({ space: 8 }) {
              Column({ space: 2 }) {
                Text(row.text)
                  .fontSize(15)
                  .fontColor($r('app.color.s_title'))
                Text(row.code)
                  .fontSize(12)
                  .fontColor($r('app.color.s_summary'))
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              SymbolGlyph(SettingsSymbols.clear)
                .fontSize(18)
                .fontColor([$r('app.color.s_error')])
                .onClick((): void => { this.removeWord(row); })
            }
            .width('100%')
            .padding({ top: 6, bottom: 6 })
          }, (row: WordRow): string => row.code + '|' + row.text)

          if (this.words.length < this.total) {
            Button('加载更多（已显示 ' + this.words.length + ' / ' + this.total + '）')
              .fontSize(13)
              .width('100%')
              .onClick((): void => { this.loadMore(); })
          }
        }
        .padding(16)
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }

      SCard() {
        Column({ space: 10 }) {
          Text('手动加词')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.s_title'))
            .width('100%')
          Row({ space: 8 }) {
            TextInput({ placeholder: '编码', text: this.newCode })
              .fontSize(14)
              .layoutWeight(1)
              .onChange((v: string): void => { this.newCode = v; })
            TextInput({ placeholder: '词条', text: this.newText })
              .fontSize(14)
              .layoutWeight(1)
              .onChange((v: string): void => { this.newText = v; })
          }
          .width('100%')
          Row({ space: 8 }) {
            Button('添加')
              .fontSize(13)
              .onClick((): void => { this.addWord(); })
            Button('清空用户词')
              .fontSize(13)
              .fontColor($r('app.color.s_error'))
              .onClick((): void => this.confirmClear())
          }
          .width('100%')
        }
        .padding(16)
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }

      SmallTitle({ text: '备份与附加词库' })
      SCard() {
        Column({ space: 8 }) {
          Row({ space: 8 }) {
            Button('导出词库')
              .fontSize(13)
              .onClick((): void => { this.doExport(); })
            Button('导入词库')
              .fontSize(13)
              .onClick((): void => { this.doImport(); })
          }
          .width('100%')
          Text('导出为 .wdict 文本，与电脑版小鹤互通；导入支持 .wdict / Rime / TSV，上限 1 MB，不覆盖原有词条。')
            .fontSize(12)
            .fontColor($r('app.color.s_summary'))
            .width('100%')
        }
        .padding(16)
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }

      if (this.schemaDicts.length > 0) {
        SCard() {
          Column({ space: 4 }) {
            ForEach(this.schemaDicts, (d: SchemaDictRow): void => {
              Row({ space: 8 }) {
                Column({ space: 2 }) {
                  Text(d.label.length > 0 ? d.label : d.id)
                    .fontSize(15)
                    .fontColor($r('app.color.s_title'))
                  if (d.description.length > 0) {
                    Text(d.description)
                      .fontSize(12)
                      .fontColor($r('app.color.s_summary'))
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: d.enabled })
                  .onChange((v: boolean): void => { this.toggleSchemaDict(d, v); })
              }
              .width('100%')
              .padding({ top: 6, bottom: 6 })
            }, (d: SchemaDictRow): string => d.id)
          }
          .padding(16)
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
      }

      SCard() {
        Column({ space: 8 }) {
          Text('系统词库统计')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.s_title'))
            .width('100%')
          Button('查看统计')
            .fontSize(13)
            .onClick((): void => { this.loadStats(); })
          if (this.statsText.length > 0) {
            Text(this.statsText)
              .fontSize(12)
              .fontColor($r('app.color.s_summary'))
              .width('100%')
          }
        }
        .padding(16)
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
    }
    .width('100%')
  }
}

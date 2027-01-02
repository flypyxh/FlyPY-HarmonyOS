// 代码画区块的登记表（小鹤音形鸿蒙适配版）。
// 清风原表登记了二十多个核心专属分区（方案 / 词库 / 同步 / 统计 / 键位 / 皮肤…），
// 路线 A 只保留小鹤三个适配区块；路由与标题栏由清风骨架负责，无需改动。
import { FlypyAboutSection } from './FlypyAboutSection';
import { FlypyAdvancedSection } from './FlypyAdvancedSection';
import { FlypyClipboardSection } from './FlypyClipboardSection';
import { FlypyDictSection } from './FlypyDictSection';
import { FlypySkinSection } from './FlypySkinSection';
import { SlotArgs, SlotKey, registerSlot } from './SettingsNav';

@Builder
function flypySkinBlock(a: SlotArgs) {
  FlypySkinSection()
}

@Builder
function flypyClipboardBlock(a: SlotArgs) {
  FlypyClipboardSection()
}

@Builder
function flypyAdvancedBlock(a: SlotArgs) {
  FlypyAdvancedSection()
}

@Builder
function flypyAboutBlock(a: SlotArgs) {
  FlypyAboutSection()
}

@Builder
function flypyDictBlock(a: SlotArgs) {
  FlypyDictSection()
}

let registered = false;

/** 设置页启动时登记一次（Index.aboutToAppear） */
export function registerBuiltinSlots(): void {
  if (registered) {
    return;
  }
  registered = true;

  registerSlot(SlotKey.pageBottom('appearance'), wrapBuilder(flypySkinBlock));
  registerSlot(SlotKey.pageBottom('clipboard'), wrapBuilder(flypyClipboardBlock));
  registerSlot(SlotKey.pageTop('advanced'), wrapBuilder(flypyAdvancedBlock));
  registerSlot(SlotKey.pageTop('about'), wrapBuilder(flypyAboutBlock));
  registerSlot(SlotKey.wholePage('dict'), wrapBuilder(flypyDictBlock));
}

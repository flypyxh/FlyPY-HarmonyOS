/** 鸿蒙设置页声明式清单：概念对齐 PC wind-setting 的 settings_manifest.toml，独立维护 */

export interface SettingOption {
  label: string;
  value: string;
}

export interface SettingGroup {
  key: string;
  label: string;
  hint: string;
}

export interface SettingItem {
  key: string;
  group: string;
  label: string;
  hint: string;
  control: 'toggle' | 'radio' | 'special';
  options: SettingOption[];
  /** special 项的渲染类型：clipboard / clipAuto / permission / version / link / pcnote / info */
  kind: string;
  /** link 项的 uri */
  uri: string;
}

export const SETTING_GROUPS: SettingGroup[] = [
  { key: 'input', label: '输入', hint: '编码与输出行为' },
  { key: 'appearance', label: '主题与外观', hint: '皮肤、日夜与候选窗' },
  { key: 'general', label: '常规', hint: '使用提示' },
  { key: 'clipboard', label: '剪贴板与隐私', hint: '历史条目与系统权限' },
  { key: 'about', label: '关于', hint: '版本、协议与帮助' }
];

export const SETTING_ITEMS: SettingItem[] = [
  {
    key: 'flypy_s2t_on', group: 'input', label: '简入繁出', hint: '输入简体、输出繁体',
    control: 'toggle', options: [], kind: '', uri: ''
  },
  {
    key: 'flypy_full_width', group: 'input', label: '全角输出', hint: '标点与数字按全角输出',
    control: 'toggle', options: [], kind: '', uri: ''
  },
  {
    key: 'flypy_chinese_punct', group: 'input', label: '中文标点', hint: '关闭后使用英文标点',
    control: 'toggle', options: [], kind: '', uri: ''
  },
  {
    key: 'flypy_split_on', group: 'input', label: '切分模式', hint: '按编码切分输入，对应直通 oqf',
    control: 'toggle', options: [], kind: '', uri: ''
  },
  {
    key: 'flypy_dual_lookup_on', group: 'input', label: '暗库', hint: '启用双重查词，对应直通 oak',
    control: 'toggle', options: [], kind: '', uri: ''
  },
  {
    key: 'flypy_func_level', group: 'input', label: '词库预设', hint: '控制扩展编码层开关',
    control: 'radio',
    options: [
      { label: '初级', value: 'beginner' },
      { label: '中级', value: 'normal' },
      { label: '高级', value: 'expert' }
    ],
    kind: '', uri: ''
  },
  {
    key: 'flypy_skin_id', group: 'appearance', label: '配色皮肤', hint: '每套皮肤自带日 / 夜两色',
    control: 'radio',
    options: [
      { label: '淡然', value: 'danran' },
      { label: '小鹤', value: 'xh' }
    ],
    kind: '', uri: ''
  },
  {
    key: 'flypy_theme_mode', group: 'appearance', label: '日夜模式', hint: '手动锁定后跨进程重建保持',
    control: 'radio',
    options: [
      { label: '跟随系统', value: 'auto' },
      { label: '日间', value: 'day' },
      { label: '夜间', value: 'night' }
    ],
    kind: '', uri: ''
  },
  {
    key: 'flypy_floating', group: 'appearance', label: '浮动候选窗', hint: '候选跟随光标浮动显示',
    control: 'toggle', options: [], kind: '', uri: ''
  },
  {
    key: 'flypy_sound_on', group: 'appearance', label: '按键音效', hint: '按键时播放提示音',
    control: 'toggle', options: [], kind: '', uri: ''
  },
  {
    key: 'flypy_vibrate_on', group: 'appearance', label: '按键振动', hint: '按键时触发振动反馈',
    control: 'toggle', options: [], kind: '', uri: ''
  },
  {
    key: 'flypy_pop_on', group: 'appearance', label: '按键动画', hint: '按键弹出动画效果',
    control: 'toggle', options: [], kind: '', uri: ''
  },
  {
    key: 'general_tip', group: 'general', label: '快捷切换', hint: '打字时按功能键盘「设置」键可直接打开本页；常用开关也可在功能键盘一键切换',
    control: 'special', options: [], kind: 'info', uri: ''
  },
  {
    key: 'clip_auto', group: 'clipboard', label: '自动收录系统剪贴板', hint: '系统复制纯文本时自动加入历史（最多 20 条）',
    control: 'special', options: [], kind: 'clipAuto', uri: ''
  },
  {
    key: 'clip_items', group: 'clipboard', label: '剪贴板历史', hint: '点击条目复制，右侧可删除，支持一键清空',
    control: 'special', options: [], kind: 'clipboard', uri: ''
  },
  {
    key: 'clip_permission', group: 'clipboard', label: '剪贴板权限与隐私记录', hint: '读取系统剪贴板需「始终允许」授权，可在系统设置中查看隐私访问记录',
    control: 'special', options: [], kind: 'permission', uri: ''
  },
  {
    key: 'about_version', group: 'about', label: '版本号', hint: '小鹤音形 · 鸿蒙版',
    control: 'special', options: [], kind: 'version', uri: ''
  },
  {
    key: 'about_terms', group: 'about', label: '用户服务协议', hint: '小鹤音形用户服务协议',
    control: 'special', options: [], kind: 'link', uri: 'https://github.com/flypyxh/WindInput/blob/main/TERMS.md'
  },
  {
    key: 'about_help', group: 'about', label: '帮助与反馈', hint: '打开 flypy.cc 帮助页',
    control: 'special', options: [], kind: 'link', uri: 'https://flypy.cc/help'
  },
  {
    key: 'about_pcnote', group: 'about', label: '平台功能说明', hint: '词库管理、按键绑定、WebDAV 同步、备份与统计为 PC 版功能；鸿蒙版暂不包含同步',
    control: 'special', options: [], kind: 'pcnote', uri: ''
  }
];

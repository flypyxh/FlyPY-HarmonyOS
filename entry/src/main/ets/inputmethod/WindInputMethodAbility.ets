import Want from '@ohos.app.ability.Want';
import { Configuration, ConfigurationConstant, EnvironmentCallback } from '@kit.AbilityKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { InputMethodExtensionAbility, inputMethodEngine } from '@kit.IMEKit';
import { Action, KeyEvent } from '@kit.InputKit';
import { display } from '@kit.ArkUI';
import { FloatingWindowMetrics, floatingWindowMetrics, FlypyCandidateItem, FlypyFrame, WindCoreBridge } from './WindCoreBridge';

export default class WindInputMethodAbility extends InputMethodExtensionAbility {
  private imeAbility?: inputMethodEngine.InputMethodAbility;
  private keyboardDelegate?: inputMethodEngine.KeyboardDelegate;
  private panel?: inputMethodEngine.Panel;
  private floatingPanel?: inputMethodEngine.Panel;
  private creatingPanel: boolean = false;
  private creatingFloating: boolean = false;
  private panelRetryTimer: number = -1;
  private floatingRetryTimer: number = -1;
  private cursorX: number = 0;
  private cursorY: number = 0;
  private cursorH: number = 0;
  private hasCursor: boolean = false;
  private envCallbackId: number = -1;
  private keyboardFullHeight: number = 0;
  private keyboardWidth: number = 0;


  onCreate(want: Want): void {
    console.warn('[FlyPY] IME onCreate enter');
    const isPhone = deviceInfo.deviceType === 'phone';
    AppStorage.setOrCreate<boolean>('flypy_is_phone', isPhone);
    // 仅初始化缺省值：手动锁定的 day/night 由 funcPrefs 恢复，切输入法重建后不得被重置为 auto
    if (AppStorage.get<string>('flypy_theme_mode') === undefined) {
      AppStorage.setOrCreate<string>('flypy_theme_mode', 'auto');
    }
    AppStorage.setOrCreate<boolean>('flypy_floating', false);
    AppStorage.setOrCreate<boolean>('flypy_embed_preedit', false);
    AppStorage.setOrCreate<boolean>('flypy_punct_swap', false);
    AppStorage.setOrCreate<boolean>('flypy_sound_on', false);
    AppStorage.setOrCreate<boolean>('flypy_vibrate_on', false);
    AppStorage.setOrCreate<boolean>('flypy_pop_on', false);
    AppStorage.setOrCreate<boolean>('flypy_s2t_on', false);
    AppStorage.setOrCreate<boolean>('flypy_full_width', false);
    AppStorage.setOrCreate<boolean>('flypy_chinese_punct', true);
    AppStorage.setOrCreate<boolean>('flypy_split_on', false);
    AppStorage.setOrCreate<boolean>('flypy_dual_lookup_on', false);
    AppStorage.setOrCreate<string>('flypy_func_level', 'beginner');
    AppStorage.setOrCreate<boolean>('flypy_candidate_expanded', false);
    AppStorage.setOrCreate<string>('flypy_cursor', '');
    AppStorage.setOrCreate<boolean>('flypy_auto_num', false);
    AppStorage.setOrCreate<number>('flypy_auto_num_seq', 0);
    AppStorage.setOrCreate<number>('flypy_reset_layer', 0);
    AppStorage.setOrCreate<number>('flypy_floating_seq', 0);
    AppStorage.setOrCreate<boolean>('flypy_func_ready', false);
    console.warn(`[FlyPY] isPhone=${isPhone}`);
    this.applyColorMode(this.context.config.colorMode);
    try {
      const callback: EnvironmentCallback = {
        onConfigurationUpdated: (newConfig: Configuration): void => {
          this.applyColorMode(newConfig.colorMode);
        },
        onMemoryLevel: (): void => {}
      };
      this.envCallbackId = this.context.getApplicationContext().on('environment', callback);
    } catch (err) {
      console.error(`[FlyPY] subscribe environment failed: ${JSON.stringify(err)}`);
    }
    const bridge = WindCoreBridge.getInstance();
    bridge.init(this.context.filesDir, this.context.cacheDir, this.context);
    console.warn('[FlyPY] IME onCreate, native=' + bridge.version());
    WindCoreBridge.setKeyboardHeightHook((floating: boolean): void => {
      this.applyKeyboardHeight(floating);
    });
    // 不等待核心初始化，尽早从 preferences 恢复浮动态等开关，赶在键盘面板首帧之前；
    // 恢复完成后重放一次系统色，使持久化的 day/night 锁定覆盖 onCreate 早期的 auto 结果
    bridge.restoreFuncStateEarly(this.context).then((): void => {
      this.applyColorMode(this.context.config.colorMode);
    });

    this.imeAbility = inputMethodEngine.getInputMethodAbility();
    this.keyboardDelegate = inputMethodEngine.getKeyboardDelegate();
    this.imeAbility.on('inputStart', this.onInputStart);
    this.imeAbility.on('inputStop', this.onInputStop);
    this.keyboardDelegate.on('keyEvent', this.onKeyEvent);
    this.keyboardDelegate.on('cursorContextChange', this.onCursorContextChange);
    this.keyboardDelegate.on('editorAttributeChanged', this.onEditorAttributeChanged);
    this.keyboardDelegate.on('selectionChange', this.onSelectionChange);
    this.createKeyboardPanel();
    // 单 IME 允许 1 个 SOFT_KEYBOARD + 1 个 STATUS_BAR 面板；
    // 浮动候选窗挂在 STATUS_BAR 面板上，可按光标坐标 moveTo，不与主键盘冲突。
    this.createFloatingCandidatePanel();
  }

  /** 自动跟随态直通系统色；手动态保持锁定不被系统色覆盖。 */
  private applyColorMode(mode: ConfigurationConstant.ColorMode | undefined): void {
    const themeMode = AppStorage.get<string>('flypy_theme_mode');
    if (themeMode === 'day') {
      AppStorage.setOrCreate<boolean>('flypy_dark', false);
      console.warn('[FlyPY] colorMode locked day');
      return;
    }
    if (themeMode === 'night') {
      AppStorage.setOrCreate<boolean>('flypy_dark', true);
      console.warn('[FlyPY] colorMode locked night');
      return;
    }
    const dark = mode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    AppStorage.setOrCreate<boolean>('flypy_dark', dark);
    console.warn(`[FlyPY] colorMode=${mode} dark=${dark} auto`);
  }

  /** 记录当前选区，供长按 c 复制后收掉选中态 */
  private readonly onSelectionChange = (
    _oldBegin: number, _oldEnd: number, newBegin: number, newEnd: number
  ): void => {
    WindCoreBridge.getInstance().updateSelectionRange(newBegin, newEnd);
  };

  /** 光标屏幕位置：供浮动候选窗跟随定位（手机优先光标上方，平板光标下方）。 */
  private readonly onCursorContextChange = (x: number, y: number, height: number): void => {
    this.cursorX = x;
    this.cursorY = y;
    this.cursorH = height;
    this.hasCursor = true;
    AppStorage.setOrCreate<string>('flypy_cursor', `${x},${y},${height}`);
    if (AppStorage.get<boolean>('flypy_floating') === true) {
      this.moveFloatingPanel();
    }
  };

  /** 创建 STATUS_BAR 辅助面板承载浮动候选窗；先试 FLG_FLOATING（可 moveTo），失败退 FLG_FIXED。 */
  private async createFloatingCandidatePanel(retryOnFail: boolean = true, floatingFlag: boolean = true): Promise<void> {
    if (this.imeAbility === undefined || this.floatingPanel !== undefined || this.creatingFloating) {
      return;
    }
    this.creatingFloating = true;
    let panel: inputMethodEngine.Panel | undefined = undefined;
    try {
      const disp = display.getDefaultDisplaySync();
      const cands = AppStorage.get<FlypyCandidateItem[]>('flypy_candidates');
      const frame = AppStorage.get<FlypyFrame>('flypy_frame');
      const m: FloatingWindowMetrics = floatingWindowMetrics(
        disp.densityPixels > 0 ? disp.densityPixels : (disp.yDPI / 160),
        cands === undefined ? [] : cands,
        frame === undefined ? '' : frame.preedit,
        AppStorage.get<boolean>('flypy_embed_preedit') ?? false,
        AppStorage.get<boolean>('flypy_convenience_guide') ?? false);
      const created: inputMethodEngine.Panel = await this.imeAbility.createPanel(this.context, {
        type: inputMethodEngine.PanelType.STATUS_BAR,
        flag: floatingFlag
          ? inputMethodEngine.PanelFlag.FLG_FLOATING
          : inputMethodEngine.PanelFlag.FLG_FIXED
      });
      panel = created;
      await created.resize(m.w, m.h);
      this.floatingPanel = created;
      WindCoreBridge.setFloatingPanel(created);
      await created.setUiContent('pages/FloatingCandidate');
      this.notifyFloatingRevive();
      console.warn(`[FlyPY] createFloatingCandidatePanel ready flag=${floatingFlag ? 'FLOATING' : 'FIXED'} size=${m.w}x${m.h}`);
    } catch (err) {
      console.error(`[FlyPY] createFloatingCandidatePanel failed flag=${floatingFlag}: ${JSON.stringify(err)}`);
      if (panel !== undefined && this.imeAbility !== undefined) {
        try {
          this.imeAbility.destroyPanel(panel);
        } catch (_destroyErr) {}
      }
      this.floatingPanel = undefined;
      WindCoreBridge.setFloatingPanel(undefined);
      if (floatingFlag) {
        // FLG_FLOATING 不被当前系统版本接受时，退固定态仍可显示浮卡（仅 moveTo 不生效）
        this.creatingFloating = false;
        await this.createFloatingCandidatePanel(retryOnFail, false);
        return;
      }
      if (retryOnFail && this.floatingRetryTimer < 0) {
        this.floatingRetryTimer = setTimeout(() => {
          this.floatingRetryTimer = -1;
          this.createFloatingCandidatePanel(false);
        }, 300);
      }
    } finally {
      this.creatingFloating = false;
    }
  }

  /** 面板重建或切应用回来后递增序号，让 FloatingCandidate 重新同步显隐与尺寸 */
  private notifyFloatingRevive(): void {
    const seq = (AppStorage.get<number>('flypy_floating_seq') ?? 0) + 1;
    AppStorage.setOrCreate<number>('flypy_floating_seq', seq);
  }

  /** 浮动态下主键盘面板减去顶栏高度：固定候选窗彻底消失且按键尺寸/位置保持不变 */
  private applyKeyboardHeight(floating: boolean): void {
    const panel = this.panel;
    if (panel === undefined || this.keyboardFullHeight <= 0) {
      return;
    }
    try {
      const disp = display.getDefaultDisplaySync();
      const density = disp.densityPixels > 0 ? disp.densityPixels : (disp.yDPI / 160);
      const h = floating
        ? Math.max(0, this.keyboardFullHeight - Math.round(44 * density))
        : this.keyboardFullHeight;
      panel.resize(disp.width, h)
        .then((): void => { console.info(`[FlyPY] keyboard panel height=${h} floating=${floating}`); })
        .catch((err: Object): void => {
          console.error(`[FlyPY] keyboard panel resize failed: ${JSON.stringify(err)}`);
        });
    } catch (err) {
      console.error(`[FlyPY] applyKeyboardHeight threw: ${JSON.stringify(err)}`);
    }
  }

  /** 将候选浮窗移动到光标附近并收敛在屏幕内；无光标坐标时回退屏幕上方安全位。 */
  private moveFloatingPanel(): void {
    const panel = this.floatingPanel;
    if (panel === undefined) {
      return;
    }
    try {
      const disp = display.getDefaultDisplaySync();
      const density = disp.densityPixels > 0 ? disp.densityPixels : (disp.yDPI / 160);
      const cands = AppStorage.get<FlypyCandidateItem[]>('flypy_candidates');
      const frame = AppStorage.get<FlypyFrame>('flypy_frame');
      const m: FloatingWindowMetrics = floatingWindowMetrics(
        density,
        cands === undefined ? [] : cands,
        frame === undefined ? '' : frame.preedit,
        AppStorage.get<boolean>('flypy_embed_preedit') ?? false,
        AppStorage.get<boolean>('flypy_convenience_guide') ?? false);
      let x = Math.round(disp.width * 0.05);
      let y = Math.round(disp.height * 0.3);
      if (this.hasCursor) {
        x = Math.max(0, Math.min(this.cursorX - Math.round(m.w / 2), disp.width - m.w));
        const above = this.cursorY - m.h - Math.round(8 * density);
        const below = this.cursorY + this.cursorH + Math.round(8 * density);
        y = deviceInfo.deviceType === 'phone'
          ? (above >= 0 ? above : Math.min(disp.height - m.h, below))
          : Math.min(disp.height - m.h, below);
      }
      panel.resize(m.w, m.h)
        .then((): Promise<void> => panel.moveTo(Math.round(x), Math.round(y)))
        .then((): void => { console.info(`[FlyPY] floating moveTo ${Math.round(x)},${Math.round(y)} size=${m.w}x${m.h}`); })
        .catch((err: Object): void => {
          console.error(`[FlyPY] floating reposition failed: ${JSON.stringify(err)}`);
        });
    } catch (err) {
      console.error(`[FlyPY] moveFloatingPanel threw: ${JSON.stringify(err)}`);
    }
  }

  /**
   * 创建主键盘面板。onCreate 与 onInputStart 均可调用：
   * - 防重入（creatingPanel）与幂等（panel 已存在直接返回）；
   * - 仅在 setUiContent 成功后才登记 this.panel，失败时销毁半成品并延迟重试一次，
   *   避免休眠/恢复等场景下 createPanel 一次失败就永久弹不出键盘。
   */
  private async createKeyboardPanel(retryOnFail: boolean = true): Promise<void> {
    if (this.imeAbility === undefined || this.panel !== undefined || this.creatingPanel) {
      return;
    }
    this.creatingPanel = true;
    let panel: inputMethodEngine.Panel | undefined = undefined;
    try {
      const disp = display.getDefaultDisplaySync();
      const isPhone = deviceInfo.deviceType === 'phone';
      const panelVp = isPhone ? 258 : 316;
      const density = disp.densityPixels > 0 ? disp.densityPixels : (disp.yDPI / 160);
      const fullHeight = Math.min(Math.round(panelVp * density), Math.round(disp.height * 0.55));
      // 等浮动态/功能态恢复完成再建面板：首次 resize 直接按浮动态减顶栏高度，
      // 不再出现「774 固定态露图标栏 → 642 浮动态」的一帧闪切
      await WindCoreBridge.getInstance().waitFuncState();
      const floating = AppStorage.get<boolean>('flypy_floating') === true;
      const keyHeight = floating
        ? Math.max(0, fullHeight - Math.round(44 * density)) : fullHeight;
      console.warn(`[FlyPY] createPanel start, ${disp.width}x${disp.height}, device=${deviceInfo.deviceType}, panelVp=${panelVp}, keyHeight=${keyHeight}, floating=${floating}`);
      const created: inputMethodEngine.Panel = await this.imeAbility.createPanel(this.context, {
        type: inputMethodEngine.PanelType.SOFT_KEYBOARD,
        flag: inputMethodEngine.PanelFlag.FLG_FIXED
      });
      panel = created;
      await created.resize(disp.width, keyHeight);
      await created.setUiContent('pages/KeyboardPanel');
      this.panel = created;
      this.keyboardFullHeight = fullHeight;
      this.keyboardWidth = disp.width;
      this.applyKeyboardHeight(floating);
      console.warn('[FlyPY] createPanel ready');
    } catch (err) {
      console.error(`[FlyPY] createPanel failed: ${JSON.stringify(err)}`);
      if (panel !== undefined && this.imeAbility !== undefined) {
        try {
          this.imeAbility.destroyPanel(panel);
        } catch (_destroyErr) {}
      }
      this.panel = undefined;
      if (retryOnFail && this.panelRetryTimer < 0) {
        this.panelRetryTimer = setTimeout(() => {
          this.panelRetryTimer = -1;
          this.createKeyboardPanel(false);
        }, 300);
      }
    } finally {
      this.creatingPanel = false;
    }
  }

  /** 数字/电话/数字密码/小数/验证码编辑框自动切现有 num 数字层 */
  private applyEditorPattern(pattern: number): void {
    const needNum: boolean =
      pattern === inputMethodEngine.PATTERN_NUMBER ||
      pattern === inputMethodEngine.PATTERN_PHONE ||
      pattern === inputMethodEngine.PATTERN_PASSWORD_NUMBER ||
      pattern === inputMethodEngine.PATTERN_NUMBER_DECIMAL ||
      pattern === inputMethodEngine.PATTERN_ONE_TIME_CODE;
    AppStorage.setOrCreate<boolean>('flypy_auto_num', needNum);
    // 同值写入不会触发 @Watch，用独立序号保证每次读到编辑框属性都同步一次目标层
    // （可纠正 inputStart 复位把数字层覆盖回主键盘的时序问题）
    const numSeq = (AppStorage.get<number>('flypy_auto_num_seq') ?? 0) + 1;
    AppStorage.setOrCreate<number>('flypy_auto_num_seq', numSeq);
    console.warn(`[FlyPY] editorPattern=${pattern} autoNum=${needNum} seq=${numSeq}`);
  }

  private readonly onEditorAttributeChanged = (attr: inputMethodEngine.EditorAttribute): void => {
    this.applyEditorPattern(attr.inputPattern);
  };

  /** 新输入框/切应用时递增复位序号，让键盘无条件回主键盘（覆盖功能页、符号页、数字层等所有辅层） */
  private resetKeyboardLayer(reason: string): void {
    const seq = (AppStorage.get<number>('flypy_reset_layer') ?? 0) + 1;
    AppStorage.setOrCreate<number>('flypy_reset_layer', seq);
    console.warn(`[FlyPY] resetKeyboardLayer reason=${reason} seq=${seq}`);
  }

  private readonly onInputStart = (
    controller: inputMethodEngine.KeyboardController,
    client: inputMethodEngine.InputClient
  ): void => {
    WindCoreBridge.getInstance().bindInputClient(client);
    WindCoreBridge.setKeyboardController(controller);
    this.resetKeyboardLayer('inputStart');
    // 绑定时主动读一次编辑框属性，避免 editorAttributeChanged 早于 inputStart 触发而漏掉初始数字框
    try {
      client.getEditorAttribute((err: BusinessError, attr: inputMethodEngine.EditorAttribute): void => {
        if (err) {
          console.error(`[FlyPY] getEditorAttribute failed: ${JSON.stringify(err)}`);
          return;
        }
        this.applyEditorPattern(attr.inputPattern);
      });
    } catch (err) {
      console.error(`[FlyPY] getEditorAttribute threw: ${JSON.stringify(err)}`);
    }
    if (this.panel === undefined) {
      console.warn('[FlyPY] onInputStart panel missing, rebuild');
      this.createKeyboardPanel();
    }
    if (this.floatingPanel === undefined) {
      console.warn('[FlyPY] onInputStart floating panel missing, rebuild');
      this.createFloatingCandidatePanel();
    }
    this.notifyFloatingRevive();
    this.applyKeyboardHeight(AppStorage.get<boolean>('flypy_floating') === true);
  };

  private readonly onInputStop = (): void => {
    WindCoreBridge.getInstance().unbindInputClient();
    // 保留 flypy_floating 用户设定：切应用/切输入法回来后仍保持浮动候选窗形态
    if (this.floatingPanel !== undefined) {
      try {
        if (this.imeAbility !== undefined) {
          this.imeAbility.destroyPanel(this.floatingPanel);
        }
      } catch (_err) {}
      this.floatingPanel = undefined;
      WindCoreBridge.setFloatingPanel(undefined);
      this.notifyFloatingRevive();
    }
    this.hasCursor = false;
    // 输入框失焦（含切应用）后回主键盘，避免数字层被粘住
    AppStorage.setOrCreate<boolean>('flypy_auto_num', false);
    this.resetKeyboardLayer('inputStop');
  };

  /** 物理键盘：字符/空格/退格/回车喂给核心，其余交还系统。 */
  private readonly onKeyEvent = (event: KeyEvent): boolean => {
    if (event.action !== Action.DOWN) {
      return false;
    }
    const bridge = WindCoreBridge.getInstance();
    const uc = event.unicodeChar;
    if (uc === 32) {
      bridge.press(1, 0, 0, 1);
      return true;
    }
    if (uc === 8) {
      bridge.press(2, 0, 0, 1);
      return true;
    }
    if (uc === 10 || uc === 13) {
      bridge.press(3, 0, 0, 1);
      return true;
    }
    if (uc > 0 && uc < 0x10000) {
      bridge.press(0, uc, event.shiftKey ? 1 : 0, 1);
      return true;
    }
    return false;
  };

  onDestroy(): void {
    if (this.panelRetryTimer >= 0) {
      clearTimeout(this.panelRetryTimer);
      this.panelRetryTimer = -1;
    }
    if (this.floatingRetryTimer >= 0) {
      clearTimeout(this.floatingRetryTimer);
      this.floatingRetryTimer = -1;
    }
    if (this.envCallbackId >= 0) {
      try {
        this.context.getApplicationContext().off('environment', this.envCallbackId);
      } catch (err) {
        console.error(`[FlyPY] unsubscribe environment failed: ${JSON.stringify(err)}`);
      }
      this.envCallbackId = -1;
    }
    if (this.keyboardDelegate !== undefined) {
      try {
        this.keyboardDelegate.off('cursorContextChange');
        this.keyboardDelegate.off('editorAttributeChanged');
        this.keyboardDelegate.off('selectionChange');
      } catch (_err) {}
    }
    WindCoreBridge.setKeyboardHeightHook(undefined);
    WindCoreBridge.setFloatingPanel(undefined);
    WindCoreBridge.setKeyboardController(undefined);
    if (this.floatingPanel !== undefined && this.imeAbility !== undefined) {
      this.imeAbility.destroyPanel(this.floatingPanel);
      this.floatingPanel = undefined;
    }
    if (this.panel !== undefined && this.imeAbility !== undefined) {
      this.imeAbility.destroyPanel(this.panel);
      this.panel = undefined;
    }
    console.info('[FlyPY] IME onDestroy');
  }
}

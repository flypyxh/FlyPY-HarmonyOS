import Want from '@ohos.app.ability.Want';
import { Configuration, ConfigurationConstant, EnvironmentCallback } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { InputMethodExtensionAbility, inputMethodEngine } from '@kit.IMEKit';
import { Action, KeyEvent } from '@kit.InputKit';
import { display } from '@kit.ArkUI';
import { WindCoreBridge } from './WindCoreBridge';

export default class WindInputMethodAbility extends InputMethodExtensionAbility {
  private imeAbility?: inputMethodEngine.InputMethodAbility;
  private keyboardDelegate?: inputMethodEngine.KeyboardDelegate;
  private panel?: inputMethodEngine.Panel;
  private floatingPanel?: inputMethodEngine.Panel;
  private envCallbackId: number = -1;

  onCreate(want: Want): void {
    console.warn('[FlyPY] IME onCreate enter');
    const isPhone = deviceInfo.deviceType === 'phone';
    AppStorage.setOrCreate<boolean>('flypy_is_phone', isPhone);
    AppStorage.setOrCreate<string>('flypy_theme_mode', 'auto');
    AppStorage.setOrCreate<boolean>('flypy_floating', false);
    AppStorage.setOrCreate<boolean>('flypy_embed_preedit', false);
    AppStorage.setOrCreate<boolean>('flypy_punct_swap', false);
    AppStorage.setOrCreate<boolean>('flypy_candidate_expanded', false);
    AppStorage.setOrCreate<string>('flypy_cursor', '');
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

    this.imeAbility = inputMethodEngine.getInputMethodAbility();
    this.keyboardDelegate = inputMethodEngine.getKeyboardDelegate();
    this.imeAbility.on('inputStart', this.onInputStart);
    this.imeAbility.on('inputStop', this.onInputStop);
    this.keyboardDelegate.on('keyEvent', this.onKeyEvent);
    this.keyboardDelegate.on('cursorContextChange', this.onCursorContextChange);
    this.createKeyboardPanel();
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

  /** 光标屏幕位置：供浮动候选窗跟随定位（手机光标上方、平板光标下方）。 */
  private readonly onCursorContextChange = (x: number, y: number, height: number): void => {
    AppStorage.setOrCreate<string>('flypy_cursor', `${x},${y},${height}`);
  };

  private async createKeyboardPanel(): Promise<void> {
    if (this.imeAbility === undefined) {
      return;
    }
    try {
      const disp = display.getDefaultDisplaySync();
      const isPhone = deviceInfo.deviceType === 'phone';
      const panelVp = isPhone ? 282 : 340;
      const density = disp.densityPixels > 0 ? disp.densityPixels : (disp.yDPI / 160);
      const keyHeight = Math.min(Math.round(panelVp * density), Math.round(disp.height * 0.55));
      console.warn(`[FlyPY] createPanel start, ${disp.width}x${disp.height}, device=${deviceInfo.deviceType}, panelVp=${panelVp}, keyHeight=${keyHeight}`);
      const panel = await this.imeAbility.createPanel(this.context, {
        type: inputMethodEngine.PanelType.SOFT_KEYBOARD,
        flag: inputMethodEngine.PanelFlag.FLG_FIXED
      });
      await panel.resize(disp.width, keyHeight);
      this.panel = panel;
      await panel.setUiContent('pages/KeyboardPanel');
      console.warn('[FlyPY] createPanel ready');
    } catch (err) {
      console.error(`[FlyPY] createPanel failed: ${JSON.stringify(err)}`);
    }
  }

  /** 独立候选词态面板：显隐与位置由 FloatingCandidate 页面按 flypy_floating/flypy_cursor 控制。 */
  private async createFloatingCandidatePanel(): Promise<void> {
    if (this.imeAbility === undefined) {
      return;
    }
    try {
      const disp = display.getDefaultDisplaySync();
      const panel = await this.imeAbility.createPanel(this.context, {
        type: inputMethodEngine.PanelType.SOFT_KEYBOARD,
        flag: inputMethodEngine.PanelFlag.FLAG_CANDIDATE
      });
      await panel.resize(disp.width, Math.round(56 * disp.densityPixels));
      this.floatingPanel = panel;
      WindCoreBridge.setFloatingPanel(panel);
      await panel.setUiContent('pages/FloatingCandidate');
      console.warn('[FlyPY] createFloatingCandidatePanel ready');
    } catch (err) {
      console.error(`[FlyPY] createFloatingCandidatePanel failed: ${JSON.stringify(err)}`);
    }
  }

  private readonly onInputStart = (
    _controller: inputMethodEngine.KeyboardController,
    client: inputMethodEngine.InputClient
  ): void => {
    WindCoreBridge.getInstance().bindInputClient(client);
  };

  private readonly onInputStop = (): void => {
    WindCoreBridge.getInstance().unbindInputClient();
    AppStorage.setOrCreate<boolean>('flypy_floating', false);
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
      } catch (_err) {}
    }
    WindCoreBridge.setFloatingPanel(undefined);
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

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
  private envCallbackId: number = -1;

  onCreate(want: Want): void {
    console.warn('[FlyPY] IME onCreate enter');
    const isPhone = deviceInfo.deviceType === 'phone';
    AppStorage.setOrCreate<boolean>('flypy_is_phone', isPhone);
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
    console.warn(`[FlyPY] IME onCreate, native=${bridge.version()}`);

    this.imeAbility = inputMethodEngine.getInputMethodAbility();
    this.keyboardDelegate = inputMethodEngine.getKeyboardDelegate();
    this.imeAbility.on('inputStart', this.onInputStart);
    this.imeAbility.on('inputStop', this.onInputStop);
    this.keyboardDelegate.on('keyEvent', this.onKeyEvent);
    this.createKeyboardPanel();
  }

  /** 深色皮肤跟随系统深浅色，不写死：0=DARK，1=LIGHT，-1=NOT_SET(按浅色处理)。 */
  private applyColorMode(mode: ConfigurationConstant.ColorMode | undefined): void {
    const dark = mode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    AppStorage.setOrCreate<boolean>('flypy_dark', dark);
    console.warn(`[FlyPY] colorMode=${mode} dark=${dark}`);
  }

  private async createKeyboardPanel(): Promise<void> {
    if (this.imeAbility === undefined) {
      return;
    }
    try {
      const disp = display.getDefaultDisplaySync();
      // 平板/2in1 340vp：顶栏/候选共用 40 + 4 行键 216 + 底栏 40 + 手势条留白 18 + 余量 26。
      // 手机 282vp：隐藏底栏 40 + 手势条留白 18 + 原候选独立行 32，保留共用栏/4 行键。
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

  private readonly onInputStart = (
    _controller: inputMethodEngine.KeyboardController,
    client: inputMethodEngine.InputClient
  ): void => {
    WindCoreBridge.getInstance().bindInputClient(client);
  };

  private readonly onInputStop = (): void => {
    WindCoreBridge.getInstance().unbindInputClient();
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
    if (this.panel !== undefined && this.imeAbility !== undefined) {
      this.imeAbility.destroyPanel(this.panel);
      this.panel = undefined;
    }
    console.info('[FlyPY] IME onDestroy');
  }
}

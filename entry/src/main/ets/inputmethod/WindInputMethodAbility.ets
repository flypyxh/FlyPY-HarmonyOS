import Want from '@ohos.app.ability.Want';
import { InputMethodExtensionAbility, inputMethodEngine } from '@kit.IMEKit';
import { Action, KeyEvent } from '@kit.InputKit';
import { display } from '@kit.ArkUI';
import { WindCoreBridge } from './WindCoreBridge';

export default class WindInputMethodAbility extends InputMethodExtensionAbility {
  private imeAbility?: inputMethodEngine.InputMethodAbility;
  private keyboardDelegate?: inputMethodEngine.KeyboardDelegate;
  private panel?: inputMethodEngine.Panel;

  onCreate(want: Want): void {
    console.warn('[FlyPY] IME onCreate enter');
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

  private async createKeyboardPanel(): Promise<void> {
    if (this.imeAbility === undefined) {
      return;
    }
    try {
      const disp = display.getDefaultDisplaySync();
      // 372vp 覆盖：顶栏 40 + 候选 32 + 4 行键 232 + 底栏 40 + 系统手势条留白 18 + 余量 10。
      const density = disp.densityPixels > 0 ? disp.densityPixels : (disp.yDPI / 160);
      const keyHeight = Math.min(Math.round(372 * density), Math.round(disp.height * 0.55));
      console.warn(`[FlyPY] createPanel start, ${disp.width}x${disp.height}, density=${density}, keyHeight=${keyHeight}`);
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
    if (this.panel !== undefined && this.imeAbility !== undefined) {
      this.imeAbility.destroyPanel(this.panel);
      this.panel = undefined;
    }
    console.info('[FlyPY] IME onDestroy');
  }
}

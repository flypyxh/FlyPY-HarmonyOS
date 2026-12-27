import Want from '@ohos.app.ability.Want';
import { InputMethodExtensionAbility, inputMethodEngine } from '@kit.IMEKit';
import nativeBridge from 'libwind_harmony_napi.so';

export default class WindInputMethodAbility extends InputMethodExtensionAbility {
  private imeAbility?: inputMethodEngine.InputMethodAbility;

  onCreate(want: Want): void {
    console.info(`[FlyPY] IME onCreate: ${nativeBridge.version()}`);
    this.imeAbility = inputMethodEngine.getInputMethodAbility();
    this.imeAbility.on('inputStart', (_controller: inputMethodEngine.KeyboardController,
      _client: inputMethodEngine.InputClient): void => {
      console.info('[FlyPY] inputStart');
    });
    this.imeAbility.on('inputStop', (): void => {
      console.info('[FlyPY] inputStop');
    });
  }

  onDestroy(): void {
    console.info('[FlyPY] IME onDestroy');
  }
}

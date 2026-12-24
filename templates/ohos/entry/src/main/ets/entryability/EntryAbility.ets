import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import { GPUIAbility } from '../gpui/GPUIAbility'
import { GPUIController } from '../gpui/GPUIController'
import { GPUIMessenger } from '../gpui/GPUIMessenger'
import { GPUIPlugins } from '../gpui/GPUIPlugins'
import { registerServices } from '../Services'

export default class EntryAbility extends UIAbility {
  // 插件在页面加载（MoonBit 启动）之前注册通道。
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    GPUIPlugins.attach(this.context)
    // 放回系统保存的状态，收下启动应用的链接。
    GPUIAbility.create(this.context, want)
  }

  // 应用已在运行时收到的链接，插件没有处理的交给应用。
  onNewWant(want: Want): void {
    if (!GPUIPlugins.newWant(want)) GPUIAbility.newWant(want)
  }

  onSaveState(reason: AbilityConstant.StateType, params: Record<string, Object>): AbilityConstant.OnSaveResult {
    return GPUIAbility.saveState(params)
  }

  async onWindowStageCreate(stage: window.WindowStage): Promise<void> {
    try {
      await stage.getMainWindowSync().setWindowLayoutFullScreen(false)
    } catch (error) {
      console.warn(`无法调整系统栏，沿用窗口默认布局 ${String(error)}`)
    }
    registerServices(GPUIMessenger.shared())
    try {
      await stage.loadContent('pages/Index')
    } catch (error) {
      throw new Error(`GPUI 页面加载失败 ${String(error)}`)
    }
  }

  onForeground(): void {
    GPUIController.foreground(true)
    GPUIPlugins.foreground()
  }

  onBackground(): void {
    GPUIController.foreground(false)
    GPUIPlugins.background()
  }

  onConfigurationUpdate(): void { GPUIController.configurationChanged() }
  onMemoryLevel(): void { GPUIController.memoryWarning() }
}

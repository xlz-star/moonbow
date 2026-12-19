import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import { GPUIController } from '../gpui/GPUIController'
import { GPUIMessenger } from '../gpui/GPUIMessenger'
import { GPUIPlugins } from '../gpui/GPUIPlugins'
import { registerServices } from '../Services'

export default class EntryAbility extends UIAbility {
  // 插件在页面加载（MoonBit 启动）之前注册通道。
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    GPUIPlugins.attach(this.context)
  }

  onNewWant(want: Want): void { GPUIPlugins.newWant(want) }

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

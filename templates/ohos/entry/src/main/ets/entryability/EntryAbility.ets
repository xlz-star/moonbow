import { UIAbility } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import { GPUIController } from '../gpui/GPUIController'
import { GPUIMessenger } from '../gpui/GPUIMessenger'
import { registerServices } from '../Services'

export default class EntryAbility extends UIAbility {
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

  onForeground(): void { GPUIController.foreground(true) }
  onBackground(): void { GPUIController.foreground(false) }
  onConfigurationUpdate(): void { GPUIController.configurationChanged() }
  onMemoryLevel(): void { GPUIController.memoryWarning() }
}

import { common, Want } from '@kit.AbilityKit'
import { GPUIMessenger } from './GPUIMessenger'

// Moonbow 插件的宿主部分。插件包的 moonbow-plugin.json 在 ohos.plugin 里写出实现类，类所在的
// 文件名是 <类名>.ets 并以同名导出。mb 把插件的 .ets 复制到 ets/gpui/plugins/<插件>/，生成
// 注册代码，EntryAbility.onCreate 调用 GPUIPlugins.attach 时创建每个插件，每个进程一次。插件
// 文件在目录顶层时用 '../../GPUIPlugin' 引用这些接口。通道名以插件的模块名开头。
export interface GPUIPlugin {
  // ArkTS 没有可靠的类名反射，插件自报名字，用在日志里。
  readonly name: string
  onAttach(binding: GPUIPluginBinding): void
  onDetach?: () => void
}

// 插件拿到的宿主环境。监听都在主线程调用。鸿蒙的权限请求和 startAbilityForResult 都返回
// Promise，直接用 context 调用即可，不需要宿主转发结果。
export class GPUIPluginBinding {
  readonly messenger: GPUIMessenger
  readonly context: common.UIAbilityContext
  wants: Array<(want: Want) => boolean> = []
  foregrounds: Array<() => void> = []
  backgrounds: Array<() => void> = []

  constructor(messenger: GPUIMessenger, context: common.UIAbilityContext) {
    this.messenger = messenger
    this.context = context
  }

  // 新的 Want（应用已在运行时再次被拉起、深链接）。返回 true 表示已处理。
  onNewWant(listener: (want: Want) => boolean): void { this.wants.push(listener) }

  onForeground(listener: () => void): void { this.foregrounds.push(listener) }

  onBackground(listener: () => void): void { this.backgrounds.push(listener) }
}

// 由生成的 GeneratedPlugins.ets 调用。一个插件出错只跳过它，不影响其他插件。
export class GPUIPluginRegistry {
  readonly bindings: Array<GPUIPluginBinding> = []
  readonly plugins: Array<GPUIPlugin> = []
  private context: common.UIAbilityContext

  constructor(context: common.UIAbilityContext) {
    this.context = context
  }

  add(id: string, plugin: GPUIPlugin): void {
    const binding = new GPUIPluginBinding(GPUIMessenger.shared(), this.context)
    try {
      plugin.onAttach(binding)
    } catch (error) {
      console.error(`GPUIPlugins: 插件 ${id}（${plugin.name}）注册失败 ${String(error)}`)
      return
    }
    this.bindings.push(binding)
    this.plugins.push(plugin)
  }
}

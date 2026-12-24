import { common, Want } from '@kit.AbilityKit'
import { GPUIAbility } from './GPUIAbility'
import { GPUIPluginRegistry } from './GPUIPlugin'
import { registerGeneratedPlugins } from './plugins/GeneratedPlugins'

let registry: GPUIPluginRegistry | undefined = undefined

// EntryAbility 调用的插件入口：onCreate 里 attach，并转发 onNewWant、onForeground、onBackground。
// attach 在页面加载（MoonBit 启动）之前调用，MoonBit 首帧就能用插件的通道。
export class GPUIPlugins {
  static attach(context: common.UIAbilityContext): void {
    GPUIAbility.observe(context)
    if (registry !== undefined) return
    registry = new GPUIPluginRegistry(context)
    registerGeneratedPlugins(registry)
  }

  // 返回 true 表示插件已处理这个 Want。
  static newWant(want: Want): boolean {
    for (const binding of registry?.bindings ?? []) {
      for (const listener of binding.wants) {
        if (listener(want)) return true
      }
    }
    return false
  }

  static foreground(): void {
    for (const binding of registry?.bindings ?? []) binding.foregrounds.forEach((listener) => listener())
  }

  static background(): void {
    for (const binding of registry?.bindings ?? []) binding.backgrounds.forEach((listener) => listener())
  }
}

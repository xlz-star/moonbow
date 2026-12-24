import { AbilityConstant, AbilityLifecycleCallback, common, UIAbility, Want } from '@kit.AbilityKit'
import { util } from '@kit.ArkTS'
import { fileIo } from '@kit.CoreFileKit'
import { window } from '@kit.ArkUI'
import native from 'libmoonbow.so'

// 和 @ui.Lifecycle 的顺序一致
enum Lifecycle { Active, Inactive, Background, Terminating }

const SAVED_STATE = 'moonbow.state'

let started: boolean = false
let connected: boolean = false
let observed: common.UIAbilityContext | undefined = undefined
let state: Lifecycle = Lifecycle.Inactive
// MoonBit 启动之前收到的
let restored: string = ''
let links: Array<string> = []

function report(next: Lifecycle): void {
  state = next
  if (started) native.lifecycle(next)
}

// Want 的参数可以由拉起应用的一方随便填写。保存时在沙箱里留一个随机数，恢复时对得上才认。
function ticketFile(context: common.UIAbilityContext): string { return `${context.filesDir}/${SAVED_STATE}` }

function takeTicket(context: common.UIAbilityContext): string {
  try {
    const file = ticketFile(context)
    if (!fileIo.accessSync(file)) return ''
    const ticket = fileIo.readTextSync(file)
    fileIo.unlinkSync(file)
    return ticket
  } catch (error) {
    console.warn(`GPUI: 无法读取保存状态的凭据 ${String(error)}`)
    return ''
  }
}

function writeTicket(context: common.UIAbilityContext, ticket: string): void {
  const file = fileIo.openSync(ticketFile(context),
    fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC)
  try {
    fileIo.writeSync(file.fd, ticket)
  } finally {
    fileIo.closeSync(file)
  }
}

// 应用级事件：生命周期、链接、状态恢复，用法见 docs/lifecycle.md 和 docs/links.md。EntryAbility 在
// onCreate、onNewWant、onSaveState 里调用下面三个方法，生命周期由这里自己监听。
export class GPUIAbility {
  // onCreate 里调用：放回系统保存的状态，收下启动应用的链接。
  static create(context: common.UIAbilityContext, want: Want): void {
    connected = true
    GPUIAbility.observe(context)
    try {
      // API 14 起，应用在后台被系统回收后能恢复
      context.setRestoreEnabled(true)
    } catch (error) {
      console.warn(`GPUI: 系统不支持恢复状态 ${String(error)}`)
    }
    const saved = want.parameters?.[SAVED_STATE]
    const ticket = takeTicket(context)
    if (typeof saved === 'string' && ticket.length > 0 && saved.startsWith(ticket)) {
      // 系统恢复时带着当初的 Want，里面的链接已经交付过
      restored = saved.substring(ticket.length)
    } else {
      GPUIAbility.newWant(want)
    }
  }

  // onNewWant 里，插件没有处理时调用。
  static newWant(want: Want): void {
    const url = want.uri
    if (url === undefined || url.length === 0) return
    if (started) native.openLink(url)
    else links.push(url)
  }

  // 在 onSaveState 里返回它。
  static saveState(params: Record<string, Object>): AbilityConstant.OnSaveResult {
    if (!started || observed === undefined) return AbilityConstant.OnSaveResult.ALL_AGREE
    try {
      const ticket = util.generateRandomUUID()
      writeTicket(observed, ticket)
      params[SAVED_STATE] = ticket + native.savedState()
    } catch (error) {
      console.warn(`GPUI: 无法保存状态 ${String(error)}`)
    }
    return AbilityConstant.OnSaveResult.ALL_AGREE
  }

  // 由 GPUIPlugins.attach 和 GPUIController 调用。
  static observe(context: common.UIAbilityContext): void {
    if (observed === context) return
    observed = context
    const mine = (ability: UIAbility): boolean => ability.context === observed
    const callback: AbilityLifecycleCallback = {
      onAbilityCreate(ability: UIAbility): void {},
      onWindowStageCreate(ability: UIAbility, stage: window.WindowStage): void {},
      onWindowStageActive(ability: UIAbility, stage: window.WindowStage): void {
        if (mine(ability)) report(Lifecycle.Active)
      },
      onWindowStageInactive(ability: UIAbility, stage: window.WindowStage): void {
        // 已经到后台之后才来的失焦不算回到前台
        if (mine(ability) && state === Lifecycle.Active) report(Lifecycle.Inactive)
      },
      onWindowStageDestroy(ability: UIAbility, stage: window.WindowStage): void {},
      onAbilityDestroy(ability: UIAbility): void {
        if (mine(ability)) report(Lifecycle.Terminating)
      },
      onAbilityForeground(ability: UIAbility): void {
        if (mine(ability) && state !== Lifecycle.Active) report(Lifecycle.Inactive)
      },
      onAbilityBackground(ability: UIAbility): void {
        if (mine(ability)) report(Lifecycle.Background)
      },
      onAbilityContinue(ability: UIAbility): void {}
    }
    context.getApplicationContext().on('abilityLifecycle', callback)
  }

  // GPUIController 启动 MoonBit 之后调用。页面重建时什么也不做。
  static start(context: common.UIAbilityContext): void {
    if (observed === undefined) {
      // EntryAbility 没有接入：正在加载页面，说明已经在前台
      GPUIAbility.observe(context)
      state = Lifecycle.Active
    }
    if (started) return
    started = true
    if (!connected) {
      console.warn('GPUI: EntryAbility 没有调用 GPUIAbility.create，应用收不到链接，也不能恢复状态，' +
        '接入方法见 docs/lifecycle.md')
    }
    native.restoreState(restored)
    restored = ''
    native.lifecycle(state)
    for (const url of links) native.openLink(url)
    links = []
  }
}

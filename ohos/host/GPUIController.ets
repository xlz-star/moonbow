import { FrameCallback, UIContext } from '@kit.ArkUI'
import { common, ConfigurationConstant } from '@kit.AbilityKit'
import { KeyCode } from '@kit.InputKit'
import { i18n } from '@kit.LocalizationKit'
import native from 'libgpui.so'
import { GPUIEditor } from './GPUIEditor'
import { Cancellation, GPUIMessenger } from './GPUIMessenger'
import { ChannelValue } from './GPUICodec'

const PASTE_CHANNEL = 'gpui.ohos.paste'

// 与 internal/mobile/run.mbt 的事件编号一致。断开窗口由 native.detach 同步处理。
enum Input { Active = 0, Inactive = 1, Tap = 3, Begin = 4, Move = 5, End = 6, Memory = 7 }

function keyName(code: number, shift: boolean): string {
  switch (code) {
    case KeyCode.KEYCODE_DPAD_LEFT: return 'left'
    case KeyCode.KEYCODE_DPAD_RIGHT: return 'right'
    case KeyCode.KEYCODE_DPAD_UP: return 'up'
    case KeyCode.KEYCODE_DPAD_DOWN: return 'down'
    case KeyCode.KEYCODE_MOVE_HOME: return 'home'
    case KeyCode.KEYCODE_MOVE_END: return 'end'
    case KeyCode.KEYCODE_PAGE_UP: return 'pageup'
    case KeyCode.KEYCODE_PAGE_DOWN: return 'pagedown'
    case KeyCode.KEYCODE_ESCAPE: return 'escape'
    case KeyCode.KEYCODE_TAB: return 'tab'
    case KeyCode.KEYCODE_SPACE: return 'space'
    case KeyCode.KEYCODE_NUMPAD_ENTER:
    case KeyCode.KEYCODE_ENTER: return 'enter'
    case KeyCode.KEYCODE_DEL: return 'backspace'
    case KeyCode.KEYCODE_FORWARD_DEL: return 'delete'
    case KeyCode.KEYCODE_MINUS: return '-'
    case KeyCode.KEYCODE_EQUALS: return shift ? '+' : '='
    case KeyCode.KEYCODE_PLUS: return '+'
  }
  if (code >= KeyCode.KEYCODE_A && code <= KeyCode.KEYCODE_Z) {
    return String.fromCharCode(97 + code - KeyCode.KEYCODE_A)
  }
  return ''
}

class DisplayFrame extends FrameCallback {
  private controller: GPUIController
  constructor(controller: GPUIController) {
    super()
    this.controller = controller
  }
  onFrame(time: number): void { this.controller.draw(time) }
}

let current: GPUIController | undefined = undefined
let foreground: boolean = true

function wake(): void { current?.request() }
function receive(kind: number, token: bigint, name: string, method: string, data: Uint8Array): void {
  GPUIMessenger.shared().receive(kind, token, name, method, data)
}

// XComponentController 和 FrameCallback 均在 UI 线程运行，EGL 上下文不跨线程。
export class GPUIController extends XComponentController {
  readonly background: number
  private ui: UIContext
  private context: common.UIAbilityContext
  private editor: GPUIEditor
  private callback: DisplayFrame = new DisplayFrame(this)
  private surface: string = ''
  private visible: boolean = false
  private active: boolean = false
  private queued: boolean = false
  private timer: number = -1
  private width: number = 0
  private height: number = 0
  private traits: number = 0
  private showOnTap: boolean = false
  private pointer: number = -1
  private suppressTap: boolean = false
  private scrolling: boolean = false
  private anchorX: number = 0
  private anchorY: number = 0
  private x: number = 0
  private y: number = 0
  private vx: number = 0
  private vy: number = 0
  private time: number = 0

  constructor(ui: UIContext) {
    super()
    this.ui = ui
    this.context = ui.getHostContext() as common.UIAbilityContext
    this.editor = new GPUIEditor(this.context)
    this.background = native.start(wake, receive)
    GPUIMessenger.shared().started()
  }

  static foreground(value: boolean): void {
    foreground = value
    current?.updateActive()
  }

  static configurationChanged(): void { current?.configure() }
  static memoryWarning(): void {
    if (current && !current.active) native.event(Input.Memory, 0, 0, 0, 0)
  }

  setVisible(value: boolean): void {
    this.visible = value
    this.updateActive()
  }

  private configure(): void {
    const dark = this.context.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK
    this.traits = (dark ? 1 : 0) | (i18n.isRTL(i18n.System.getSystemLanguage()) ? 4 : 0)
    this.request()
  }

  onSurfaceCreated(id: string): void {
    current?.close()
    native.attach(BigInt(id), (focus: number, text: string | null, start: number, end: number,
      reset: boolean, x: number, y: number, height: number) => {
      this.editor.sync(focus, text, start, end, reset, x, y, height)
      if (focus >= 0 && this.showOnTap) this.editor.show()
    }, () => this.editor.clipboardText(), (text: string) => this.editor.setClipboardText(text))
    current = this
    GPUIMessenger.shared().setMessageHandler(PASTE_CHANNEL,
      (_: ChannelValue, token: Cancellation) => this.editor.requestPaste(this.ui, token))
    this.surface = id
    this.configure()
  }

  onSurfaceChanged(id: string, rect: SurfaceRect): void {
    if (this.surface !== id) return
    this.stopScroll()
    this.width = Math.round(rect.surfaceWidth)
    this.height = Math.round(rect.surfaceHeight)
    this.updateActive()
    this.request()
  }

  geometry(area: Area): void {
    const origin = area.globalPosition
    this.editor.geometry(this.ui.vp2px(Number(origin.x)), this.ui.vp2px(Number(origin.y)), this.ui.vp2px(1))
  }

  onSurfaceDestroyed(id: string): void {
    if (this.surface === id) this.close()
  }

  close(): void {
    if (current !== this) return
    GPUIMessenger.shared().setMessageHandler(PASTE_CHANNEL, null)
    this.width = this.height = 0
    this.updateActive()
    this.editor.sync(-1, '', 0, 0, true, 0, 0, 0)
    native.detach()
    current = undefined
    this.surface = ''
  }

  private updateActive(): void {
    const active = this.visible && foreground && this.width > 0 && this.height > 0
    if (this.active === active) return
    this.active = active
    if (!active) {
      this.stopScroll()
      this.cancelTimer()
      this.showOnTap = false
    }
    this.editor.setActive(active)
    native.event(active ? Input.Active : Input.Inactive, 0, 0, 0, 0)
    GPUIMessenger.shared().setActive(active)
    if (active) this.configure()
  }

  private cancelTimer(): void {
    if (this.timer >= 0) {
      clearTimeout(this.timer)
      this.timer = -1
    }
  }

  request(): void {
    if (!this.active || this.queued) return
    this.cancelTimer()
    this.queued = true
    this.ui.postFrameCallback(this.callback)
  }

  draw(time: number): void {
    this.queued = false
    if (!this.active) return
    if (this.scrolling && this.pointer < 0) {
      // 速度按秒指数衰减，积分得到本帧位移，避免不同刷新率改变惯性距离。
      const dt = Math.max(0, (time - this.time) / 1e9)
      const decay = Math.exp(-5 * dt)
      this.time = time
      this.move(this.vx * (1 - decay) / 5, this.vy * (1 - decay) / 5)
      this.vx *= decay
      this.vy *= decay
      if (Math.hypot(this.vx, this.vy) < 12) this.stopScroll()
    }
    const delay = native.frame(this.width, this.height, this.ui.vp2px(1), this.traits)
    this.showOnTap = false
    if (delay === 0 || (this.scrolling && this.pointer < 0)) this.request()
    else if (delay > 0 && !this.queued) {
      this.timer = setTimeout(() => this.request(), Math.min(2147483647, Math.ceil(delay)))
    }
  }

  key(event: KeyEvent): boolean {
    if (!this.active || event.type !== KeyType.Down) return false
    let flags = 0
    if (event.getModifierKeyState?.(['ctrl'])) flags |= 1
    if (event.getModifierKeyState?.(['alt'])) flags |= 2
    if (event.getModifierKeyState?.(['shift'])) flags |= 4
    const name = keyName(event.keyCode, (flags & 4) !== 0)
    if (name === 'v' && flags === 1) return this.editor.paste()
    return name.length > 0 && native.key(name, flags)
  }

  private move(dx: number, dy: number): void {
    if (dx !== 0 || dy !== 0) native.event(Input.Move, this.anchorX, this.anchorY, dx, dy)
  }

  private stopScroll(): void {
    this.pointer = -1
    if (this.scrolling) {
      this.scrolling = false
      native.event(Input.End, this.anchorX, this.anchorY, 0, 0)
      this.request()
    }
  }

  touch(event: TouchEvent): void {
    if (!this.active) return
    if (event.touches.length > 1 || event.type === TouchType.Cancel || event.changedTouches.length === 0) {
      this.stopScroll()
      return
    }
    const touch = event.changedTouches[0]
    if (event.type === TouchType.Down) {
      this.suppressTap = this.scrolling
      this.stopScroll()
      this.pointer = touch.id
      this.anchorX = this.x = touch.x
      this.anchorY = this.y = touch.y
      this.vx = this.vy = 0
      this.time = event.timestamp
      return
    }
    if (this.pointer !== touch.id) return
    const dx = touch.x - this.x
    const dy = touch.y - this.y
    if (!this.scrolling && Math.hypot(dx, dy) > 8) {
      this.scrolling = true
      native.event(Input.Begin, this.anchorX, this.anchorY, 0, 0)
    }
    if (this.scrolling) {
      this.move(dx, dy)
      const dt = (event.timestamp - this.time) / 1e9
      if (dt > 0 && (dx !== 0 || dy !== 0 || dt > 0.06)) {
        const weight = 1 - Math.exp(-dt * 40)
        this.vx += weight * (dx / dt - this.vx)
        this.vy += weight * (dy / dt - this.vy)
      }
      this.time = event.timestamp
      this.x = touch.x
      this.y = touch.y
    }
    if (event.type === TouchType.Up) {
      this.pointer = -1
      if (this.scrolling) {
        if (Math.hypot(this.vx, this.vy) < 50) this.stopScroll()
      } else if (!this.suppressTap) {
        this.showOnTap = true
        native.event(Input.Tap, touch.x, touch.y, 0, 0)
      }
    }
    this.request()
  }
}

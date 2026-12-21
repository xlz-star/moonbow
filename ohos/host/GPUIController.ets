import { FrameCallback, UIContext } from '@kit.ArkUI'
import { common, ConfigurationConstant } from '@kit.AbilityKit'
import { KeyCode } from '@kit.InputKit'
import { i18n } from '@kit.LocalizationKit'
import native from 'libgpui.so'
import { GPUIEditor } from './GPUIEditor'
import { Cancellation, GPUIMessenger } from './GPUIMessenger'
import { ChannelValue } from './GPUICodec'
import { GPUITouch, Input } from './GPUITouch'

const PASTE_CHANNEL = 'gpui.ohos.paste'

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
  private readonly gestures: GPUITouch = new GPUITouch(
    (kind: Input, x: number, y: number, dx: number, dy: number) => {
      if (kind === Input.Tap) this.showOnTap = true
      return native.event(kind, x, y, dx, dy)
    }, () => this.request())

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
      reset: boolean, x: number, y: number, height: number, options: number) => {
      this.editor.sync(focus, text, start, end, reset, x, y, height, options)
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
    this.gestures.cancel()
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
    this.editor.sync(-1, '', 0, 0, true, 0, 0, 0, 0)
    native.detach()
    current = undefined
    this.surface = ''
  }

  private updateActive(): void {
    const active = this.visible && foreground && this.width > 0 && this.height > 0
    if (this.active === active) return
    this.active = active
    if (!active) {
      this.gestures.cancel()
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
    this.gestures.advance(time)
    const delay = native.frame(this.width, this.height, this.ui.vp2px(1), this.traits)
    this.showOnTap = false
    if (delay === 0 || this.gestures.coasting) this.request()
    else if (delay > 0 && !this.queued) {
      this.timer = setTimeout(() => this.request(), Math.min(2147483647, Math.ceil(delay)))
    }
  }

  back(): boolean {
    if (!this.active) return false
    this.gestures.cancel()
    const handled = native.event(Input.Back, 0, 0, 0, 0)
    if (handled) this.request()
    return handled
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

  touch(event: TouchEvent): void {
    if (this.active) this.gestures.touch(event)
  }
}

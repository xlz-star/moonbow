import { AnimatorResult, FrameCallback, KeyboardAvoidMode, UIContext, window } from '@kit.ArkUI'
import { common, ConfigurationConstant } from '@kit.AbilityKit'
import { accessibility } from '@kit.AccessibilityKit'
import { KeyCode } from '@kit.InputKit'
import { i18n } from '@kit.LocalizationKit'
import native from 'libmoonbow.so'
import { GPUIAbility } from './GPUIAbility'
import { GPUIEditor } from './GPUIEditor'
import { hasPlainText } from './GPUIPaste'
import { Cancellation, GPUIMessenger } from './GPUIMessenger'
import { ChannelValue } from './GPUICodec'
import { GPUIPlatformViews } from './GPUIPlatformViews'
import { GPUITouch, Input } from './GPUITouch'

// 页面里 XComponent 的 id：读屏取画布的屏幕位置时用
export const GPUI_COMPONENT_ID = 'gpui'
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

// 窗口底色（0xAARRGGBB）。框架用 Window::set_background 换色时更新；页面把它放进 @State，
// XComponent 的底色就随之刷新。
@Observed
export class GPUIAppearance {
  background: number

  constructor(background: number) {
    this.background = background
  }
}

// XComponentController 和 FrameCallback 均在 UI 线程运行，EGL 上下文不跨线程。
export class GPUIController extends XComponentController {
  readonly appearance: GPUIAppearance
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
  private motionProbe?: AnimatorResult
  // 画布铺满屏幕时的窗口，读避让区用；没打开 edge_to_edge 时没有
  private fullScreen?: window.Window
  private readonly avoidListener: () => void = (): void => this.pushInsets()
  private showOnTap: boolean = false
  private readonly gestures: GPUITouch = new GPUITouch(
    (kind: Input, x: number, y: number, dx: number, dy: number) => {
      if (kind === Input.Tap) this.showOnTap = true
      return native.event(kind, x, y, dx, dy)
    },
    (phase: number, id: number, x: number, y: number, time: number, more: boolean) =>
      native.pointer(phase, id, x, y, time, more),
    () => this.request())
  private observingAccessibility: boolean = false
  private readonly accessibilityListener: (enabled: boolean) => void =
    (enabled: boolean): void => this.setAccessibility(enabled)

  constructor(ui: UIContext) {
    super()
    this.ui = ui
    this.context = ui.getHostContext() as common.UIAbilityContext
    // MoonBit 在 start 里启动，main 里就可能读取应用资源（assets 包）
    native.resources(this.context.resourceManager)
    this.editor = new GPUIEditor(this.context)
    // MoonBit 在 start 里启动，main 里就可能读取应用目录（paths 包）
    native.directories(this.context.filesDir, this.context.cacheDir, this.context.tempDir)
    this.appearance = new GPUIAppearance(native.start(wake, receive))
    this.applyWindowColors(this.appearance.background)
    if (native.edgeToEdge()) this.fillScreen()
    GPUIMessenger.shared().started()
    GPUIAbility.start(this.context)
    // 原生视图的同步随每帧到达；读屏动作到达前要让随后的聚焦弹出键盘
    native.bind((json: string) => GPUIPlatformViews.shared().sync(json), () => { this.showOnTap = true },
      (kind: number, width: number, height: number) => this.nativeSurface(kind, width, height),
      (color: number) => {
        this.appearance.background = color
        this.applyWindowColors(color)
      })
  }

  // 应用用 edge_to_edge 启动：画布铺到系统栏后面。
  private fillScreen(): void {
    const name = this.ui.getWindowName()
    if (name === undefined) return
    try {
      const target = window.findWindow(name)
      target.setWindowLayoutFullScreen(true).catch((error: Error) => {
        console.warn(`GPUI: 无法让画布铺满屏幕 ${String(error)}`)
      })
      this.fullScreen = target
    } catch (error) {
      console.warn(`GPUI: 无法让画布铺满屏幕 ${String(error)}`)
    }
  }

  // 系统栏、挖孔和键盘占住的尺寸交给框架。避让区的单位是 px，框架要 vp。
  private pushInsets(): void {
    const target = this.fullScreen
    if (target === undefined) return
    const edges: window.AvoidAreaType[] = [window.AvoidAreaType.TYPE_SYSTEM, window.AvoidAreaType.TYPE_CUTOUT,
      window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR]
    let top = 0
    let right = 0
    let bottom = 0
    let left = 0
    try {
      for (const type of edges) {
        const area = target.getWindowAvoidArea(type)
        if (!area.visible) continue
        top = Math.max(top, area.topRect.height)
        right = Math.max(right, area.rightRect.width)
        bottom = Math.max(bottom, area.bottomRect.height)
        left = Math.max(left, area.leftRect.width)
      }
      const keyboard = target.getWindowAvoidArea(window.AvoidAreaType.TYPE_KEYBOARD).bottomRect.height
      const scale = this.ui.vp2px(1)
      native.insets(top / scale, right / scale, bottom / scale, left / scale, keyboard / scale)
    } catch (error) {
      console.warn(`GPUI: 无法读取窗口避让区 ${String(error)}`)
    }
  }

  private observeInsets(observe: boolean): void {
    try {
      if (observe) this.fullScreen?.on('avoidAreaChange', this.avoidListener)
      else this.fullScreen?.off('avoidAreaChange', this.avoidListener)
    } catch (error) {
      console.warn(`GPUI: 无法订阅窗口避让区 ${String(error)}`)
    }
  }

  // 窗口底色铺在状态栏和导航条后面，系统栏文字的明暗按底色的亮度换：深底色用浅色文字，浅底色用
  // 深色文字。应用用 Window::set_system_bars 指定过的那一栏听应用的。
  private applyWindowColors(argb: number): void {
    const name = this.ui.getWindowName()
    if (name === undefined) return
    const alpha = (argb >>> 24) & 0xFF
    const red = (argb >>> 16) & 0xFF
    const green = (argb >>> 8) & 0xFF
    const blue = argb & 0xFF
    const hex = (value: number): string => (value < 16 ? '0' : '') + value.toString(16)
    // 和底色合成到白色上再算亮度，半透明的深色底在系统栏里仍然偏亮
    const mix = (value: number): number => Math.round((value * alpha + 255 * (255 - alpha)) / 255)
    const luma = 0.299 * mix(red) + 0.587 * mix(green) + 0.114 * mix(blue)
    const icons = native.systemBars()
    const content = (chosen: number): string =>
      (chosen === 0 ? luma < 128 : chosen === 1) ? '#FFFFFF' : '#000000'
    try {
      const target = window.findWindow(name)
      target.setWindowBackgroundColor(`#${hex(alpha)}${hex(red)}${hex(green)}${hex(blue)}`)
      target.setWindowSystemBarProperties({
        statusBarContentColor: content(Math.floor(icons / 3)), navigationBarContentColor: content(icons % 3)
      })
    } catch (error) {
      console.warn(`GPUI: 无法设置窗口底色和系统栏 ${String(error)}`)
    }
  }

  // 当前的窗口底色。不是响应式的：要随 Window::set_background 刷新页面，读 `appearance`。
  get background(): number { return this.appearance.background }

  // XComponent 带 libraryname 时表面事件来自原生回调（见 native.bind），转成控制器的表面回调。
  // 首次布局只触发创建，所以创建之后立刻带着尺寸走一遍尺寸变化。
  private nativeSurface(kind: number, width: number, height: number): void {
    const rect: SurfaceRect = { surfaceWidth: width, surfaceHeight: height }
    if (kind === 0) {
      const id = this.getXComponentSurfaceId()
      this.onSurfaceCreated(id)
      this.onSurfaceChanged(id, rect)
    } else if (kind === 1) {
      this.onSurfaceChanged(this.getXComponentSurfaceId(), rect)
    } else {
      // 销毁时用创建时记下的编号，ArkUI 此时可能已经取不到表面
      this.onSurfaceDestroyed(this.surface)
    }
  }

  static foreground(value: boolean): void {
    foreground = value
    current?.updateActive()
  }

  static configurationChanged(): void { current?.configure() }
  static memoryWarning(): void {
    if (current) native.event(Input.Memory, current.active ? 1 : 0, 0, 0, 0)
  }

  setVisible(value: boolean): void {
    this.visible = value
    // 页面在 aboutToAppear 里设的是 RESIZE，那样键盘弹出时画布会变矮
    if (value && this.fullScreen !== undefined) this.ui.setKeyboardAvoidMode(KeyboardAvoidMode.NONE)
    this.updateActive()
  }

  private configure(): void {
    const dark = this.context.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK
    this.traits = (this.traits & 2) | (dark ? 1 : 0)
    this.checkMotion()
    // 系统语言偏好从高到低，界面语言、kit 文案和布局方向都由框架按它决定
    let languages: string[]
    try {
      languages = i18n.System.getPreferredLanguageList()
    } catch (error) {
      languages = [i18n.System.getSystemLanguage()]
    }
    native.locale(languages.join(','))
    // 系统设置里的字体大小。应用要在 AppScope 的 configuration.json 里声明 followSystem，否则始终是 1
    native.textScale(this.context.config.fontSizeScale ?? 1)
    this.pushInsets()
    this.request()
  }

  // 系统设置“辅助功能 > 过渡动画”。SDK 没有给三方应用查询它的接口，settings 里的动画缩放常量已废弃，
  // 也不随它变。关掉时 ArkUI 的动画第一帧就到终点，所以放一个动画，看第一帧走到哪里就取消。
  // 时长取得很长，启动时卡一下也不会被当成关掉。
  private checkMotion(): void {
    this.motionProbe?.cancel()
    const probe = this.ui.createAnimator({
      duration: 60000, easing: 'linear', delay: 0, fill: 'forwards', direction: 'normal', iterations: 1,
      begin: 0, end: 1
    })
    probe.onFrame = (value: number): void => {
      if (this.motionProbe !== probe) return
      this.motionProbe = undefined
      probe.cancel()
      const reduced = value >= 1 ? 2 : 0
      if ((this.traits & 2) === reduced) return
      this.traits = (this.traits & 1) | reduced
      this.request()
    }
    this.motionProbe = probe
    probe.play()
  }

  // 系统读屏（无障碍服务）开关：开启时框架开始生成语义树，经 XComponent 的无障碍 provider 交给系统
  private setAccessibility(enabled: boolean): void {
    const available = native.accessibility(enabled)
    if (enabled && !available) {
      console.warn('GPUI: XComponent 没有交出无障碍 provider，读屏看不到画布。XComponent 要写 libraryname: \'moonbow\'')
    }
    this.request()
  }

  private observeAccessibility(): void {
    if (this.observingAccessibility) return
    try {
      accessibility.on('accessibilityStateChange', this.accessibilityListener)
      this.observingAccessibility = true
      this.setAccessibility(accessibility.isOpenAccessibilitySync())
    } catch (error) {
      console.warn(`GPUI: 无法订阅无障碍状态 ${String(error)}`)
    }
  }

  private stopAccessibility(): void {
    if (!this.observingAccessibility) return
    this.observingAccessibility = false
    try {
      accessibility.off('accessibilityStateChange', this.accessibilityListener)
    } catch (error) {
      console.warn(`GPUI: 无法取消订阅无障碍状态 ${String(error)}`)
    }
    native.accessibility(false)
  }

  onSurfaceCreated(id: string): void {
    current?.close()
    native.attach(BigInt(id), (focus: number, text: string | null, start: number, end: number,
      reset: boolean, x: number, y: number, height: number, options: number) => {
      this.editor.sync(focus, text, start, end, reset, x, y, height, options)
      if (focus >= 0 && this.showOnTap) this.editor.show()
    }, () => this.editor.clipboardText(), (text: string) => this.editor.setClipboardText(text), () => hasPlainText())
    current = this
    GPUIMessenger.shared().setMessageHandler(PASTE_CHANNEL,
      (_: ChannelValue, token: Cancellation) => this.editor.requestPaste(this.ui, token))
    this.surface = id
    this.observeInsets(true)
    this.configure()
    this.observeAccessibility()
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
    const scale = this.ui.vp2px(1)
    this.editor.geometry(this.ui.vp2px(Number(origin.x)), this.ui.vp2px(Number(origin.y)), scale)
    const views = GPUIPlatformViews.shared()
    views.scale = scale
    views.originX = Number(origin.x)
    views.originY = Number(origin.y)
    // 读屏要的是屏幕坐标（px）。取不到组件时退回窗口坐标，窗口不在屏幕原点时会有偏移
    try {
      const info = this.ui.getComponentUtils().getRectangleById(GPUI_COMPONENT_ID)
      native.accessibilityGeometry(info.screenOffset.x, info.screenOffset.y, scale)
    } catch (error) {
      native.accessibilityGeometry(this.ui.vp2px(Number(origin.x)), this.ui.vp2px(Number(origin.y)), scale)
    }
  }

  onSurfaceDestroyed(id: string): void {
    if (this.surface === id) this.close()
  }

  close(): void {
    if (current !== this) return
    GPUIMessenger.shared().setMessageHandler(PASTE_CHANNEL, null)
    this.stopAccessibility()
    this.observeInsets(false)
    this.motionProbe?.cancel()
    this.motionProbe = undefined
    GPUIPlatformViews.shared().reset()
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
    // 不在前台时收不到松开，框架自己补发
    this.held.clear()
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
    // 键盘开着时，返回只收键盘
    if (this.editor.hideKeyboard()) return true
    const handled = native.event(Input.Back, 0, 0, 0, 0)
    if (handled) this.request()
    return handled
  }

  // 外接键盘按着的键：按住时系统反复送按下，不带重复标志
  private held: Set<number> = new Set()

  key(event: KeyEvent): boolean {
    if (!this.active || (event.type !== KeyType.Down && event.type !== KeyType.Up)) return false
    const up = event.type === KeyType.Up
    const repeated = !up && this.held.has(event.keyCode)
    if (up) this.held.delete(event.keyCode)
    else this.held.add(event.keyCode)
    let flags = 0
    if (event.getModifierKeyState?.(['ctrl'])) flags |= 1
    if (event.getModifierKeyState?.(['alt'])) flags |= 2
    if (event.getModifierKeyState?.(['shift'])) flags |= 4
    const name = keyName(event.keyCode, (flags & 4) !== 0)
    if (name === 'v' && flags === 1 && !up) return this.editor.paste()
    // 位的含义见 internal/mobile/input.mbt 的 key；第 8 位起是键码
    flags |= 64 | (repeated ? 16 : 0) | (up ? 32 : 0) | (event.keyCode << 8)
    return name.length > 0 && native.key(name, flags)
  }

  touch(event: TouchEvent): void {
    if (this.active) this.gestures.touch(event)
  }
}

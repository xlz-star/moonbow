import { KeyboardAvoidMode } from '@kit.ArkUI'
import { GPUI_COMPONENT_ID, GPUIAppearance, GPUIController } from '../gpui/GPUIController'
import { GPUIPlatformViewLayer } from '../gpui/GPUIPlatformViews'

@Entry
@Component
struct Index {
  private controller: GPUIController = new GPUIController(this.getUIContext())
  // 窗口底色：框架用 Window::set_background 换色时，XComponent 的底色随之刷新
  @State appearance: GPUIAppearance = this.controller.appearance

  aboutToAppear(): void { this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE) }
  onPageShow(): void { this.controller.setVisible(true) }
  onPageHide(): void { this.controller.setVisible(false) }
  onBackPress(): boolean { return this.controller.back() }
  aboutToDisappear(): void { this.controller.close() }

  build() {
    Stack() {
      // 触摸和按键事件挂在包住画布的容器上：XComponent 带 libraryname 时，它自己的 onTouch、
      // onKeyEvent 不会触发，事件冒泡到容器仍然照常，坐标和画布一致
      Stack() {
        // libraryname 让 ArkUI 以 XComponent 的身份加载 libmoonbow.so，模块初始化时拿到读屏要用的
        // 无障碍 provider；去掉它画面照常，但读屏看不到画布
        XComponent({ id: GPUI_COMPONENT_ID, type: XComponentType.SURFACE, libraryname: 'moonbow',
          controller: this.controller })
          .id(GPUI_COMPONENT_ID)
          .width('100%')
          .height('100%')
          .backgroundColor(this.appearance.background)
          .focusable(true)
          .defaultFocus(true)
          .focusOnTouch(true)
          .onAreaChange((previous: Area, area: Area) => this.controller.geometry(area))
      }
      .width('100%')
      .height('100%')
      .onTouch((event: TouchEvent) => this.controller.touch(event))
      .onKeyEvent((event: KeyEvent): boolean => this.controller.key(event))
      // 原生视图（WebView 等）叠在画布之上，应用在 Services.ets 里按 kind 注册
      GPUIPlatformViewLayer()
    }
    .width('100%')
    .height('100%')
  }
}

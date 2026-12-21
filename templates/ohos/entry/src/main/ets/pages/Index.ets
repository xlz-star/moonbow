import { KeyboardAvoidMode } from '@kit.ArkUI'
import { GPUIController } from '../gpui/GPUIController'

@Entry
@Component
struct Index {
  private controller: GPUIController = new GPUIController(this.getUIContext())

  aboutToAppear(): void { this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE) }
  onPageShow(): void { this.controller.setVisible(true) }
  onPageHide(): void { this.controller.setVisible(false) }
  onBackPress(): boolean { return this.controller.back() }
  aboutToDisappear(): void { this.controller.close() }

  build() {
    Stack() {
      XComponent({ type: XComponentType.SURFACE, controller: this.controller })
        .width('100%')
        .height('100%')
        .backgroundColor(this.controller.background)
        .focusable(true)
        .defaultFocus(true)
        .focusOnTouch(true)
        .onAreaChange((previous: Area, area: Area) => this.controller.geometry(area))
        .onTouch((event: TouchEvent) => this.controller.touch(event))
        .onKeyEvent((event: KeyEvent): boolean => this.controller.key(event))
    }
    .width('100%')
    .height('100%')
  }
}

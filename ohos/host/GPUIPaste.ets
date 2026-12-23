import { ComponentContent, UIContext } from '@kit.ArkUI'
import { BusinessError, pasteboard } from '@kit.BasicServicesKit'
import { Cancellation } from './GPUIMessenger'

// 只问类型，不需要读剪贴板的权限。
export function hasPlainText(): boolean {
  try {
    return pasteboard.getSystemPasteboard().hasDataType(pasteboard.MIMETYPE_TEXT_PLAIN)
  } catch (error) {
    console.warn(`GPUI 剪贴板查询失败，错误码 ${(error as BusinessError).code}`)
    return false
  }
}

// 快捷键和安全控件都只接受纯文本。是否申请权限由各自的入口决定。
export function readPlainText(): string | BusinessError {
  try {
    const board = pasteboard.getSystemPasteboard()
    if (!board.hasDataType(pasteboard.MIMETYPE_TEXT_PLAIN)) return ''
    return board.getDataSync().getPrimaryText() ?? ''
  } catch (error) {
    return error as BusinessError
  }
}

@Builder
function pasteContent(dialog: PasteDialog) {
  Row() {
    PasteButton()
      .onClick((_: ClickEvent, result: PasteButtonOnClickResult) => dialog.click(result))
  }
  .padding(16)
  .justifyContent(FlexAlign.Center)
}

// 一个弹窗只对应一次请求。系统授权仅供本次点击使用，不能等 MoonBit 再读剪贴板。
export class PasteDialog {
  private readonly token: Cancellation
  private finish?: (text: string | null) => void

  constructor(token: Cancellation) {
    this.token = token
  }

  click(result: PasteButtonOnClickResult): void {
    const finish = this.finish
    if (!finish) return
    this.finish = undefined
    let text: string | null = null
    if (result === PasteButtonOnClickResult.SUCCESS && !this.token.cancelled) {
      const value = readPlainText()
      if (typeof value === 'string') {
        text = value || null
      } else {
        console.warn(`GPUI 安全粘贴读取失败，错误码 ${value.code}`)
      }
    }
    finish(text)
  }

  cancel(): void {
    this.finish?.(null)
    this.finish = undefined
  }

  async open(ui: UIContext): Promise<string | null> {
    const prompt = ui.getPromptAction()
    const content = new ComponentContent(ui, wrapBuilder(pasteContent), this)
    const reply = new Promise<string | null>((resolve) => { this.finish = resolve })
    this.token.onCancel(() => this.cancel())
    let closing = false
    try {
      await prompt.openCustomDialog(content, {
        focusable: false,
        autoCancel: true,
        onWillDisappear: () => {
          closing = true
          this.cancel()
        },
        onDidDisappear: () => content.dispose()
      })
    } catch (error) {
      content.dispose()
      throw error as Error
    }
    // 打开期间可能已取消。等弹窗可关闭后再处理，不让退场动画延迟交付。
    const text = await reply
    if (!closing) {
      prompt.closeCustomDialog(content).catch((error: BusinessError) => {
        console.warn(`GPUI 粘贴弹窗关闭失败，错误码 ${error.code}`)
      })
    }
    return text
  }
}

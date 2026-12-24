import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit'
import { UIContext, window } from '@kit.ArkUI'
import { BusinessError, pasteboard } from '@kit.BasicServicesKit'
import { inputMethod } from '@kit.IMEKit'
import native from 'libmoonbow.so'
import { Cancellation } from './GPUIMessenger'
import { PasteDialog, readPlainText } from './GPUIPaste'

const READ_PASTEBOARD: Permissions = 'ohos.permission.READ_PASTEBOARD'

// 与 internal/mobile/input.mbt 的 keyboard_flags 对应。
const NUMBER = 1
const DONE = 2
const ONE_TIME_CODE = 4
const EMAIL = 8
const PASSWORD = 16
const NEXT = 32
const NEWLINE = 64
const URL_INPUT = 128
const DECIMAL = 256

function inputType(options: number): inputMethod.TextInputType {
  if (options & PASSWORD) return inputMethod.TextInputType.VISIBLE_PASSWORD
  if (options & NUMBER) return inputMethod.TextInputType.NUMBER
  if (options & DECIMAL) return inputMethod.TextInputType.NUMBER_DECIMAL
  if (options & URL_INPUT) return inputMethod.TextInputType.URL
  if (options & ONE_TIME_CODE) return inputMethod.TextInputType.ONE_TIME_CODE
  if (options & EMAIL) return inputMethod.TextInputType.EMAIL_ADDRESS
  if (options & NEWLINE) return inputMethod.TextInputType.MULTILINE
  return (options & (DONE | NEXT)) ? inputMethod.TextInputType.TEXT : inputMethod.TextInputType.MULTILINE
}

function enterType(options: number): inputMethod.EnterKeyType {
  if (options & NEXT) return inputMethod.EnterKeyType.NEXT
  if (options & DONE) return inputMethod.EnterKeyType.DONE
  return inputMethod.EnterKeyType.NEWLINE
}

// MoonBit 和 IME 都以 UTF-16 计数。编辑范围向外取整，限长查询向内取整。
function boundary(text: string, index: number, right: boolean): number {
  if (index <= 0) return 0
  if (index >= text.length) return text.length
  const unit = text.charCodeAt(index)
  if (unit >= 0xDC00 && unit <= 0xDFFF) return index + (right ? 1 : -1)
  return index
}

export class GPUIEditor {
  private readonly context?: common.UIAbilityContext
  private active: boolean = false
  private focus: number = -1
  private options: number = 0
  private text: string = ''
  private start: number = 0
  private end: number = 0
  private markStart: number = -1
  private markEnd: number = -1
  private x: number = 0
  private y: number = 0
  private height: number = 0
  private originX: number = 0
  private originY: number = 0
  private scale: number = 1

  // 控制器由进程共享。旧 attach、选区通知和 detach 必须先结束，新连接才能接管。
  private static pending: Promise<void> = Promise.resolve()
  private readonly ime: inputMethod.InputMethodController = inputMethod.getController()
  private generation: number = 0
  private attached: number = -1
  private unsubscribe?: () => void
  private queued: boolean = false
  private visible: boolean = true
  // 软键盘此刻显示在屏幕上
  private keyboardShown: boolean = false
  private showRequested: boolean = false
  private selectionDirty: boolean = false
  private cursorDirty: boolean = false
  private pasteAction: boolean = false
  private pasteDialog?: PasteDialog
  private requesting: boolean = false
  private revision: number = 0

  constructor(context?: common.UIAbilityContext) {
    this.context = context
  }

  sync(focus: number, text: string | null, start: number, end: number, reset: boolean,
    x: number, y: number, height: number, options: number): void {
    const changed = focus !== this.focus || options !== this.options
    const selection = text !== null || start !== this.start || end !== this.end
    const caret = x !== this.x || y !== this.y || height !== this.height
    if (!changed && !reset && !selection && !caret) return
    if (changed) this.visible = true
    if (changed || reset) {
      this.generation++
      this.markStart = this.markEnd = -1
    }
    this.focus = focus
    this.options = options
    if (text !== null) this.text = text
    this.start = start
    this.end = end
    this.x = x
    this.y = y
    this.height = height
    if (selection || changed || reset) {
      this.pasteDialog?.cancel()
      this.revision++
      this.selectionDirty = true
    }
    if (caret) this.cursorDirty = true
    if (this.active) this.schedule()
  }

  setActive(active: boolean): void {
    if (this.active === active) return
    this.active = active
    this.generation++
    if (!active) {
      this.pasteDialog?.cancel()
      this.finish()
    }
    if (this.focus >= 0) this.schedule()
  }

  geometry(originX: number, originY: number, scale: number): void {
    this.originX = originX
    this.originY = originY
    this.scale = scale
    // 浮窗平移时，视图在窗口内的位置可能保持不变。
    if (this.active && this.focus >= 0) {
      this.cursorDirty = true
      this.schedule()
    }
  }

  show(): void {
    if (!this.active || this.focus < 0) return
    this.visible = true
    this.showRequested = true
    this.schedule()
  }

  // 软键盘开着时收起它，返回 true。系统返回键要先收键盘：这里是应用自己接的输入法会话，
  // 系统不会替它处理返回。
  hideKeyboard(): boolean {
    if (!this.keyboardShown) return false
    this.keyboardShown = false
    this.visible = false
    this.ime.hideTextInput().catch((error: BusinessError) => {
      console.warn(`GPUI 收起键盘失败，错误码 ${error.code}`)
    })
    return true
  }

  private cursor(props?: window.WindowProperties): inputMethod.CursorInfo {
    const left = this.originX + (props?.windowRect.left ?? 0)
    const top = this.originY + (props?.windowRect.top ?? 0)
    return {
      left: Math.max(0, Math.round(left + this.x * this.scale)),
      top: Math.max(0, Math.round(top + this.y * this.scale)),
      width: Math.max(1, Math.round(this.scale)),
      height: Math.max(1, Math.round(this.height * this.scale))
    }
  }

  private schedule(): void {
    if (this.queued) return
    this.queued = true
    GPUIEditor.pending = GPUIEditor.pending.then(() => this.flush())
  }

  private async flush(): Promise<void> {
    this.queued = false
    if (this.attached >= 0 && this.attached !== this.generation) await this.detach()
    if (!this.active || this.focus < 0) return
    const id = this.generation
    const opening = this.attached < 0
    const showing = this.showRequested && !opening
    try {
      if (opening) {
        this.showRequested = false
        this.selectionDirty = true
        this.cursorDirty = false
        await this.attach(id)
        if (this.attached !== id) return
      } else if (showing) {
        this.showRequested = false
        await this.ime.showTextInput(inputMethod.RequestKeyboardReason.TOUCH)
      }
      if (id === this.generation && this.selectionDirty) {
        this.selectionDirty = false
        // 选区以 UTF-16 计数，传等长遮罩，避免向输入法交付密码原文。
        const context = (this.options & PASSWORD) ? '•'.repeat(this.text.length) : this.text
        await this.ime.changeSelection(context, this.start, this.end)
      }
      if (id === this.generation && this.cursorDirty) {
        this.cursorDirty = false
        const props = this.context?.windowStage.getMainWindowSync().getWindowProperties()
        await this.ime.updateCursor(this.cursor(props))
      }
    } catch (error) {
      const code = (error as BusinessError).code
      console.warn(`GPUI 输入法同步失败，错误码 ${code}`)
      if (code === 12800009) {
        if (id === this.generation) {
          this.generation++
          this.finish()
          // 系统已解绑时，本次点击直接重建连接。
          if (showing) this.schedule()
        }
        await this.detach()
      }
    }
  }

  private async detach(): Promise<void> {
    this.unsubscribe?.()
    this.unsubscribe = undefined
    this.keyboardShown = false
    if (this.attached < 0) return
    this.attached = -1
    try {
      await this.ime.detach()
    } catch (error) {
      console.warn(`GPUI 输入法解绑失败，错误码 ${(error as BusinessError).code}`)
    }
  }

  private async attach(id: number): Promise<void> {
    const ime = this.ime
    let props: window.WindowProperties | undefined
    try {
      props = this.context?.windowStage.getMainWindowSync().getWindowProperties()
    } catch (error) {
      console.warn(`GPUI 获取输入窗口失败，错误码 ${(error as BusinessError).code}`)
      return
    }
    const config: inputMethod.TextConfig = {
      inputAttribute: {
        textInputType: inputType(this.options),
        enterKeyType: enterType(this.options)
      },
      selection: { start: this.start, end: this.end },
      cursorInfo: this.cursor(props),
      newEditBox: true
    }
    if (props) config.windowId = props.id

    // off 不能撤回已经入队的回调。即使焦点 ID 相同，重置后的连接也要拒收旧回调。
    const current = (): boolean => id === this.generation
    const preview = (value: string, range: inputMethod.Range): void => {
      if (current()) this.preview(value, range)
    }
    const finish = (): void => { if (current()) this.finish() }
    const insert = (value: string): void => { if (current()) this.insert(value) }
    const left = (count: number): void => { if (current()) this.remove(count, true) }
    const right = (count: number): void => { if (current()) this.remove(count, false) }
    const select = (range: inputMethod.Range): void => { if (current()) this.select(range) }
    const move = (direction: inputMethod.Direction): void => { if (current()) this.move(direction, 0) }
    const extend = (movement: inputMethod.Movement): void => {
      if (current()) this.move(movement.direction, 4)
    }
    const action = (value: inputMethod.ExtendAction): void => { if (current()) this.action(value) }
    const enter = (): void => { if (current()) this.enter() }
    const status = (value: inputMethod.KeyboardStatus): void => {
      if (!current()) return
      this.visible = this.keyboardShown = value === inputMethod.KeyboardStatus.SHOW
      if (value === inputMethod.KeyboardStatus.HIDE) this.finish()
    }
    const index = (): number => current() ? this.end : 0
    const before = (count: number): string => {
      if (!current() || (this.options & PASSWORD) || count <= 0) return ''
      return this.text.slice(boundary(this.text, this.start - count, true), this.start)
    }
    const after = (count: number): string => {
      if (!current() || (this.options & PASSWORD) || count <= 0) return ''
      return this.text.slice(this.end, boundary(this.text, this.end + count, false))
    }
    this.unsubscribe = (): void => {
      ime.off('setPreviewText', preview)
      ime.off('finishTextPreview', finish)
      ime.off('insertText', insert)
      ime.off('deleteLeft', left)
      ime.off('deleteRight', right)
      ime.off('selectByRange', select)
      ime.off('moveCursor', move)
      ime.off('selectByMovement', extend)
      ime.off('handleExtendAction', action)
      ime.off('sendFunctionKey', enter)
      ime.off('sendKeyboardStatus', status)
      ime.off('getTextIndexAtCursor', index)
      ime.off('getLeftTextOfCursor', before)
      ime.off('getRightTextOfCursor', after)
    }
    // IME Kit 在绑定时检测预上屏能力，其余编辑事件需要先完成绑定。
    try {
      ime.on('setPreviewText', preview)
      ime.on('finishTextPreview', finish)
      await ime.attach(this.visible, config)
      this.attached = id
      if (!current()) return
      ime.on('insertText', insert)
      ime.on('deleteLeft', left)
      ime.on('deleteRight', right)
      ime.on('selectByRange', select)
      ime.on('moveCursor', move)
      ime.on('selectByMovement', extend)
      ime.on('handleExtendAction', action)
      ime.on('sendFunctionKey', enter)
      ime.on('sendKeyboardStatus', status)
      ime.on('getTextIndexAtCursor', index)
      ime.on('getLeftTextOfCursor', before)
      ime.on('getRightTextOfCursor', after)
    } catch (error) {
      console.warn(`GPUI 输入法绑定失败，错误码 ${(error as BusinessError).code}`)
      if (current()) {
        this.generation++
        this.finish()
      }
      await this.detach()
    }
  }

  private publish(): void {
    this.pasteDialog?.cancel()
    this.revision++
    this.selectionDirty = true
    native.edit(this.text, this.start, this.end, this.markStart, this.markEnd)
    if (this.active) this.schedule()
  }

  private replace(from: number, to: number, value: string, markStart: number, markEnd: number): void {
    this.text = this.text.slice(0, from) + value + this.text.slice(to)
    this.start = this.end = from + value.length
    this.markStart = markStart < markEnd ? markStart : -1
    this.markEnd = markStart < markEnd ? markEnd : -1
    this.publish()
  }

  private preview(value: string, range: inputMethod.Range): void {
    const marked = this.markStart >= 0
    if (!marked && value.length === 0) return
    let from = range.start
    let to = range.end
    if (from === -1 && to === -1) {
      from = marked ? this.markStart : this.start
      to = marked ? this.markEnd : this.end
    } else {
      if (from < 0 || to < from || to > this.text.length) return
      if (marked && (from < this.markStart || to > this.markEnd)) return
      if (boundary(this.text, from, false) !== from || boundary(this.text, to, false) !== to) return
    }
    // 分段选词时，替换区左边的字已经上屏，右边尚未替换的后缀仍在组字。
    const suffix = marked ? this.markEnd - to : 0
    this.replace(from, to, value, from, from + value.length + suffix)
  }

  private finish(): void {
    if (this.markStart < 0) return
    this.markStart = this.markEnd = -1
    this.publish()
  }

  private insert(value: string): void {
    if (value === '\n' || value === '\r' || value === '\r\n') {
      this.enter()
    } else if (this.markStart >= 0) {
      this.replace(this.markStart, this.markEnd, value, -1, -1)
    } else if (value.length > 0) {
      this.replace(this.start, this.end, value, -1, -1)
    }
  }

  private enter(): void {
    this.finish()
    const id = this.generation
    if (!native.key('enter', 0) && id === this.generation) {
      this.replace(this.start, this.end, '\n', -1, -1)
    }
  }

  private remove(count: number, left: boolean): void {
    if (count <= 0) return
    // 单步交给框架按字素删除，空输入框的退格也能交给外层命令处理。
    if (count === 1 && this.markStart < 0) {
      const id = this.generation
      if (native.key(left ? 'backspace' : 'delete', 0) || id !== this.generation) return
    }
    let from = this.start
    let to = this.end
    if (from === to) {
      if (left) from = boundary(this.text, from - count, false)
      else to = boundary(this.text, to + count, true)
    }
    if (from === to) return
    if (this.markStart >= 0 && from >= this.markStart && to <= this.markEnd) {
      this.replace(from, to, '', this.markStart, this.markEnd - (to - from))
    } else {
      this.replace(from, to, '', -1, -1)
    }
  }

  private select(range: inputMethod.Range): void {
    const lo = Math.min(range.start, range.end)
    const hi = Math.max(range.start, range.end)
    const start = boundary(this.text, lo, false)
    const end = lo === hi ? start : boundary(this.text, hi, true)
    if (start === this.start && end === this.end) return
    this.start = start
    this.end = end
    if (start < this.markStart || end > this.markEnd) this.markStart = this.markEnd = -1
    this.publish()
  }

  private move(direction: inputMethod.Direction, flags: number): void {
    this.finish()
    switch (direction) {
      case inputMethod.Direction.CURSOR_LEFT: native.key('left', flags); break
      case inputMethod.Direction.CURSOR_RIGHT: native.key('right', flags); break
      case inputMethod.Direction.CURSOR_UP: native.key('up', flags); break
      case inputMethod.Direction.CURSOR_DOWN: native.key('down', flags); break
    }
  }

  private action(action: inputMethod.ExtendAction): void {
    if ((this.options & PASSWORD) && (action === inputMethod.ExtendAction.CUT ||
      action === inputMethod.ExtendAction.COPY)) return
    this.finish()
    switch (action) {
      case inputMethod.ExtendAction.SELECT_ALL: native.key('a', 1); break
      case inputMethod.ExtendAction.CUT: native.key('x', 1); break
      case inputMethod.ExtendAction.COPY: native.key('c', 1); break
      case inputMethod.ExtendAction.PASTE: this.paste(); break
    }
  }

  async requestPaste(ui: UIContext, token: Cancellation): Promise<string | null> {
    if (!this.active || this.pasteDialog || this.requesting) return null
    const dialog = new PasteDialog(token)
    this.pasteDialog = dialog
    try {
      return await dialog.open(ui)
    } finally {
      this.pasteDialog = undefined
    }
  }

  paste(): boolean {
    if (this.pasteDialog) return true
    this.pasteAction = true
    try {
      return native.key('v', 1)
    } finally {
      this.pasteAction = false
    }
  }

  // 本应用最后一次写进剪贴板的文字和写完时的变化计数。计数没变，剪贴板里就还是这段文字，
  // 不用读剪贴板的权限（普通应用拿不到 READ_PASTEBOARD）就能在应用里复制粘贴。
  private static written: string = ''
  private static writtenCount: number = -1

  clipboardText(): string {
    if (GPUIEditor.written.length > 0 &&
      pasteboard.getSystemPasteboard().getChangeCount() === GPUIEditor.writtenCount) {
      return GPUIEditor.written
    }
    const value = readPlainText()
    if (typeof value === 'string') return value
    // 系统快捷键可能已临时允许粘贴，实际缺少权限时才请求用户授权。
    if (value.code === 201 && this.active && this.context && !this.requesting && !this.pasteDialog) {
      this.authorizePaste(this.context)
    }
    return ''
  }

  private async authorizePaste(context: common.UIAbilityContext): Promise<void> {
    this.requesting = true
    try {
      const manager = abilityAccessCtrl.createAtManager()
      if (manager.getSelfPermissionStatus(READ_PASTEBOARD) !== abilityAccessCtrl.PermissionStatus.NOT_DETERMINED) return
      const paste = this.pasteAction
      const id = this.generation
      const revision = this.revision
      const board = pasteboard.getSystemPasteboard()
      const count = paste ? board.getChangeCount() : 0
      const result = await manager.requestPermissionsFromUser(context, [READ_PASTEBOARD])
      // 只续办明确的粘贴操作，普通剪贴板查询不能触发编辑。
      if (paste && result.authResults[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED &&
        this.generation === id && this.revision === revision && board.getChangeCount() === count) {
        native.key('v', 1)
      }
    } catch (error) {
      console.warn(`GPUI 剪贴板授权失败，错误码 ${(error as BusinessError).code}`)
    } finally {
      this.requesting = false
    }
  }

  setClipboardText(value: string): void {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, value)
      const board = pasteboard.getSystemPasteboard()
      board.setDataSync(data)
      GPUIEditor.written = value
      GPUIEditor.writtenCount = board.getChangeCount()
    } catch (error) {
      console.warn(`GPUI 剪贴板写入失败，错误码 ${(error as BusinessError).code}`)
    }
  }
}

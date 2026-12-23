// 与 internal/mobile/run.mbt 的事件编号一致。断开窗口由 native.detach 同步处理。
export enum Input {
  Active = 0, Inactive = 1, Tap = 3, Begin = 4, Move = 5, End = 6, Memory = 7, LongPress = 8,
  Back = 17, PanStart = 18, PanMove = 19, PanEnd = 20, PanCancel = 21,
  TouchDown = 24, TouchMove = 25, TouchUp = 26, TouchCancel = 27
}

const LONG_PRESS_MS = 500
const SCROLL_SLOP = 8

type SendInput = (kind: Input, x: number, y: number, dx: number, dy: number) => boolean
// 原始触点转给框架：阶段 0 按下 1 移动 2 抬起 3 取消。返回 true 表示框架已接管整个触摸序列
type ForwardPointer = (phase: number, id: number, x: number, y: number, time: number, more: boolean) => boolean

// 同一触点只能产生轻点、长按、滚动中的一种。位置用 vp，事件和帧时间用纳秒。
export class GPUITouch {
  private readonly send: SendInput
  private readonly forward: ForwardPointer
  private readonly request: () => void
  private pointer: number = -1
  private pressTimer: number = -1
  private suppressTap: boolean = false
  private scrolling: boolean = false
  private panning: boolean = false
  private pressed: boolean = false
  private selecting: boolean = false
  private anchorX: number = 0
  private anchorY: number = 0
  private x: number = 0
  private y: number = 0
  private vx: number = 0
  private vy: number = 0
  private time: number = 0

  constructor(send: SendInput, forward: ForwardPointer, request: () => void) {
    this.send = send
    this.forward = forward
    this.request = request
  }

  get coasting(): boolean { return this.scrolling && this.pointer < 0 }

  advance(time: number): void {
    if (!this.coasting) return
    // 速度按秒指数衰减，积分得到本帧位移，避免不同刷新率改变惯性距离。
    const dt = Math.max(0, (time - this.time) / 1e9)
    const decay = Math.exp(-5 * dt)
    this.time = time
    const moved = this.move(this.vx * (1 - decay) / 5, this.vy * (1 - decay) / 5)
    this.vx *= decay
    this.vy *= decay
    // 内容到头、手指下没有能滚的东西时马上停：再推算下去画面不动，却会把接下来的点按当成
    // 按停惯性吞掉
    if (!moved || Math.hypot(this.vx, this.vy) < 12) this.cancel()
  }

  // 返回画面有没有跟着动；位移为零时没有发出去，不能算停住
  private move(dx: number, dy: number): boolean {
    if (dx === 0 && dy === 0) return true
    return this.send(Input.Move, this.anchorX, this.anchorY, dx, dy)
  }

  private clearPress(): void {
    if (this.pressTimer < 0) return
    clearTimeout(this.pressTimer)
    this.pressTimer = -1
  }

  private cancelPress(): void {
    if (!this.pressed) return
    this.pressed = this.selecting = false
    this.send(Input.TouchCancel, 0, 0, 0, 0)
    this.request()
  }

  cancel(): void {
    this.clearPress()
    this.cancelPress()
    this.pointer = -1
    if (this.panning) {
      this.panning = false
      this.send(Input.PanCancel, 0, 0, 0, 0)
      this.request()
    }
    if (this.scrolling) {
      this.scrolling = false
      this.send(Input.End, this.anchorX, this.anchorY, 0, 0)
      this.request()
    }
  }

  private longPress(): void {
    // 先消费触点，再打开菜单。后续移动和抬手不能滚动或点击新出现的菜单项。
    this.clearPress()
    this.cancelPress()
    this.pointer = -1
    this.send(Input.LongPress, this.anchorX, this.anchorY, 0, 0)
    this.request()
  }

  // 每个触点事件先交给框架（多指手势、手柄拖动由它识别）。只带这次变化的手指：移动事件里
  // `touches` 中没动的那根手指坐标可能是全零（模拟器上实测），框架按编号记着各指的位置。
  // 同一次回调里除最后一个，`more` 都为 true。
  private pointers(event: TouchEvent): boolean {
    const phase = event.type === TouchType.Down ? 0 : event.type === TouchType.Move ? 1 :
      event.type === TouchType.Up ? 2 : 3
    const points: TouchObject[] = event.changedTouches
    const time = event.timestamp / 1e6
    let claimed = false
    for (let i = 0; i < points.length; i++) {
      const point = points[i]
      if (this.forward(phase, point.id, point.x, point.y, time, i + 1 < points.length)) claimed = true
    }
    return claimed
  }

  touch(event: TouchEvent): void {
    // 框架接管后取消宿主自己的轻点、长按、滚动识别；返回值在整个序列里保持，直到下一次按下
    if (this.pointers(event)) {
      this.cancel()
      // 手势回调改了界面，要排一帧；原始触点不经过会自己排帧的 send
      this.request()
      return
    }
    if (event.touches.length > 1 || event.changedTouches.length !== 1 || event.type === TouchType.Cancel) {
      this.cancel()
      return
    }
    const touch = event.changedTouches[0]
    if (event.type === TouchType.Down) {
      // 中断惯性滚动的按下只用于停住列表，仍可继续拖动。
      this.suppressTap = this.scrolling
      this.cancel()
      this.pointer = touch.id
      this.anchorX = this.x = touch.x
      this.anchorY = this.y = touch.y
      this.vx = this.vy = 0
      this.time = event.timestamp
      this.pressed = !this.suppressTap && this.send(Input.TouchDown, this.x, this.y, 0, 0)
      if (this.pressed) this.request()
      if (!this.suppressTap && event.source === SourceType.TouchScreen) {
        const timer: number = setTimeout(() => {
          if (this.pressTimer === timer) this.longPress()
        }, LONG_PRESS_MS)
        this.pressTimer = timer
      }
      return
    }
    if (this.pointer !== touch.id) return
    const dx = touch.x - this.x
    const dy = touch.y - this.y
    const start = !this.scrolling && !this.panning && !this.selecting && Math.hypot(dx, dy) > SCROLL_SLOP
    if (start) this.clearPress()
    if (start && this.pressed) {
      this.selecting = this.send(Input.TouchMove, touch.x, touch.y, 0, 0)
      this.pressed = this.selecting
    }
    if (this.selecting) {
      if (event.type === TouchType.Up) {
        this.send(Input.TouchUp, touch.x, touch.y, 0, 0)
        this.pressed = this.selecting = false
        this.pointer = -1
      } else if (!start) {
        this.send(Input.TouchMove, touch.x, touch.y, 0, 0)
      }
      this.request()
      return
    }
    if (start) {
      this.panning = Math.abs(dy) > Math.abs(dx) && this.send(Input.PanStart, this.anchorX, this.anchorY, dx, dy)
      if (!this.panning) {
        this.scrolling = true
        this.send(Input.Begin, this.anchorX, this.anchorY, 0, 0)
      }
    }
    if (this.scrolling || this.panning) {
      if (this.scrolling) this.move(dx, dy)
      const dt = (event.timestamp - this.time) / 1e9
      // 手指停在原地时系统照样在报移动事件（坐标不变）。时间基准只在更新速度时前移：每个事件
      // 都前移的话永远攒不到 60 毫秒，停住后抬手还会按停下前的速度滑走
      if (dt > 0 && (dx !== 0 || dy !== 0 || dt > 0.06)) {
        const weight = 1 - Math.exp(-dt * 40)
        this.vx += weight * (dx / dt - this.vx)
        this.vy += weight * (dy / dt - this.vy)
        this.time = event.timestamp
      }
      // 惯性从抬手时刻起推算
      if (event.type === TouchType.Up) this.time = event.timestamp
      this.x = touch.x
      this.y = touch.y
      if (this.panning) {
        const end = event.type === TouchType.Up
        this.send(end ? Input.PanEnd : Input.PanMove, this.x - this.anchorX, this.y - this.anchorY, this.vx, this.vy)
        if (end) {
          this.panning = false
          this.pointer = -1
        }
        this.request()
        return
      }
    }
    if (event.type === TouchType.Up) {
      // UI 线程繁忙时，抬手可能比已到期的定时器先送达。
      if (this.pressTimer >= 0 && event.timestamp - this.time >= LONG_PRESS_MS * 1e6) {
        this.longPress()
        return
      }
      this.clearPress()
      this.pointer = -1
      if (this.scrolling) {
        if (Math.hypot(this.vx, this.vy) < 50) this.cancel()
      } else if (!this.suppressTap) {
        if (!this.pressed || this.send(Input.TouchUp, touch.x, touch.y, 0, 0)) {
          this.send(Input.Tap, touch.x, touch.y, 0, 0)
        }
        this.pressed = false
      }
    }
    this.request()
  }
}

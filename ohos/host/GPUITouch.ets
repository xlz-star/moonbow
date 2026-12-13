// 与 internal/mobile/run.mbt 的事件编号一致。断开窗口由 native.detach 同步处理。
export enum Input {
  Active = 0, Inactive = 1, Tap = 3, Begin = 4, Move = 5, End = 6, Memory = 7, LongPress = 8
}

const LONG_PRESS_MS = 500
const SCROLL_SLOP = 8

type SendInput = (kind: Input, x: number, y: number, dx: number, dy: number) => void

// 同一触点只能产生轻点、长按、滚动中的一种。位置用 vp，事件和帧时间用纳秒。
export class GPUITouch {
  private readonly send: SendInput
  private readonly request: () => void
  private pointer: number = -1
  private pressTimer: number = -1
  private suppressTap: boolean = false
  private scrolling: boolean = false
  private anchorX: number = 0
  private anchorY: number = 0
  private x: number = 0
  private y: number = 0
  private vx: number = 0
  private vy: number = 0
  private time: number = 0

  constructor(send: SendInput, request: () => void) {
    this.send = send
    this.request = request
  }

  get coasting(): boolean { return this.scrolling && this.pointer < 0 }

  advance(time: number): void {
    if (!this.coasting) return
    // 速度按秒指数衰减，积分得到本帧位移，避免不同刷新率改变惯性距离。
    const dt = Math.max(0, (time - this.time) / 1e9)
    const decay = Math.exp(-5 * dt)
    this.time = time
    this.move(this.vx * (1 - decay) / 5, this.vy * (1 - decay) / 5)
    this.vx *= decay
    this.vy *= decay
    if (Math.hypot(this.vx, this.vy) < 12) this.cancel()
  }

  private move(dx: number, dy: number): void {
    if (dx !== 0 || dy !== 0) this.send(Input.Move, this.anchorX, this.anchorY, dx, dy)
  }

  private clearPress(): void {
    if (this.pressTimer < 0) return
    clearTimeout(this.pressTimer)
    this.pressTimer = -1
  }

  cancel(): void {
    this.clearPress()
    this.pointer = -1
    if (this.scrolling) {
      this.scrolling = false
      this.send(Input.End, this.anchorX, this.anchorY, 0, 0)
      this.request()
    }
  }

  private longPress(): void {
    // 先消费触点，再打开菜单。后续移动和抬手不能滚动或点击新出现的菜单项。
    this.clearPress()
    this.pointer = -1
    this.send(Input.LongPress, this.anchorX, this.anchorY, 0, 0)
    this.request()
  }

  touch(event: TouchEvent): void {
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
    if (!this.scrolling && Math.hypot(dx, dy) > SCROLL_SLOP) {
      this.clearPress()
      this.scrolling = true
      this.send(Input.Begin, this.anchorX, this.anchorY, 0, 0)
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
        this.send(Input.Tap, touch.x, touch.y, 0, 0)
      }
    }
    this.request()
  }
}

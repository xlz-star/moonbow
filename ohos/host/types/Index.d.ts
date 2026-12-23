export const start: (wake: () => void,
  receive: (kind: number, id: bigint, name: string, method: string, data: Uint8Array) => void) => number
export const attach: (id: bigint, syncEditor: (focus: number, text: string | null, start: number,
  end: number, reset: boolean, x: number, y: number, height: number, options: number) => void,
  read: () => string, write: (text: string) => void, hasText: () => boolean) => void
export const detach: () => void
export const frame: (width: number, height: number, scale: number, traits: number) => number
export const event: (kind: number, x: number, y: number, dx: number, dy: number) => boolean
export const edit: (text: string, start: number, end: number, markStart: number, markEnd: number) => void
export const key: (name: string, flags: number) => boolean
export const deliver: (kind: number, id: bigint, name: string, message: string, payload: Uint8Array) => void
// 整个进程保持的回调：原生视图同步（JSON，见 docs/touch-and-platform-views.md），读屏动作到达前的
// 通知，XComponent 的表面事件（kind：0 创建 1 尺寸变化 2 销毁，尺寸单位 px，销毁时为 0），窗口
// 底色变化（Window::set_background，0xAARRGGBB，只在颜色和 start 返回的不同时调用）
export const bind: (syncViews: (json: string) => void, beforeAccessibilityAction: () => void,
  surfaceEvents: (kind: number, width: number, height: number) => void,
  backgroundChanged: (color: number) => void) => void
// 原始触点，phase：0 按下 1 移动 2 抬起 3 取消。返回 true 表示框架已接管这个触摸序列
export const pointer: (phase: number, id: number, x: number, y: number, time: number, more: boolean) => boolean
// 触摸该交给哪个原生视图：返回视图编号，空串留给 Moonbow
export const hitTest: (x: number, y: number) => string
// 原生视图的事件：kind 0 已创建，1 创建失败（message 是原因）
export const embedEvent: (id: string, kind: number, message: string) => void
export const embedReset: () => void
// 系统读屏（无障碍服务）开关。返回 XComponent 的无障碍 provider 是否已注册
export const accessibility: (active: boolean) => boolean
// 画布左上角的屏幕位置（px）和 vp 到 px 的缩放
export const accessibilityGeometry: (x: number, y: number, scale: number) => void
// 系统语言偏好，从高到低，标签以逗号连接
export const locale: (tags: string) => void

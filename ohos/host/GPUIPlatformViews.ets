import { PathShape } from '@kit.ArkUI'
import native from 'libmoonbow.so'

// 原生视图嵌入：协议见 docs/touch-and-platform-views.md。原生视图是 ArkUI 组件，叠在 XComponent
// 之上（页面里 XComponent 后面放 GPUIPlatformViewLayer）。应用在 registerServices 里按 kind 注册
// 工厂：用 @Builder 写出组件，wrapBuilder 包好交给 GPUIPlatformViews.register。

// 框架每帧的同步消息，字段见协议第 3.3 节
interface CreateEntry {
  id: string
  kind: string
  channel: string
  params?: Object
}

interface ParamsEntry {
  id: string
  params?: Object
}

interface LayoutEntry {
  id: string
  frame: number[]
  clip: number[]
  clip_rounded?: boolean
  clip_radii?: number[]
  covers?: number[][]
  opacity?: number
  visible?: boolean
  interactive?: boolean
  z?: number
}

interface SyncMessage {
  destroy?: string[]
  create?: CreateEntry[]
  params?: ParamsEntry[]
  layout?: LayoutEntry[]
}

// 一个原生视图实例的状态，工厂拿到它创建组件。位置、裁剪、挖空由外层容器处理，工厂只需要让
// 自己的组件填满父容器。矩形单位都是 vp，相对 Moonbow 画布的左上角。
@Observed
export class GPUIPlatformView {
  readonly id: string
  readonly kind: string
  // 这个实例专用的通道名 moonbow/platform_view/<kind>/<id>，用 GPUIMessenger 在上面收发消息
  readonly channel: string
  paramsJson: string = '{}'
  frameX: number = 0
  frameY: number = 0
  frameWidth: number = 0
  frameHeight: number = 0
  clipX: number = 0
  clipY: number = 0
  clipWidth: number = 0
  clipHeight: number = 0
  radiusTopLeft: number = 0
  radiusTopRight: number = 0
  radiusBottomRight: number = 0
  radiusBottomLeft: number = 0
  // 裁剪矩形里仍然可见的部分（去掉盖在上面的 Moonbow 内容），互不重叠，相对裁剪矩形的左上角
  visibleCells: number[][] = []
  hasCovers: boolean = false
  opacity: number = 1
  visible: boolean = true
  interactive: boolean = true
  z: number = 0

  constructor(id: string, kind: string, channel: string, paramsJson: string) {
    this.id = id
    this.kind = kind
    this.channel = channel
    this.paramsJson = paramsJson
  }

  // 宿主已经创建了视图，框架收到 PlatformViewEvent::Created。排到当前调用之后再通知，
  // 不在框架的回调里重入。
  ready(): void {
    setTimeout(() => native.embedEvent(this.id, 0, ''), 0)
  }

  // 创建失败，框架收到 PlatformViewEvent::Failed(reason)。
  fail(reason: string): void {
    setTimeout(() => native.embedEvent(this.id, 1, reason), 0)
  }

  stringParam(name: string, fallback: string): string {
    const value = this.param(name)
    return typeof value === 'string' ? value : fallback
  }

  numberParam(name: string, fallback: number): number {
    const value = this.param(name)
    return typeof value === 'number' ? value : fallback
  }

  booleanParam(name: string, fallback: boolean): boolean {
    const value = this.param(name)
    return typeof value === 'boolean' ? value : fallback
  }

  private param(name: string): Object | undefined {
    try {
      const params = JSON.parse(this.paramsJson) as Record<string, Object>
      return params[name]
    } catch (error) {
      return undefined
    }
  }

  // 裁剪矩形减去盖在视图上面的内容，以 px 为单位的路径（PathShape 的单位是 px）。
  clipCommands(scale: number): string {
    let commands = ''
    for (const cell of this.visibleCells) {
      const x0 = cell[0] * scale
      const y0 = cell[1] * scale
      const x1 = (cell[0] + cell[2]) * scale
      const y1 = (cell[1] + cell[3]) * scale
      commands += `M${x0} ${y0} H${x1} V${y1} H${x0} Z `
    }
    // 全部被盖住时给一条面积为零的路径：空路径可能等于不裁剪
    return commands.length > 0 ? commands : 'M0 0 Z'
  }

  // 视图能接收触摸的区域：和可见部分一致，挖空的地方留给下面的 Moonbow。
  responseRegions(): Rectangle[] {
    const regions: Rectangle[] = []
    for (const cell of this.visibleCells) {
      const region: Rectangle = { x: cell[0], y: cell[1], width: cell[2], height: cell[3] }
      regions.push(region)
    }
    return regions
  }
}

// 把裁剪矩形 [0, 0, width, height] 减去 covers（相对裁剪矩形），得到互不重叠的可见矩形。
// covers 最多 8 块，按坐标网格划分后逐行合并。
export function subtractCovers(width: number, height: number, covers: number[][]): number[][] {
  if (width <= 0 || height <= 0) return []
  const xs: number[] = [0, width]
  const ys: number[] = [0, height]
  for (const cover of covers) {
    xs.push(Math.min(Math.max(cover[0], 0), width), Math.min(Math.max(cover[0] + cover[2], 0), width))
    ys.push(Math.min(Math.max(cover[1], 0), height), Math.min(Math.max(cover[1] + cover[3], 0), height))
  }
  xs.sort((a: number, b: number) => a - b)
  ys.sort((a: number, b: number) => a - b)
  const cells: number[][] = []
  for (let j = 0; j + 1 < ys.length; j++) {
    if (ys[j + 1] <= ys[j]) continue
    let start = -1
    for (let i = 0; i + 1 < xs.length; i++) {
      if (xs[i + 1] <= xs[i]) continue
      const cx = (xs[i] + xs[i + 1]) / 2
      const cy = (ys[j] + ys[j + 1]) / 2
      let covered = false
      for (const cover of covers) {
        if (cx > cover[0] && cx < cover[0] + cover[2] && cy > cover[1] && cy < cover[1] + cover[3]) {
          covered = true
          break
        }
      }
      if (!covered && start < 0) start = i
      if (covered && start >= 0) {
        cells.push([xs[start], ys[j], xs[i] - xs[start], ys[j + 1] - ys[j]])
        start = -1
      }
    }
    if (start >= 0) cells.push([xs[start], ys[j], width - xs[start], ys[j + 1] - ys[j]])
  }
  return cells
}

@Observed
export class GPUIPlatformViewStore {
  views: GPUIPlatformView[] = []
}

export type GPUIPlatformViewBuilder = WrappedBuilder<[GPUIPlatformView]>

export class GPUIPlatformViews {
  private static readonly instance: GPUIPlatformViews = new GPUIPlatformViews()
  readonly store: GPUIPlatformViewStore = new GPUIPlatformViewStore()
  // vp 到 px 的缩放，裁剪路径要用
  scale: number = 1
  // 画布左上角在窗口里的位置（vp），把触摸的窗口坐标换成画布坐标
  originX: number = 0
  originY: number = 0
  private readonly factories: Map<string, GPUIPlatformViewBuilder> = new Map<string, GPUIPlatformViewBuilder>()
  private readonly failed: Set<string> = new Set<string>()

  private constructor() {}

  static shared(): GPUIPlatformViews {
    return GPUIPlatformViews.instance
  }

  // 按 kind 注册工厂。框架里第一次出现这个 kind 的视图时用 builder 创建组件；应用在
  // registerServices 里调用，必须早于页面加载。
  register(kind: string, builder: GPUIPlatformViewBuilder): void {
    this.factories.set(kind, builder)
  }

  builderFor(kind: string): GPUIPlatformViewBuilder | undefined {
    return this.factories.get(kind)
  }

  // 触摸该交给哪个视图，空串是留给 Moonbow。
  hitTest(x: number, y: number): string {
    return native.hitTest(x, y)
  }

  // 宿主窗口销毁：所有原生视图随页面消失。通知框架，之后的同步把现有视图当作新视图重新创建。
  reset(): void {
    this.store.views = []
    this.failed.clear()
    native.embedReset()
  }

  // 框架在每帧提交画面之前同步一次。顺序固定：销毁、创建、更新参数、更新布局，在同一次
  // 状态更新里完成，ArkUI 在同一个帧回调里把它们和新画面一起提交。
  sync(json: string): void {
    const message = JSON.parse(json) as SyncMessage
    for (const id of message.destroy ?? []) this.remove(id)
    for (const entry of message.create ?? []) this.create(entry)
    for (const entry of message.params ?? []) {
      const view = this.find(entry.id)
      if (view !== undefined) view.paramsJson = JSON.stringify(entry.params ?? {})
    }
    for (const entry of message.layout ?? []) this.layout(entry)
  }

  private find(id: string): GPUIPlatformView | undefined {
    for (const view of this.store.views) {
      if (view.id === id) return view
    }
    return undefined
  }

  // 增删视图要整个换掉数组：@State 只观察 store 的属性赋值，push、splice 这类数组内部的
  // 改动不会让层重新渲染
  private remove(id: string): void {
    this.failed.delete(id)
    if (this.find(id) === undefined) return
    this.store.views = this.store.views.filter((view: GPUIPlatformView) => view.id !== id)
  }

  private create(entry: CreateEntry): void {
    if (this.find(entry.id) !== undefined) return
    if (!this.factories.has(entry.kind)) {
      // 没有注册这个 kind：报告失败，之后这个 id 的布局更新都忽略
      this.failed.add(entry.id)
      const reason = `没有注册原生视图 ${entry.kind}`
      setTimeout(() => native.embedEvent(entry.id, 1, reason), 0)
      return
    }
    this.store.views = this.store.views.concat([new GPUIPlatformView(entry.id, entry.kind, entry.channel,
      JSON.stringify(entry.params ?? {}))])
  }

  private layout(entry: LayoutEntry): void {
    const view = this.find(entry.id)
    if (view === undefined) return
    view.frameX = entry.frame[0]
    view.frameY = entry.frame[1]
    view.frameWidth = entry.frame[2]
    view.frameHeight = entry.frame[3]
    view.clipX = entry.clip[0]
    view.clipY = entry.clip[1]
    view.clipWidth = entry.clip[2]
    view.clipHeight = entry.clip[3]
    const radii = entry.clip_rounded === true ? (entry.clip_radii ?? [0, 0, 0, 0]) : [0, 0, 0, 0]
    view.radiusTopLeft = radii[0]
    view.radiusTopRight = radii[1]
    view.radiusBottomRight = radii[2]
    view.radiusBottomLeft = radii[3]
    // 挖空区域换成相对裁剪矩形的坐标
    const covers: number[][] = []
    for (const cover of entry.covers ?? []) {
      covers.push([cover[0] - view.clipX, cover[1] - view.clipY, cover[2], cover[3]])
    }
    view.hasCovers = covers.length > 0
    view.visibleCells = subtractCovers(view.clipWidth, view.clipHeight, covers)
    view.opacity = entry.opacity ?? 1
    view.visible = (entry.visible ?? true) && view.clipWidth > 0 && view.clipHeight > 0
    view.interactive = entry.interactive ?? true
    view.z = entry.z ?? 0
  }
}

// 一个原生视图的外层容器：按 clip 摆放并裁剪（带圆角），挖空用 PathShape，触摸区域和可见
// 部分一致；工厂的组件放在里面，位置是 frame 相对 clip 的偏移。
@Component
struct GPUIPlatformViewHost {
  @ObjectLink view: GPUIPlatformView
  private builder?: GPUIPlatformViewBuilder

  aboutToAppear(): void {
    this.builder = GPUIPlatformViews.shared().builderFor(this.view.kind)
  }

  build() {
    Stack() {
      // 挖空和圆角分在两层：clipShape 和同一层的 clip(true) 互相覆盖，传 undefined 时连圆角
      // 和矩形裁剪一起失效。这一层的路径始终是当前可见部分，没有挖空时就是整个裁剪矩形
      Stack() {
        Stack() {
          if (this.builder !== undefined) {
            this.builder.builder(this.view)
          }
        }
        .position({ x: this.view.frameX - this.view.clipX, y: this.view.frameY - this.view.clipY })
        .width(this.view.frameWidth)
        .height(this.view.frameHeight)
      }
      .width('100%')
      .height('100%')
      .clipShape(new PathShape({ commands: this.view.clipCommands(GPUIPlatformViews.shared().scale) }))
    }
    .position({ x: this.view.clipX, y: this.view.clipY })
    .width(this.view.clipWidth)
    .height(this.view.clipHeight)
    .borderRadius({
      topLeft: this.view.radiusTopLeft,
      topRight: this.view.radiusTopRight,
      bottomRight: this.view.radiusBottomRight,
      bottomLeft: this.view.radiusBottomLeft
    })
    .clip(true)
    .opacity(this.view.opacity)
    .visibility(this.view.visible ? Visibility.Visible : Visibility.Hidden)
    .enabled(this.view.interactive)
    .zIndex(this.view.z + 1)
    .responseRegion(this.view.responseRegions())
    // 框架判定这一点不属于这个视图（盖在上面的弹层、菜单）时，触摸留给下面的画布
    .onTouchIntercept((event: TouchEvent): HitTestMode => {
      const touch = event.touches.length > 0 ? event.touches[0] : event.changedTouches[0]
      const views = GPUIPlatformViews.shared()
      const hit = views.hitTest(touch.windowX - views.originX, touch.windowY - views.originY)
      return hit === this.view.id ? HitTestMode.Default : HitTestMode.None
    })
  }
}

// 放在页面 Stack 里 XComponent 的后面。自己不拦截触摸，只有各视图的响应区域能接收。
@Component
export struct GPUIPlatformViewLayer {
  @State store: GPUIPlatformViewStore = GPUIPlatformViews.shared().store

  build() {
    Stack() {
      ForEach(this.store.views, (view: GPUIPlatformView) => {
        GPUIPlatformViewHost({ view: view })
      }, (view: GPUIPlatformView): string => view.id)
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
  }
}

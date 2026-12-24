# 触摸、文字选择和原生视图嵌入

本文说明移动端（也含桌面嵌入）的三项能力和它们的宿主协议：多指手势、触屏文字选择、原生视图嵌入（platform view）。框架核心在 `ui` 和 `internal/mobile` 里，宿主（iOS、Android、鸿蒙、macOS、Windows、Linux）按本文实现各自的一半。

通用约定：

- **坐标**：窗口逻辑像素，原点在 Moonbow 画布的左上角，x 向右、y 向下。iOS 是 point，Android 是像素除以 `density`，鸿蒙是 vp。画布以外的系统栏、安全区不计入，和 `Window::viewport_size` 一致。
- **时间**：毫秒，`Double`，单调递增，不要求从 0 起。Android 用 `MotionEvent.getEventTime()`，iOS 用 `UITouch.timestamp * 1000`，鸿蒙用事件时间戳。
- **线程**：所有入口和出口都在主线程（UI 线程）上，和 `frame` 同一个线程。出口（框架调宿主的回调）在 `frame` 里同步触发；宿主不要在出口回调里同步调用入口函数（例如在“显示菜单”回调里直接回调 `edit_menu_action`），要等回调返回后再调用。
- **谁调谁**：入口是 `internal/mobile` 里的 `pub fn`，宿主平台包（`ios/run.mbt`、`android`、`ohos`）把它们接到各自的原生事件上；出口是平台包启动时用 `@mobile.set_*_sink` 登记的 MoonBit 回调，回调里再调用平台自己的 `extern "C"` 函数。`internal/mobile` 不直接声明 C 符号，没有登记时出口什么都不做，所以没实现的平台不会链接失败。

目录：

1. 多指手势
2. 触屏文字选择和编辑菜单
3. 原生视图嵌入
4. 宿主实现清单
5. 测试

---

## 1. 多指手势

### 1.1 应用接口

在 `Div` 上登记处理器，元素需要有 `id`（命中区域靠它跨帧配对）：

```moonbit
@ui.div()
  .id("photo")
  .size(300.0)
  .on_pinch((e, _, _) => match e {
    Begin(focal~) => ()
    Update(scale~, step~, focal~) => zoom.val = base.val * scale
    End(scale~, velocity~) => base.val = base.val * scale
    Cancel => ()
  })
  .on_rotate((e, _, _) => ...)           // RotateEvent：angle 弧度，顺时针为正
  .on_pan((e, _, _) => ..., min_pointers=2, max_pointers=2)   // 双指平移
  .on_two_finger_tap((center, _, _) => ...)
```

| 接口 | 事件 | 说明 |
| --- | --- | --- |
| `Div::on_pinch` | `PinchEvent::{Begin(focal~), Update(scale~, step~, focal~), End(scale~, velocity~), Cancel}` | `scale` 从手势开始累计，大于 1 是张开；`step` 是相对上一次回调的比例；`velocity` 是缩放比每秒的变化量 |
| `Div::on_rotate` | `RotateEvent::{Begin(focal~), Update(angle~, step~, focal~), End(angle~, velocity~), Cancel}` | 弧度，顺时针（屏幕坐标 y 向下）为正；跨过 ±π 时累计值连续 |
| `Div::on_pan` | `PanEvent::{Begin(position~, pointers~), Update(position~, delta~, total~, pointers~), End(velocity~, pointers~), Cancel}` | 默认单指；`min_pointers`、`max_pointers` 限定触点数，`axis` 限定方向；`velocity` 是松手时每秒的位移（逻辑像素），用来接惯性 |
| `Div::on_two_finger_tap` | `(center : Point)` | 两根手指几乎同时落下、基本不动、很快抬起 |

阈值（公开常量）：`pan_slop = 10`、`pinch_slop = 8`（间距变化）、`rotate_slop = 8`（弧长：半个间距乘旋转角）、`tap_slop = 10`、`two_finger_tap_timeout = 500` 毫秒。

细节：

- `Begin` 之后立即给出一次 `Update`，累计量包含越过阈值之前已经走过的距离，所以内容不会在阈值处跳变。`PanEvent::Begin.position` 是手指的落点。
- 触点数变化（再落一根手指、抬起一根）时，累计的缩放、旋转、平移接着算，不跳变；触点数不再满足要求（捏合少于两根、平移超出 `min/max`）时发 `End`，满足时回来重新计阈值再 `Begin`。
- 手势用户代码里常见的写法：`End` 时把累计缩放乘进基准值。处理器在重绘后会换成最新一帧的（按元素编号配对），所以闭包里捕获的基准值不会过期；元素在重绘后消失，已开始的手势收到 `Cancel`。

### 1.2 竞争规则（参照 Flutter `GestureArena` 和 UIKit）

1. 第一根手指落下时，按命中测试收集带多指处理器的元素（从内到外，被上层 `occlude` 的元素挡住不算）。第二根及之后的手指只加入包含它落点的候选；一个手势要求的手指必须都落在同一个候选里。
2. 同一种手势只有一个胜出者：从内到外，第一个越过阈值的候选接受，外层同类手势落败。不同种类可以同时识别（捏合、旋转、双指平移共用一对触点）。
3. 第二根手指落下时，框架取消单指的轻点、按压（`release_presses`）、`on_touch` 捕获（收到 `Cancel`）、待开始的拖放和滚动惯性，整个序列由框架接管；`dispatch_pointer` 返回 `true`，宿主据此取消自己的单指识别。
4. 单指 `on_pan` 越过阈值后同样接管序列。给了 `axis` 时，越过阈值的那一刻看位移以哪个方向为主，不符就放弃，触点数变化之前不再识别，页面照常滚动。放在可滚动页面里的横滑控件（轮播、图表）要写 `axis=Horizontal`，否则手指从它上面竖滑时页面不动。
5. 先到先得：边缘返回手势（`tracking_back`）和面板拖动（`tracking_pan`）先开始时占住序列，之后落下的手指和单指平移不再启动手势。宿主的单指滚动已经带动内容时，之后落下的手指也不再启动手势；单指平移仍可在自己的阈值处接管，因为系统的滚动阈值可能更小（Android 约 8dp），滚动会先走一两个像素。反过来，多指手势接管后，`dispatch_back(Started)` 和 `dispatch_vertical_pan(Begin)` 返回 `false`；这两个手势开始时，仍按着的触点被取消（`Window::cancel_pointers`）。
6. 窗口失去前台、页面切换（`end_page_input`）时取消全部触点，已开始的手势收到 `Cancel`。

### 1.3 宿主协议

入口（主线程）：

```moonbit
// internal/mobile
pub fn pointer(
  phase : Int32,   // 0 按下 1 移动 2 抬起 3 取消
  id : Int32,      // 触点编号，按下到抬起期间稳定，抬起后可以复用
  x : Float, y : Float,   // 窗口逻辑像素
  time : Double,   // 毫秒，单调递增
  more : Bool,     // 同一次系统回调里还有后续触点的移动时为 true
) -> Bool          // true：框架已接管这个触摸序列
```

宿主要做的事：

1. **每个触点事件先调用 `pointer`，再决定要不要发自己识别的手势事件。** 不论应用有没有登记多指处理器都要转发（框架自己判断）。
2. 同一次系统回调里有几根手指同时移动（UIKit 的 `touchesMoved`、Android 的 `ACTION_MOVE` 带多个指针）时，逐个指针调用，除最后一个外 `more = true`：框架先更新位置，最后一个到达时才统一识别，避免“一根动了另一根还没动”的中间状态把捏合误判成平移。单个触点的事件 `more = false`。
3. 返回 `true` 时必须取消自己的单指识别：UIKit 把其它 `UIGestureRecognizer` 置为 failed 或临时 `isEnabled = false`；Android 向 `GestureDetector` 发 `ACTION_CANCEL`；鸿蒙取消 `PanGesture`/`LongPressGesture`。返回值在整个序列里保持 `true`，包括最后一根手指抬起的那次调用。
4. 序列结束后返回值仍保持，直到下一次按下：框架的 `event` 在这段时间里丢弃宿主迟到的单指事件（轻点 3、滚动 4/5/6、Android 手指滚动 9/10/11、长按 8、触摸 24/25/26）。宿主识别器取消不及时造成的残留不会产生多余的点击。
5. 系统取消（`touchesCancelled`、`ACTION_CANCEL`）时对每个按着的触点发阶段 3；取消任何一个触点就取消整个序列。
6. `event(kind, ...)` 原有的编号不变，只有两处语义变化：轻点（3）改调 `Window::dispatch_tap`，长按（8）改调 `Window::dispatch_long_press`，它们交付的鼠标事件和以前完全一样，只是期间 `Window::touch_input()` 为真（输入框据此区分手指和鼠标）。

框架侧的函数（不用宿主调用）：`Window::dispatch_pointer(PointerEvent) -> Bool`、`Window::pointer_claimed()`、`Window::pointer_count()`、`Window::cancel_pointers()`。

---

## 2. 触屏文字选择和编辑菜单

### 2.1 行为

`TextInput` 和 `text("…").selectable()`（`Text::selectable(id?)`，只读）共用同一套行为：

- **长按**（宿主的长按事件，`touch_input()` 为真的右键）：选中手指下的词，显示两个选择手柄和编辑菜单。密码框（`KeyboardType::Password`）选中全部文字。点在行尾文字之外的空白处，或输入框是空的：只放光标，菜单显示粘贴、选择、全选。
- **触屏双击**：和长按一样选词并显示手柄。轻点其它位置收起手柄和菜单。
- **手柄**：框架自绘，各平台一致。一根贴着插入点的竖线，起点手柄的圆头在上方，终点手柄的圆头在下方，命中区域 44 x 44。拖动手柄只改选区，跨行也一样；拖过另一端时两个手柄互换角色，至少保留一个字符。拖动用单指平移手势识别，所以需要宿主实现 `pointer`（第 1 节）。
- **放大镜**：拖动手柄时 `Magnifier` 给出被放大的点、手指位置和建议的放大镜中心（在被放大的点上方 64 像素，收进窗口）；框架不画放大镜，宿主用系统放大镜呈现。
- **编辑菜单**：剪切、复制、粘贴、选择（选区为空时选中光标处的词）、全选，按状态启用：剪切要求可编辑、非密码框、有选区；复制要求非密码框、有选区；粘贴要求可编辑且剪贴板有文字；选择要求选区为空且有文字；全选要求有文字且没有全选。可选文本只有复制、选择、全选。
- **剪贴板**：菜单显示时用 `App::clipboard_has_text` 问一次有没有文字，不读内容，所以不会触发系统的提示和授权；点了粘贴才读。宿主用 `App::set_clipboard` 的 `has_text` 接上系统的查询（iOS `hasStrings`、Android `getPrimaryClipDescription`、鸿蒙 `hasDataType`）。系统不让直接读时（鸿蒙），输入框改为调用 `App::set_paste_request` 登记的函数，由平台请用户授权。
- 拖动手柄期间菜单收起，松手后重新显示（令牌换新）；选区被键盘或输入法改了，菜单收起；输入框失去焦点、元素消失、页面切换、窗口失去前台都会收起整个触屏选择。执行复制后手柄留着，剪切和粘贴后整个选择结束。

### 2.2 两种菜单

宿主声明支持系统菜单（登记了 `set_edit_menu_sink`）时，框架不再画菜单，改为请求宿主显示；没登记时框架在手柄层里自己画一条简单的菜单（深色圆角条，每个可用动作一个 64 x 36 的按钮，放在选区上方，放不下放下方）。

### 2.3 宿主协议

出口（框架 → 宿主，`frame` 里同步调用）：

```moonbit
@mobile.set_edit_menu_sink(
  show = (token, x, y, width, height, available) => ...,
  hide = () => ...,
)
@mobile.set_magnifier_sink(
  (visible, focus_x, focus_y, finger_x, finger_y, center_x, center_y, scale) => ...,
)
```

| 回调 | 参数 | 说明 |
| --- | --- | --- |
| `show` | `token : Int32`，`x y width height : Float`，`available : Int32` | 请求显示（或更新）系统编辑菜单。矩形是菜单要避开的选区（逐行矩形的并集，选区为空时是光标），窗口逻辑像素；`available` 是可用动作的位掩码，第 `EditAction::code` 位为 1 表示可用（剪切 0、复制 1、粘贴 2、选择 3、全选 4），只显示可用的 |
| `hide` | 无 | 关闭菜单；只在菜单显示过时才调用 |
| 放大镜 | `visible`，`focus`（被放大的点），`finger`，`center`（建议的放大镜中心），`scale` | `visible` 为假时关闭放大镜，其余参数无意义；只在状态变化时调用 |

入口（宿主 → 框架）：

```moonbit
pub fn edit_menu_action(token : Int32, action : Int32) -> Bool   // 用户选了动作；token 过期或动作不可用返回 false
pub fn edit_menu_dismissed(token : Int32) -> Unit                // 菜单被系统关闭（点到别处、滚动）
```

`token` 是菜单实例：每次重新显示（拖完手柄、选择、全选之后）都换新值，宿主回传时带上显示时收到的令牌，过期的回调被忽略。`show` 在菜单内容（矩形、可用动作）变化时重复调用，令牌不变。

平台实现建议：

| 平台 | 系统菜单 | 放大镜 |
| --- | --- | --- |
| iOS | `UIEditMenuInteraction`（iOS 16+）挂在 Metal 视图上，`presentEditMenu(with:)`，代理的 `targetRect` 返回锚点矩形，菜单项由 `available` 生成，选中后调 `edit_menu_action(token, code)`，`willDismiss` 调 `edit_menu_dismissed`；iOS 16 以下不登记，用框架自绘菜单 | `UITextLoupeSession`（iOS 17）或不实现 |
| Android | 浮动 `ActionMode`（`startActionMode(callback, ActionMode.TYPE_FLOATING)`），`ActionMode.Callback2.onGetContentRect` 返回锚点，`onActionItemClicked` 调 `edit_menu_action`，`onDestroyActionMode` 调 `edit_menu_dismissed`；内容变化时 `invalidateContentRect()` | `android.widget.Magnifier`（API 28+） |
| 鸿蒙 | `SelectionMenu` 或自绘菜单；没有合适的系统菜单时不登记，用框架自绘 | 不实现 |

输入法的光标和选区同步（`PlatformEditor`）不受影响：手柄改了选区，下一帧照常同步给原生编辑器。

框架侧的函数：`Window::take_selection_sync() -> SelectionUiSync?`（`{ menu : EditMenuRequest?, magnifier : Magnifier? }`，和上次发给宿主的不同时返回）、`Window::perform_edit_action`、`Window::dismiss_edit_menu`、`Window::set_system_edit_menu`、`Window::selection_handles`、`Window::edit_menu_buttons`。`internal/mobile` 的 `frame` 在每帧画完后调用 `take_selection_sync` 并转给出口。

---

## 3. 原生视图嵌入

### 3.1 应用接口

```moonbit
@ui.platform_view("map", "home-map", params={ "zoom": 12 }, on_event=(e, _, _) => ...)
  .w_full()
  .h(240.0)
  .rounded(16.0)
  .overflow_hidden()
```

`platform_view(kind, id, params?, interactive?, on_event?)` 返回一个 `Div`，布局和普通元素一样：尺寸（必须给出不靠内容就能定下的尺寸）、`flex_1`、内边距（原生视图只占内容区）、圆角加 `overflow_hidden`（原生视图按它的圆角裁剪）、透明度、滚动容器、列表都可以。

- `kind` 选宿主注册的工厂，例如 `"map"`、`"webview"`、`"video"`。
- `id` 标识实例：同一窗口里唯一，是销毁、更新和通道名的依据。同一个 `id` 出现两次时只认绘制顺序里的第一个。
- `params` 是交给工厂的 `Json`，变化时宿主收到更新（不重建）。
- `interactive = false`：视图只显示，触摸留给 Moonbow（滚动列表里的静态预览）。
- `on_event`：`Created`（宿主已创建）、`Failed(原因)`（没有注册这个 `kind`、工厂出错）、`Destroyed`（元素不再绘制，框架已通知宿主销毁；用来释放通道订阅）。
- 通道：`@ui.platform_view_channel(kind, id)` 返回这个实例专用的通道名 `moonbow/platform_view/<kind>/<id>`，应用用 `@channel.MethodChannel`/`MessageChannel`/`EventChannel` 在这个名字上和原生视图通信。创建消息里的 `channel` 字段就是它，宿主工厂创建视图时让视图在这个通道上收发消息。

### 3.2 生命周期

- 元素第一次绘制：同步里带 `create`，宿主用 `kind` 找工厂创建视图，之后总有一份 `layout`。
- 元素继续绘制：位置、裁剪、层叠、可见性、不透明度或挖空区域变了才发 `layout`；`params` 变了发 `params`。
- 元素滚出可见区域但仍然绘制（例如滚动容器里被裁掉）：`visible = false`，宿主隐藏视图但不销毁。
- 元素不再绘制（条件渲染、列表项被回收）：同步里带 `destroy`，宿主销毁视图；框架同时回调 `Destroyed`。
- 缓存视图（`cached_view`）沿用上一帧时，里面的原生视图一并沿用：布局、命中和挖空区域保持，场景里图元数变了也对。
- 宿主丢掉了所有原生视图（宿主窗口销毁重建）：调 `platform_views_reset()`，之后的同步把当前视图当作新视图重新创建。
- 宿主应用同步的顺序：销毁、创建、更新参数、更新布局，同一次同步里一气呵成，并且在同一次界面事务里和新一帧画面一起生效（iOS 用 `CATransaction` 关掉隐式动画，Android 在同一个 vsync 的主线程任务里）。`frame` 在提交画面之前调用出口。

### 3.3 同步消息格式

出口 `@mobile.set_platform_view_sink(json => ...)` 收到 UTF-8 JSON 字符串（`@ui.PlatformViewSync::to_json().stringify()`）。字段固定：

```json
{
  "destroy": ["old-id"],
  "create": [
    { "id": "home-map", "kind": "map", "params": { "zoom": 12 },
      "channel": "moonbow/platform_view/map/home-map" }
  ],
  "params": [ { "id": "home-map", "params": { "zoom": 13 } } ],
  "layout": [
    {
      "id": "home-map",
      "frame": [20, 40, 200, 100],
      "clip": [20, 40, 200, 100],
      "clip_rounded": true,
      "clip_radii": [16, 16, 16, 16],
      "covers": [[100, 60, 40, 40]],
      "opacity": 1,
      "visible": true,
      "interactive": true,
      "z": 0,
      "rotated": false
    }
  ]
}
```

矩形都是 `[x, y, width, height]`，窗口逻辑像素。

| 字段 | 含义 |
| --- | --- |
| `frame` | 视图的位置和大小；元素有变换时是变换后的外接矩形；不含裁剪，可能超出窗口 |
| `clip` | 可见区域：`frame` 与祖先裁剪、窗口的交集；宽或高为 0 表示全部被裁掉 |
| `clip_rounded`、`clip_radii` | 裁剪带圆角：`clip` 是外接矩形，四个角（左上、右上、右下、左下）再做圆角遮罩 |
| `covers` | 盖在视图上面的 Moonbow 内容（按实际会画出可见像素的图元算，不含阴影，见 3.4），已和 `clip` 求交并合并成最多 8 块；宿主把它们从视图里挖掉 |
| `opacity`、`visible` | 元素链上的不透明度；`visible = false` 时宿主隐藏视图 |
| `interactive` | 为假时视图不接收触摸 |
| `z` | 本帧所有原生视图里的绘制顺序，0 在最下面；宿主按它排兄弟视图的层叠 |
| `rotated` | 元素带旋转或错切：视图只能放在外接矩形里，不能随元素旋转 |

`create` 里的视图总会随带一份 `layout`。同一个 `id` 换了 `kind` 时先 `destroy` 再 `create`。

宿主还要实现：

```moonbit
pub fn platform_view_event(id : String, kind : Int32, message : String) -> Unit  // 0 已创建 1 创建失败（message 是原因）
pub fn platform_view_hit_test(x : Float, y : Float) -> String                    // 触摸该交给哪个视图，空串是留给 Moonbow
pub fn platform_views_reset() -> Unit
```

### 3.4 层叠方案：原生视图在上，挖空被盖住的部分

原生视图叠在 Moonbow 画布上面。Moonbow 画在它上面的内容（弹层、菜单、悬浮按钮）要盖住它，做法是**挖空**：框架每帧把“绘制顺序在视图之后、又和视图相交的图元”的外接矩形合并成最多 8 块矩形（`covers`），宿主把这些矩形从原生视图里挖掉，露出下面画布上的内容。画在视图之前的内容（页面背景、卡片）不会挖空。

哪些图元算进 `covers`，只看它会不会画出看得见的像素：

- 矩形、背景模糊、文字、图片、路径：算。圆角矩形用自身的外接矩形，不扣圆角，所以卡片每个角多挖出一小块（约 0.21 倍半径平方）。
- **阴影不算**：阴影是弹层周围一圈很淡的渐变，外扩到 3 倍模糊半径，算进来会把弹层四周挖出一大圈，圆角的视图也被挖没。阴影区域留给原生视图。
- alpha 低于 0.04 的图元（纯色、渐变两端、文字颜色、图片和背景模糊的不透明度，包括祖先元素的不透明度乘进去之后）不算；0.04 以上的半透明图元照挖，这是下面“代价”里写明的取舍。
- 背景透明、只有边框的矩形只挖边框的四条边，里面仍是原生视图。

超过 8 块时，反复合并“合并后挖空面积增加最少”的两块（合并后的外接矩形面积，减去两块外接矩形的面积再加回重叠部分），所以彼此最近、形状相配的先合并，不会退化成整体的外接矩形。第一遍先把包含关系的、紧挨着并起来空隙不到五分之一的小矩形（一个词里相邻的字形）并掉。

宿主怎么挖：

| 平台 | 办法 |
| --- | --- |
| iOS、macOS | 视图的 `layer.mask` 设成 `CAShapeLayer`，路径是 `clip`（带圆角时用圆角矩形）减去各 `covers`，填充规则用 even-odd |
| Android | 每个视图包一层 `FrameLayout`，重写 `dispatchDraw`，`canvas.clipOutRect`（API 26+）逐块挖掉 `covers`，`clip` 用 `setClipBounds`，圆角用 `ViewOutlineProvider` + `clipToOutline` |
| 鸿蒙 | 外层容器用 `clip` 和 `mask` 组合，挖空用 `Path` 差集 |
| Windows | 子窗口 `SetWindowRgn`（`CombineRgn` 做差集） |
| Linux | 不支持（见 `docs/host-windows-linux.md` 第 9 节） |

取舍：

- **没选 Flutter 的 hybrid composition**（把画布按原生视图拆成多层，视图夹在层之间）：需要同时维护多个 GPU 表面，Android 和鸿蒙的多表面同步、显存和帧同步开销大，三种图形后端（Metal、GLES、D3D11）都要改成多层输出。
- **没选“在画布上打洞，原生视图放在下面”**：需要渲染器支持透明画布和清除混合，三种图形后端都要新增图元，而且 Android 的 `SurfaceView` 透明叠加、鸿蒙的 `XComponent` 透明背景都有限制。
- **代价**：半透明的 Moonbow 内容盖在原生视图上时，视图在该处被挖空，看到的是画布自己的背景，不是和原生画面混合；没有背景的叠加文字（字幕、水印）会在每个字形的包围盒里露出画布背景，需要叠加在视频上的控件请给它一个背景。最多 8 块矩形的合并只会比实际范围大，不会小，不会漏挖。阴影不挖空，弹层的阴影之下看到的是原生视图本身，没有阴影压在上面。
- **触摸**：被挖空的区域看到的是 Moonbow，所以触摸也留给 Moonbow。不挖空的区域里，只要上层有 Moonbow 的命中区域（例如带内边距、`occlude` 的弹层容器，阴影落在它的内边距上），触摸仍然留给 Moonbow；阴影落在所有命中区域之外的部分，看到的是原生视图，触摸也交给它。

### 3.5 触摸转交

触摸先由宿主容器视图做命中测试：在 `hitTest`（iOS、macOS）/ `onInterceptTouchEvent`（Android）/ 鸿蒙的 `onTouchIntercept` 里调用 `platform_view_hit_test(x, y)`。返回视图编号时，把触摸交给对应的原生视图；返回空串时，触摸交给 Moonbow 的画布。

返回空串的情况：点不在任何视图上；视图的命中区域被上层的 Moonbow 命中区域盖住（弹层、菜单、可点击的悬浮按钮，不论是否 `occlude`）；点在挖空区域里；视图 `interactive = false`、被裁掉或不可见。框架里视图自己的命中区域会 `occlude` 下面的 Moonbow 元素，所以视图下面的元素不会收到悬停和点击。

原生视图拿到触摸之后，滚动容器里的竖向滚动由原生视图自己处理（和所有平台视图系统一样）；需要整块区域能拖动页面滚动的预览用 `interactive = false`。

### 3.6 桌面（macOS、Windows、Linux）

协议相同：桌面宿主在每帧画完之后调用 `Window::take_platform_view_sync()`，把结果交给自己的原生视图层（macOS 的 `NSView` 子视图加在窗口内容视图上，位于 Metal 层上方；Windows 的子 `HWND`，见 `docs/host-windows-linux.md` 第 9 节；Linux 不支持原生视图，原因也在那一节）。macOS 的 AppKit 原点在左下角，`y` 要用内容高度翻转：`y' = contentHeight - y - height`；`layer.mask` 的路径同样要翻转。触摸转交换成鼠标：`NSView.hitTest(_:)` 里调用 `Window::platform_view_at`。桌面没有 `pointer` 入口，鼠标事件走原来的 `dispatch_mouse_event`；有触摸屏的桌面设备按移动端的方式接 `Window::dispatch_pointer`。

---

## 4. 宿主实现清单

每个平台包（`ios/run.mbt`、`android`、`ohos`）：

1. 把原生触点（每个触点按下、移动、抬起、取消）转给 `@mobile.pointer`，处理返回值（第 1.3 节）。
2. 把 `@mobile.event` 里原有的轻点、长按、滚动继续接上；识别器要能被 `pointer` 的返回值取消。
3. 登记出口：`set_platform_view_sink`、`set_background_sink`、`set_edit_menu_sink`（有系统菜单时）、`set_magnifier_sink`（有放大镜时）。出口里调用平台自己的 `extern "C"` 函数。`set_background_sink` 在第一帧和 `Window::set_background` 改了底色时收到颜色，宿主换掉画布外条带（状态栏、导航栏、键盘后面）的颜色和系统栏图标的明暗，并记住它，页面重建时沿用。建议的 C 函数名：

   ```c
   void gpui_mobile_sync_platform_views(moonbit_string_t json);
   void gpui_mobile_set_background(float r, float g, float b, float a);
   // 铺满屏幕：要不要铺满、尺寸的入口（上、右、下、左、键盘，逻辑像素），和系统栏图标的颜色
   void gpui_mobile_bind_insets(int32_t edge_to_edge, void (*insets)(float, float, float, float, float));
   void gpui_mobile_set_system_bars(int32_t status, int32_t navigation);
   void gpui_mobile_show_edit_menu(int32_t token, float x, float y, float w, float h, int32_t available);
   void gpui_mobile_hide_edit_menu(void);
   void gpui_mobile_magnifier(int32_t visible, float focus_x, float focus_y,
                              float finger_x, float finger_y,
                              float center_x, float center_y, float scale);
   ```

4. 把入口函数暴露给原生一侧（和现有的 `frame`、`event`、`edit`、`key` 一样，用 `FuncRef` 传给启动函数）：`edit_menu_action`、`edit_menu_dismissed`、`platform_view_event`、`platform_view_hit_test`、`platform_views_reset`。
5. 原生视图工厂注册表：`kind → (id, params, channel 名) -> 原生视图`。找不到 `kind` 或工厂出错时调 `platform_view_event(id, 1, 原因)`，成功调 `platform_view_event(id, 0, "")`。
6. 容器视图：放在画布上方，重写命中测试调用 `platform_view_hit_test`；按 `z` 排视图；`frame`、`clip`、`clip_radii`、`covers`、`opacity`、`visible` 照上表应用；宿主窗口被销毁（`event(kind=2)`）时框架已调 `reset`，重建后下一次同步会重新创建。
7. 宿主窗口被销毁重建、进程恢复后，原生视图都没了：调 `platform_views_reset()`。

## 5. 测试

- `testing` 里的 `Tester::start_touches(points)` 返回 `TestTouches`，用 `add_finger`、`move_to`、`move_all`（一批移动）、`up`、`up_all`、`cancel`、`advance(ms)` 和 `claimed()` 驱动原始触点；`pinch_at`/`pinch(finder)`、`rotate_at`/`rotate`、`two_finger_pan_at`/`two_finger_pan`、`two_finger_tap_at`/`two_finger_tap` 是常用手势的快捷方式；`touch_tap_at`、`touch_long_press_at`/`touch_long_press` 按移动端宿主的方式交付轻点和长按（`touch_input()` 为真）。
- 原生视图用 `Window::take_platform_view_sync()` 当作假宿主：画一帧，取同步，断言 `create`、`layout`、`covers`；`Window::platform_view_layouts()` 看最近一帧的全部布局；`Window::platform_view_at` 测命中。
- 系统菜单和放大镜用 `Window::take_selection_sync()` 当作假宿主；框架自绘菜单用 `Window::edit_menu_buttons()` 取按钮位置再点。
- `internal/mobile` 的白盒测试用 `set_platform_view_sink` 等出口记录消息，见 `embed_wbtest.mbt`。

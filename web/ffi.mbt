// 导入的 JS 函数，对应 `runtime/moonbow.js` 里的 `imports.moonbow`。
//
// 字符串直接以 JS 字符串传递（`use-js-builtin-string`）。大块的二进制数据（顶点实例、
// 图集页、图片像素、字体）按 `@jsbridge` 的约定打成字符串，一次调用传完。

///|
/// 宿主信息。`what`：0 画布的 CSS 宽，1 CSS 高，2 设备像素比，3 渲染后端（1
/// WebGPU、2 Canvas2D），4 偏好位（1 深色、2 减少动态效果、4 苹果平台、8 触屏
/// 为主），5 页面提供的字体数量，6 根元素的字号除以 16（浏览器设置里的字体大小）。
extern "wasm" fn js_host_info(what : Int32) -> Double = "moonbow" "host_info"

///|
/// 浏览器的语言偏好，逗号分隔（`navigator.languages`）。
extern "wasm" fn js_languages() -> String = "moonbow" "languages"

///|
extern "wasm" fn js_font_length(index : Int32) -> Int32 = "moonbow" "font_length"

///|
extern "wasm" fn js_font_data(index : Int32) -> String = "moonbow" "font_data"

///|
/// 页面开始以来的毫秒数（`performance.now()`），单调递增。
extern "wasm" fn js_now() -> Double = "moonbow" "now"

///|
/// 登记事件入口。JS 把所有输入和生命周期事件交给它，见 `host.mbt` 的 `dispatch`。
extern "wasm" fn js_register(
  entry : FuncRef[
    (Int32, Double, Double, Double, Double, Double, String, String) -> Int32,
  ],
) = "moonbow" "register"

///|
/// 请求下一个动画帧（`requestAnimationFrame`），重复请求只生效一次。
extern "wasm" fn js_request_frame() = "moonbow" "request_frame"

///|
/// `ms` 毫秒后唤醒一次，用来推进定时器和动画；再次调用会替换尚未触发的唤醒。
extern "wasm" fn js_request_wake(ms : Double) = "moonbow" "request_wake"

///|
/// 页面的状态，和 `@ui.Lifecycle` 的顺序一致。
extern "wasm" fn js_lifecycle() -> Int32 = "moonbow" "lifecycle"

///|
/// 地址栏里的完整地址。
extern "wasm" fn js_location() -> String = "moonbow" "location"

///|
/// 改写地址栏，`replace` 为 1 时不加历史记录。浏览器不允许时返回 0。
extern "wasm" fn js_set_location(url : String, replace : Int32) -> Int32 = "moonbow" "set_location"

///|
extern "wasm" fn js_set_cursor(cursor : Int32) = "moonbow" "set_cursor"

///|
extern "wasm" fn js_set_title(title : String) = "moonbow" "set_title"

///|
/// 重建渲染器。异步进行，结果由 `EV_RENDERER_READY` 或 `EV_RENDERER_LOST` 送回。
extern "wasm" fn js_rebuild_renderer() = "moonbow" "rebuild_renderer"

///|
/// 一帧的开始：`width`、`height` 是设备像素，`r`、`g`、`b`、`a` 是清屏颜色。
extern "wasm" fn js_gfx_begin(
  width : Int32,
  height : Int32,
  r : Double,
  g : Double,
  b : Double,
  a : Double,
) = "moonbow" "gfx_begin"

///|
/// 图集页的内容：`color` 为 1 是彩色页（RGBA8），0 是单通道覆盖率页；整页是
/// `width` x `rows` 个像素，`packed` 是 `@jsbridge.pack_bytes` 打包的像素。
extern "wasm" fn js_gfx_atlas_page(
  color : Int32,
  page : Int32,
  width : Int32,
  rows : Int32,
  packed : String,
) = "moonbow" "gfx_atlas_page"

///|
/// 一张图片的一层 mip：`level` 为 0 时新建图片的纹理（`levels` 层），预乘 RGBA8。
extern "wasm" fn js_gfx_image_level(
  id : Int32,
  width : Int32,
  height : Int32,
  levels : Int32,
  level : Int32,
  packed : String,
) = "moonbow" "gfx_image_level"

///|
extern "wasm" fn js_gfx_image_remove(id : Int32) = "moonbow" "gfx_image_remove"

///|
/// 某类图元的实例数据：`kind` 见 `render.mbt` 的 `KIND_*`，`packed` 是
/// `@jsbridge.pack_floats` 打包的 `count` 个实例。
extern "wasm" fn js_gfx_instances(kind : Int32, count : Int32, packed : String) = "moonbow" "gfx_instances"

///|
/// 只给 Canvas2D 渲染器：下一条路径的原文，一帧里按绘制顺序逐条传。`head` 是它的图元头在
/// `KIND_PATH` 的第几个槽，`stroke` 是描边宽度（负数是填充），其余见 `@scene.PathOutline`；
/// 最后四个数是轮廓的包围盒。
extern "wasm" fn js_gfx_path(
  data : String,
  head : Int32,
  scale : Double,
  stroke : Double,
  cap : String,
  join : String,
  x : Double,
  y : Double,
  width : Double,
  height : Double,
) = "moonbow" "gfx_path"

///|
/// 背景模糊的计划：工作区尺寸、图层数，以及 `passes` 个 pass（每个 pass 五个数：
/// 源、目标、宽、高、是否保留已有内容）。
extern "wasm" fn js_gfx_blur(
  width : Int32,
  height : Int32,
  layers : Int32,
  passes : Int32,
  packed : String,
) = "moonbow" "gfx_blur"

///|
/// 画一批同类图元：`arg` 是精灵所用的图集页或图片编号。
extern "wasm" fn js_gfx_draw(
  kind : Int32,
  arg : Int32,
  start : Int32,
  count : Int32,
) = "moonbow" "gfx_draw"

///|
/// 图层边界和背景模糊。`start`、`count` 是这一批在同类效果里的序号范围，
/// `pass_start`..`pass_end` 是 GPU 后端要执行的滤镜 pass，`opacity` 是图层结束时的
/// 不透明度。
extern "wasm" fn js_gfx_effect(
  kind : Int32,
  start : Int32,
  count : Int32,
  pass_start : Int32,
  pass_end : Int32,
  opacity : Double,
) = "moonbow" "gfx_effect"

///|
extern "wasm" fn js_gfx_end() = "moonbow" "gfx_end"

///|
/// 输入法：`enabled` 为 1 时聚焦隐藏的输入框并把它放在光标矩形（CSS 像素，相对
/// 画布左上角）处，`reset` 为 1 时丢弃正在进行的组字；`keyboard` 是软键盘布局，
/// 见 `input_mode`。
extern "wasm" fn js_ime_state(
  enabled : Int32,
  reset : Int32,
  x : Double,
  y : Double,
  width : Double,
  height : Double,
  keyboard : Int32,
) = "moonbow" "ime_state"

///|
extern "wasm" fn js_clipboard_write(text : String) = "moonbow" "clipboard_write"

///|
/// 最近一次读到的剪贴板文字；为空字符串表示没有。
extern "wasm" fn js_clipboard_read() -> String = "moonbow" "clipboard_read"

///|
/// 读屏树的更新（AccessKit 的 `TreeUpdate` JSON）。
extern "wasm" fn js_a11y_update(json : String) = "moonbow" "a11y_update"

///|
extern "wasm" fn js_a11y_announce(text : String, assertive : Int32) = "moonbow" "a11y_announce"

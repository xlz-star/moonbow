# 窗口：显示器、位置和状态、种类、弹层

macOS、Windows、Linux 上的多窗口接口。手机和网页只有一个画面：`App::displays` 返回一台显示器，区域就是画面；
`App::open_window` 调用 `on_error`；窗口操作返回 `false`，什么也不做。用 `App::supports` 查询平台能做什么。

演示：`moon run examples/kit_window --target native`，切到最后一页“窗口”。

| `WindowFeature` | macOS | Windows | Linux X11 | Linux Wayland |
|---|---|---|---|---|
| `MultipleWindows`、`Resize`、`State` | 有 | 有 | 有 | 有 |
| `Position`、`AlwaysOnTop` | 有 | 有 | 有 | 没有，协议不允许 |
| `Transparent` | 有 | 有 | 要有合成器在运行 | 有 |
| `Blur` | 有 | Windows 11 22H2 起 | 没有 | 没有 |
| `PopupWindows` | 有 | SDL ≥ 3.4 | SDL ≥ 3.4，要有合成器 | SDL ≥ 3.4 |

`supports` 要在 `platform.run` 的回调里和之后调用，之前都是 `false`。

## 坐标

- **窗口坐标**：逻辑像素，原点是内容区左上角。界面、事件、弹层都用它。
- **桌面坐标**：窗口位置和显示器区域用系统自己的单位，原点是主显示器左上角，y 向下，副屏可以是负的。macOS、Wayland
  是逻辑像素，Windows、X11 是物理像素。`DisplayInfo::unit` 是一个逻辑像素占多少桌面坐标。
- 窗口的宽高始终是内容区的逻辑像素，位置始终是外框（含标题栏）的左上角。

## 显示器

```moonbit
for display in app.displays() { // 主显示器在最前
  println("\{display.name} \{display.bounds} 可用 \{display.work_area} 缩放 \{display.scale}")
}
let sub = app.observe_displays(app => println("现在有 \{app.displays().length()} 台"))
```

`id` 重启后不变，可以保存：macOS 是显示器的 UUID，Windows 是设备接口路径，Linux 是显示器名字（同名的加编号）。换接口后可能会变。
`Window::display` 是窗口所在的显示器。

## 位置和状态

`Window::geometry` 是此刻的位置、大小、状态（`Normal`、`Minimized`、`Maximized`、`Fullscreen`），`Window::observe_geometry`
在变化时通知。`Window::placement` 是可以保存的区域：最大化、全屏、最小化时是还原之后的区域。

### 下次启动回到原处

```moonbit
fn main {
  let app = @ui.App::new()
  @paths.set_app_id("com.example.notes")
  let prefs = @prefs.open(app) catch { _ => @prefs.memory() }
  let placement = match prefs.get_string("window") {
    Some(text) => @ui.WindowPlacement::decode(text)
    None => None
  }
  @platform.run(
    app,
    @platform.WindowOptions::new(title="笔记", width=900.0, height=600.0, placement?),
    (window, app) => {
      window.set_root(app.new_entity(Notes::new))
      window.observe_geometry((_, window, _) => {
        if window.placement() is Some(placement) {
          prefs.set_string("window", placement.encode())
        }
      })
      |> ignore
    },
  )
}
```

拖动窗口时会连续通知，`prefs` 自己合并写盘。之后的窗口用 `App::open_window(placement?=…)`。没有保存过、内容损坏时用 `width`、`height`。

`placement` 自动经过 `WindowPlacement::fit_to`，结果一定在可见范围内：

- 显示器还在、没变：原样恢复，包括拖出去一部分的窗口，只要标题栏还够得着；
- 显示器挪了位置、换了分辨率或缩放：跟着它挪，收进可用区域，放不下就缩小；
- 显示器不在了：放到和原区域重叠最多的那台，都不重叠时放到主显示器。

**Wayland 不允许应用知道和设置窗口位置**：`position` 是 `None`，只恢复大小和最大化、全屏状态，位置由合成器决定，`position`、
`display` 参数被忽略。

## 运行中控制

`move_to`、`resize_to`、`set_minimum_size`、`set_maximum_size`、`set_resizable`、`set_always_on_top`、`minimize`、`maximize`、
`set_fullscreen`、`restore`、`activate`。除 `activate` 外都返回平台支不支持，在本轮事件处理完后执行，结果用 `observe_geometry` 得知。
窗口管理器可以拒绝或改动请求。`tiled_edges` 返回窗口贴住了可用区域的哪几条边，自绘标题栏据此去掉圆角。

## 窗口种类

`App::open_window` 的 `kind`，配合 `parent`：

| `WindowKind` | 行为 |
|---|---|
| `Normal` | 普通窗口 |
| `Floating(focusable~)` | 浮动面板：在普通窗口上面，不进任务栏。`focusable=false` 时打开、点击都不抢焦点，也收不到键盘 |
| `Modal` | 模态子窗口：在父窗口上面，打开期间父窗口不响应鼠标、键盘、输入法、拖放和读屏动作，点它会激活子窗口。必须给 `parent` |
| `Popup(PopupAnchor)` | 弹层窗口：没有边框，不抢焦点，贴在父窗口的锚点旁，放不下时换到另一侧，跟着父窗口移动。必须给 `parent` |

父窗口关闭时子窗口一起关闭：先问子窗口的 `on_close_requested`，有一个拒绝就都不关，并把它带到前台。`parent` 对 `Normal`、`Floating`
也有这个作用。

`backdrop`：`Transparent` 透出后面的窗口，`Blurred` 再加系统的模糊（macOS、Windows 11 的亚克力），`Mica` 是 Windows 11 的云母。系统不支持
模糊时等于 `Transparent`。根视图不要画不透明的底色，否则看不到后面。

## 弹层超出窗口

```moonbit
app.set_popup_windows(true) // 默认关闭
```

打开后，`kit` 的菜单、子菜单、右键菜单、菜单栏、选择框、组合框、弹出框（日期选择放在里面）、悬停卡片和提示在窗口里放得下时仍画在窗口里，
放不下才放进单独的弹层窗口。内容仍属于原窗口的元素树：焦点、键盘、Esc、点外面关闭、多级子菜单和读屏都和画在窗口里时一样。窗口
失去激活、最小化时关闭，移动后按屏幕重新定位。

自己写的弹层用 `Positioner::popup_window(on_dismiss=…)`，要放在 `deferred` 里；`on_dismiss` 里把弹层关掉。指定了 `boundary` 的不超出。
按窗口大小决定弹层尺寸的地方，用 `Window::overlay_area` 代替 `viewport_size`。

- 没有合成器的 X11 上建不了透明窗口，弹层留在窗口里；运行中发现驱动不支持透明时同样退回，并调用一次 `on_error`。
- Wayland 上应用不知道窗口离屏幕边有多远：弹层往首选方向展开，由合成器推回屏幕里，不会翻到另一侧。

## 测试

```moonbit
@testing.run(t => {
  t.set_displays([
    @testing.fake_display("main", 0.0, 0.0, 1440.0, 900.0, top_bar=25.0, primary=true),
    @testing.fake_display("left", -1920.0, 0.0, 1920.0, 1080.0),
  ])
  t.move_window(-1800.0, 100.0)
  t.app().set_popup_windows(true)
  // … 打开菜单之后
  assert_eq(t.window().popup_surfaces().length(), 1)
})
```

`set_displays` 之后窗口才有位置，`App::open_window` 开的窗口用 `t.windows()` 取得；再次调用是插拔显示器。`positioned=false` 模拟 Wayland。
弹层里的元素照常用 `find`、`tap` 操作，坐标是原窗口的窗口坐标。

## 实现

| 文件 | 内容 |
|---|---|
| `ui/display.mbt`、`ui/window_placement.mbt`、`ui/window_control.mbt` | 显示器和能力、保存和恢复、操作和父子关系，都不碰系统接口 |
| `ui/popup_surface.mbt` | 超出窗口的弹层：每帧一份 `Window::popup_surfaces`，各有自己的场景 |
| `platform/macos_windows.mbt`、`.c` | macOS：`NSScreen`、`NSWindow`、`NSPanel` |
| `platform/sdl_windows.mbt`、`.h.inc` | Windows、Linux：SDL3 的窗口和弹层窗口 |
| `testing/desktop.mbt` | 测试用的假桌面 |

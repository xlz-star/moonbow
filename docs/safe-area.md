# 铺满屏幕、安全区和软键盘

移动端默认把画布放在状态栏、刘海、手势条和软键盘以外，应用不用管它们。想让背景、图片或半透明的导航栏铺到这些地方后面，在启动时打开 `edge_to_edge`：

```moonbit nocheck
@ios.run(app, edge_to_edge=true, (window, app) => {
  window.set_root(app.new_entity(_ => Home::{  }))
})
```

`@android.run`、`@ohos.run` 的参数相同。打开之后画布和屏幕一样大，被盖住多少由应用自己留出来。

## 留出位置

`window.insets()` 返回被系统占住的尺寸，单位是逻辑像素，和 GPUI 的 `WindowInsets` 相同：

| 字段或方法 | 含义 |
|---|---|
| `safe_area` | 状态栏、刘海、导航栏和手势条占住的四边 |
| `ime` | 软键盘占住的四边，目前只有底边。从屏幕底边量起，已经包含手势条 |
| `effective()` | 每一边取上面两个里较大的，内容要避开的就是它 |

尺寸变化时整个窗口重绘，所以在 `render` 里直接读：

```moonbit nocheck
impl @ui.Render for Home with fn render(self, window, _) {
  let insets = window.insets().effective()
  @ui.div()
  .size_full()
  .bg(@scene.rgb(0x0F172AU))
  .pt(insets.top)
  .child(
    @ui.div()
    .id("list")
    .flex_1()
    .overflow_y_scroll(self.scroll)
    // 内容可以从手势条和键盘后面滚过去，最后一项仍然能滚到它们上面
    .child(@ui.div().flex_none().pb(insets.bottom).child(self.content())),
  )
  .into_any()
}
```

- 不要把 `safe_area` 和 `ime` 相加，键盘弹出时底部会多空出一条手势条的高度。
- `window.safe_bounds()` 直接给出没被盖住的矩形，自己给弹层定位时用。
- 桌面、浏览器和没打开 `edge_to_edge` 的应用里它们都是 0，同一份界面代码不用分平台。

## 软键盘

键盘弹出时画布大小不变，`ime.bottom` 跟着键盘升高。正在输入的框被挡住时，框架滚动它外层的容器把光标露出来。滚动范围要够：把 `insets.bottom` 加进滚动内容的底部内边距，否则最后一个输入框滚不上来。

iOS 和 Android 11 以上，键盘动画期间每帧更新高度；Android 10 和鸿蒙只在键盘弹出、收起时更新一次。

## 系统栏图标

时间、电量这些图标默认按窗口底色（`Window::set_background`）的明暗选深浅。状态栏后面画的是别的颜色时自己指定：

```moonbit nocheck
// 顶部是深色图片，底部是浅色标签栏
window.set_system_bars(status=Light, navigation=Dark)
```

`Light` 是浅色图标，用在深色背景上。每次调用都重新决定两栏，不传的那一栏跟着底色。iOS 手势条的颜色由系统决定，`navigation` 在 iOS 上不起作用。

## 组件

`kit` 的对话框、右键菜单、下拉、提示和通知自动避开被盖住的地方，遮罩仍然铺满屏幕。`Sheet::render` 默认停在手势条和键盘上面；要让卡片的底色铺到屏幕底边，传 `inset=0`，再在卡片里留出 `insets.bottom`。

`Positioner` 也收在 `safe_bounds` 里。要盖住整个窗口，用 `margin_edges` 传负的 `insets`，或者直接用铺满窗口的 `div`。

## 测试

```moonbit nocheck
t.set_insets(safe_area={ top: 50.0, right: 0.0, bottom: 34.0, left: 0.0 }, keyboard=300.0)
```

## 已有工程

宿主文件由 `mb` 在构建时同步。自己复制过宿主文件的工程，Android 更新 `GPUIActivity.java`，鸿蒙更新 `GPUIController.ets` 和 `types/Index.d.ts`；页面和 Ability 的代码不用改。

// 第三批组件的演示（四）：停靠面板区。中心两个 Tab 页，左边文件和大纲，右边属性，下面控制台；
// 可以拖动分隔条、折叠、拖标签重排或拖到别处拆分，布局会序列化。

///|
pub let dock_demo_width : Float = 1000.0

///|
pub let dock_demo_height : Float = 600.0

///|
fn dd_body(title : String, lines : Array[String]) -> @ui.AnyElement {
  let c = @kit.Theme::global().colors
  let body = @kit.v_flex().size_full().p(12.0).gap(6.0).text_size(13.0)
  body.child(@ui.div().font_weight(600).child(title)) |> ignore
  for line in lines {
    body.child(@ui.div().text_color(c.muted_foreground).child(line)) |> ignore
  }
  body.into_any()
}

///|
pub struct DockDemo {
  state : @ui.Entity[@kit.DockState]
  /// 有没有按窗口宽度定过两侧停靠区的开合，只在第一帧定一次
  mut fitted : Bool
}

///|
pub fn DockDemo::new(cx : @ui.Context[DockDemo]) -> DockDemo {
  let state = cx.new_entity(@kit.DockState::new)
  state.update(cx.app(), (s, scx) => {
    s.register(
      @kit.DockPanel::new("files", "文件", (_, _) => {
        dd_body("文件", [
          "src/", "  main.mbt", "  dock.mbt", "docs/", "README.md",
        ])
      }).icon(Folder),
    )
    s.register(
      @kit.DockPanel::new("outline", "大纲", (_, _) => {
        dd_body("大纲", [
          "DockModel", "DockState", "DockArea", "dock_drop_zone",
        ])
      }),
    )
    s.register(
      @kit.DockPanel::new("editor", "editor.mbt", (_, _) => {
        dd_body("editor.mbt", ["fn main {", "  println(\"hello\")", "}"])
      }).icon(File),
    )
    s.register(
      @kit.DockPanel::new("preview", "预览", (_, _) => {
        dd_body("预览", [
          "拖动标签可以重排，", "拖到内容区的边缘会拆分出新的区域。",
        ])
      }),
    )
    s.register(
      @kit.DockPanel::new("props", "属性", (_, _) => {
        dd_body("属性", ["宽度  320", "高度  240", "颜色  #3B82F6"])
      }),
    )
    s.register(
      @kit.DockPanel::new("console", "控制台", (_, _) => {
        dd_body("控制台", [
          "> moon test", "Total tests: 888, passed: 888, failed: 0.",
        ])
      }),
    )
    s.set_center(@kit.dock_tabs(["editor", "preview"]), scx)
    s.set_dock(Left, @kit.dock_tabs(["files", "outline"]), scx, size=210.0)
    s.set_dock(Right, @kit.dock_tabs(["props"]), scx, size=190.0)
    s.set_dock(Bottom, @kit.dock_tabs(["console"]), scx, size=130.0)
  })
  { state, fitted: false, }
}

///|
pub impl @ui.Render for DockDemo with fn render(self, window, cx) {
  let c = @kit.Theme::global().colors
  if !self.fitted {
    self.fitted = true
    // 手机竖屏放不下三栏，中心区会被挤没：先收起两侧，点边上的按钮展开
    if is_narrow(window) {
      self.state.update(cx.app(), (s, scx) => {
        s.set_dock_open(Left, false, scx)
        s.set_dock_open(Right, false, scx)
      })
    }
  }
  @ui.div()
  .size_full()
  .bg(c.background)
  .text_color(c.foreground)
  .child(@kit.DockArea::new("dock", self.state))
  .into_any()
}

// 展示页每一页（浅色）都过无障碍检查：可以操作的节点有名字，图片有描述或标成装饰。
//
// `KitGallery` 的各页按页号切换，每页按展示页的尺寸画一帧再检查。

///|
/// 和展示页的应用一样的全局设置：组件按键、浅色主题、提示；关掉动态效果让动画一帧到位。
fn gallery_setup(app : @ui.App) -> Unit {
  @kit.setup(app)
  @kit.Theme::change(Light, app)
  @kit.TooltipDefaults::new().install(app)
  app.set_reduce_motion(true)
}

///|
/// 检查展示页的第 `page` 页。
fn check_page(page : Int32) -> Unit raise {
  @testing.run(
    width=@kit_gallery.width,
    height=@kit_gallery.height,
    setup=gallery_setup,
    t => {
      let gallery = t.app().new_entity(@kit_gallery.KitGallery::new)
      t.mount(_ => @kit.Root::from_view(gallery)) |> ignore
      t.update(gallery, (this, cx) => this.set_page(page, cx))
      t.redraw()
      t.expect_accessible()
      t.allow_pending()
    },
  )
}

///|
test "无障碍：基础组件页" {
  check_page(0)
}

///|
test "无障碍：标签与滑块页" {
  check_page(1)
}

///|
test "无障碍：弹层与提示页" {
  check_page(2)
}

///|
test "无障碍：对话框页" {
  check_page(3)
}

///|
test "无障碍：菜单页" {
  check_page(4)
}

///|
test "无障碍：下拉选择页" {
  check_page(5)
}

///|
test "无障碍：组合框页" {
  check_page(6)
}

///|
test "无障碍：表格页" {
  check_page(7)
}

///|
test "无障碍：导航页" {
  check_page(8)
}

///|
test "无障碍：数据页" {
  check_page(9)
}

///|
test "无障碍：输入与选择页" {
  check_page(10)
}

///|
test "无障碍：轮播页" {
  check_page(11)
}

///|
test "无障碍：图表页" {
  check_page(12)
}

///|
test "无障碍：设置页页" {
  check_page(13)
}

///|
test "无障碍：通知页" {
  check_page(14)
}

///|
test "无障碍：停靠面板页" {
  check_page(15)
}

///|
test "无障碍：手机滚动页" {
  check_page(16)
}

///|
test "无障碍：剪贴板与文件页" {
  check_page(17)
}

///|
test "无障碍：窗口页" {
  check_page(18)
}

///|
test "无障碍：WebSocket 页" {
  check_page(19)
}

///|
test "无障碍：生命周期与链接页" {
  check_page(20)
}

///|
test "无障碍：后台计算页" {
  check_page(21)
}

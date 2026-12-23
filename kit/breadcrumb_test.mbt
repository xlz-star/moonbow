// 面包屑的测试：点击、Tab 加回车、禁用、最后一项的颜色、从右往左。

///|
fn crumbs(log : Array[String]) -> @ui.AnyElement {
  @ui.div()
  .child(
    @kit.Breadcrumb::new("bc")
    .child(
      @kit.BreadcrumbItem::new("首页").on_click((_, _, _) => {
        log.push("首页")
      }),
    )
    .child(
      @kit.BreadcrumbItem::new("文档")
      .disabled(true)
      .on_click((_, _, _) => log.push("文档")),
    )
    .child(
      @kit.BreadcrumbItem::new("指南").on_click((_, _, _) => {
        log.push("指南")
      }),
    )
    .child(@kit.BreadcrumbItem::new("安装")),
  )
  .into_any()
}

///|
test "面包屑：点击有处理函数的项调用它；禁用的项和没有处理函数的项点不动" {
  for mode in [@testing.InputMode::Mouse, Touch] {
    kit_run(input=mode, width=400.0, t => {
      let log : Array[String] = []
      t.mount_element(() => crumbs(log))
      t.tap(@testing.by_text("首页"))
      t.tap(@testing.by_text("文档"))
      t.tap(@testing.by_text("指南"))
      t.tap(@testing.by_text("安装"))
      assert_eq(log, ["首页", "指南"])
    })
  }
}

///|
test "面包屑：Tab 按顺序聚焦可点的项，跳过禁用的和没有处理函数的；回车、空格激活" {
  kit_run(width=400.0, t => {
    let log : Array[String] = []
    t.mount_element(() => crumbs(log))
    t.press("tab enter")
    t.press("tab space")
    assert_eq(log, ["首页", "指南"])
    // 再按 Tab 离开面包屑：没有别的可聚焦项了，焦点回到开头
    t.press("tab enter")
    assert_eq(log, ["首页", "指南", "首页"])
  })
}

///|
test "面包屑：最后一项是前景色，其余是次要文字色；禁用的最后一项也是次要色" {
  kit_run(width=400.0, t => {
    let log : Array[String] = []
    t.mount_element(() => crumbs(log))
    let theme = @kit.Theme::global()
    let color = (text : String) => {
      t.one(@testing.by_text(text)).node.color.unwrap()
    }
    assert_true(near(color("安装"), theme.colors.foreground))
    assert_true(near(color("首页"), theme.colors.muted_foreground))
    assert_true(near(color("文档"), theme.colors.muted_foreground))
    t.mount_element(() => {
      @ui.div()
      .child(
        @kit.Breadcrumb::new("d")
        .child(@kit.BreadcrumbItem::new("甲"))
        .child(@kit.BreadcrumbItem::new("乙").disabled(true)),
      )
      .into_any()
    })
    assert_true(near(color("乙"), theme.colors.muted_foreground))
  })
}

///|
test "面包屑：从右往左时第一项在最右边，往左依次排下去，各项之间有箭头" {
  kit_run(width=400.0, direction=Rtl, t => {
    let log : Array[String] = []
    t.mount_element(() => crumbs(log))
    let x = (text : String) => t.one(@testing.by_text(text)).node.bounds.x
    assert_true(x("首页") > x("文档"))
    assert_true(x("文档") > x("指南"))
    assert_true(x("指南") > x("安装"))
    // 三个箭头
    assert_eq(t.count(@testing.by_kind(Svg)), 3)
  })
}

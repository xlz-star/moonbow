// 展示页的页签和窄屏排版：16 页在窄窗口里也够得着，手机竖屏上内容不排到屏幕外。

///|
test "展示页页签：窄窗口里当前页的标签滚进可见区域，键盘能换页，菜单按钮在窗口里" {
  @testing.run(width=600.0, height=700.0, setup=gallery_setup, t => {
    let gallery = t.app().new_entity(@kit_gallery.KitGallery::new)
    t.mount(_ => @kit.Root::from_view(gallery)) |> ignore
    t.update(gallery, (this, cx) => this.set_page(15, cx))
    // 页签画过一帧才知道位置，下一帧滚过去
    t.redraw()
    t.redraw()
    let last = t.one(@testing.by_text("停靠面板")).node.bounds
    assert_true(last.x >= 0.0 && last.x + last.width <= 600.0)
    let menu = t.semantic(@testing.by_role(Button, name="More tabs"))
    assert_true(menu.node.bounds().unwrap().x1 <= 600.0)
    // Tab 先到深色主题开关，再到页签条（落在当前页的标签上），左键移到前一页，回车打开
    t.press("tab tab left enter")
    t.redraw()
    t.expect_one(@testing.by_text("全部关闭"))
    assert_eq(
      t.semantic(@testing.by_role(Tab, name="通知")).is_selected(),
      Some(true),
    )
    t.allow_pending()
  })
}

///|
/// 手机竖屏的宽度下，每一页的文字、能点的和能滚的东西都在屏幕里。自己会横向滚动的
/// 容器（标签条、数据表格、轮播）里面的内容不算，容器本身要算。
fn check_narrow(width : Float) -> Unit raise {
  let outside : Array[String] = []
  for page in 0..<16 {
    @testing.run(width~, height=3600.0, setup=gallery_setup, t => {
      let gallery = t.app().new_entity(@kit_gallery.KitGallery::new)
      t.mount(_ => @kit.Root::from_view(gallery)) |> ignore
      t.update(gallery, (this, cx) => this.set_page(page, cx))
      t.redraw()
      t.redraw()
      let content = @testing.by_predicate("内容", n => {
        n.text is Some(_) || n.clickable || n.scrollable
      })
      for e in t.all(content) {
        let b = e.node.bounds
        if b.x >= -0.5 && b.x + b.width <= width + 0.5 {
          continue
        }
        let scrolls = e.ancestors
          .iter()
          .any(a => {
            // 整页的竖向滚动区和窗口一样宽，不算
            (a.scrollable && a.bounds.width < width) ||
            (
              a.id is Some(id) &&
              (id == "table-state" || id.has_prefix("carousel"))
            )
          })
        if !scrolls {
          outside.push(
            "第 \{page} 页 \{e.node.id.unwrap_or("")} \{e.node.text.unwrap_or("")} x=\{b.x} 宽 \{b.width}",
          )
        }
      }
      t.allow_pending()
    })
  }
  assert_eq(outside, [])
}

///|
test "窄屏：402 宽（iPhone）时内容不排到屏幕外" {
  check_narrow(402.0)
}

///|
test "窄屏：360 宽（常见 Android）时内容不排到屏幕外" {
  check_narrow(360.0)
}

///|
test "窄屏：停靠面板收起两侧，中心的编辑器看得见；宽窗口里两侧照常展开" {
  for (width, open) in [((402.0 : Float), false), (1180.0, true)] {
    @testing.run(width~, height=900.0, setup=gallery_setup, t => {
      let gallery = t.app().new_entity(@kit_gallery.KitGallery::new)
      t.mount(_ => @kit.Root::from_view(gallery)) |> ignore
      t.update(gallery, (this, cx) => this.set_page(15, cx))
      t.redraw()
      t.redraw()
      assert_true(t.one(@testing.by_text("fn main {")).node.visible is Some(_))
      assert_eq(t.exists(@testing.by_text("README.md")), open)
      t.allow_pending()
    })
  }
}

///|
test "手机横屏：设置页的内容区滚动时侧栏不动" {
  @testing.run(width=874.0, height=402.0, setup=gallery_setup, t => {
    let gallery = t.app().new_entity(@kit_gallery.KitGallery::new)
    t.mount(_ => @kit.Root::from_view(gallery)) |> ignore
    t.update(gallery, (this, cx) => this.set_page(13, cx))
    t.redraw()
    t.redraw()
    let y = (text : String) => t.one(@testing.by_text(text)).node.bounds.y
    let (sidebar, content) = (y("通用"), y("控制整个应用的配色"))
    t.scroll(@testing.by_id("prefs-content"), dy=60.0)
    t.redraw()
    assert_eq(y("控制整个应用的配色"), content - 60.0)
    assert_eq(y("通用"), sidebar)
    t.allow_pending()
  })
}

///|
test "手机横屏：左下角的通知在可见区里" {
  @testing.run(width=874.0, height=402.0, setup=gallery_setup, t => {
    let gallery = t.app().new_entity(@kit_gallery.KitGallery::new)
    t.mount(_ => @kit.Root::from_view(gallery)) |> ignore
    t.update(gallery, (this, cx) => this.set_page(14, cx))
    t.redraw()
    t.tap(@testing.by_id("clear"))
    t.pump(ms=1000.0)
    t.tap(@testing.by_id("push-left"))
    t.redraw()
    let text = t.one(@testing.by_text("出现在左下角。")).node.bounds
    assert_true(text.y > 200.0 && text.bottom() < 402.0)
    t.allow_pending()
  })
}

///|
test "触屏：每一页刚打开时，点页面外的开关都有反应，再点一次又切回来" {
  for size in [((402.0 : Float), (874.0 : Float)), (874.0, 402.0)] {
    let (width, height) = size
    for page in 0..<16 {
      @testing.run(width~, height~, input=Touch, setup=gallery_setup, t => {
        let gallery = t.app().new_entity(@kit_gallery.KitGallery::new)
        t.mount(_ => @kit.Root::from_view(gallery)) |> ignore
        t.update(gallery, (this, cx) => this.set_page(page, cx))
        t.redraw()
        t.redraw()
        for dark in [true, false] {
          t.tap(@testing.by_id("dark").at(0))
          t.redraw()
          assert_eq((page, @kit.Theme::global().is_dark()), (page, dark))
        }
        t.allow_pending()
      })
    }
  }
}

///|
test "触屏：每一页快速滑到底、再滑回顶以后都停得下来，不会一直要求重画" {
  for page in 0..<16 {
    @testing.run(width=402.0, height=874.0, input=Touch, setup=gallery_setup, t => {
      let gallery = t.app().new_entity(@kit_gallery.KitGallery::new)
      t.mount(_ => @kit.Root::from_view(gallery)) |> ignore
      t.update(gallery, (this, cx) => this.set_page(page, cx))
      t.redraw()
      t.redraw()
      let scroll = (phase : @ui.TouchPhase, dy : Float) => {
        t
        .window()
        .dispatch_scroll({
          position: { x: 200.0, y: 500.0, },
          delta_x: 0.0,
          delta_y: dy,
          modifiers: @ui.Modifiers::none(),
          precise: true,
          touch_phase: phase,
        })
      }
      scroll(Started, 0.0) |> ignore
      for dy in ([-2000.0, 2000.0] : Array[Float]) {
        let mut frames = 0
        while scroll(Moved, dy) && frames < 400 {
          frames += 1
          t.redraw()
        }
        assert_eq((page, dy, frames < 400), (page, dy, true))
      }
      t.allow_pending()
    })
  }
}

///|
test "触屏：每一页里竖滑都留给页面滚动，只有竖向轮播自己接" {
  // 最后一页是停靠面板：分隔条和标签要能往任何方向拖
  for page in 0..<15 {
    @testing.run(width=402.0, height=874.0, input=Touch, setup=gallery_setup, t => {
      let gallery = t.app().new_entity(@kit_gallery.KitGallery::new)
      t.mount(_ => @kit.Root::from_view(gallery)) |> ignore
      t.update(gallery, (this, cx) => this.set_page(page, cx))
      t.redraw()
      t.redraw()
      let pager = @testing.by_id("carousel-v")
      let pager = if t.exists(pager) {
        Some(t.one(pager).node.bounds)
      } else {
        None
      }
      let wrong : Array[(Int32, Int32)] = []
      let mut time = 0.0
      for y = 200; y < 860; y = y + 30 {
        for x = 20; x < 400; x = x + 60 {
          let mut claimed = false
          let send = (phase : @ui.PointerPhase, dy : Float) => {
            time += 16.0
            let hit = t
              .window()
              .dispatch_pointer({
                id: 1,
                phase,
                position: {
                  x: Float::from_int(x) - dy / 8.0,
                  y: Float::from_int(y) + dy,
                },
                time,
                more: false,
              })
            claimed = claimed || hit
          }
          send(Down, 0.0)
          for step in 1..<8 {
            send(Move, Float::from_int(step) * -4.0)
          }
          send(Up, -28.0)
          let own = pager is Some(b) &&
            b.contains(Float::from_int(x), Float::from_int(y))
          if claimed != own {
            wrong.push((x, y))
          }
        }
      }
      assert_eq((page, wrong), (page, []))
      t.allow_pending()
    })
  }
}

///|
test "设置页的“深色模式”和页面外的主题开关一致，点它切换整个应用" {
  @testing.run(width=1000.0, height=800.0, setup=gallery_setup, t => {
    let gallery = t.app().new_entity(@kit_gallery.KitGallery::new)
    t.semantic_nodes() |> ignore
    t.mount(_ => @kit.Root::from_view(gallery)) |> ignore
    t.update(gallery, (this, cx) => this.set_page(13, cx))
    t.redraw()
    let setting = @testing.by_role(Switch, name="深色模式")
    assert_eq(t.semantic(setting).toggled(), Some(False))
    t.tap(@testing.by_id("dark").at(0))
    t.redraw()
    assert_eq(t.semantic(setting).toggled(), Some(True))
    t.tap(@testing.by_id("dark").descendant(of=@testing.by_id("dark-control")))
    t.redraw()
    assert_false(@kit.Theme::global().is_dark())
    assert_eq(t.semantic(setting).toggled(), Some(False))
    t.allow_pending()
  })
}

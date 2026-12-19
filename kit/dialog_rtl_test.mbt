// 对话框的布局方向：gpui-kit 里底栏（`footer.rs`）、警示对话框头部（`alert_dialog.rs`）、
// 关闭按钮（`dialog.rs`）和根层（`root.rs`）读全局的布局方向。参考实现里这几处没有
// 单独的测试，这里按它们的代码写：从右往左时整体镜像，主要的操作、关闭按钮仍然在
// 终点边，文字从右边起。

///|
/// 同 `dialog_run`，先把全局布局方向设成从右往左（`rtl`）或从左往右。
fn dialog_rtl_run(
  rtl : Bool,
  body : (DialogHarness) -> Unit raise,
  fonts~ : @testing.Fonts = Empty,
) -> Unit raise {
  dialog_run(fonts~, h => {
    @ui.LayoutDirection::set_global(if rtl { Rtl } else { Ltr }, h.app)
    h.draw()
    body(h)
  })
}

///|
/// 场景里这个纯色矩形的范围。
fn dialog_quad_bounds(h : DialogHarness, shade : @scene.Rgba) -> @scene.Bounds {
  for quad in h.window.scene().quads() {
    if quad.background == Solid(shade) {
      return quad.bounds
    }
  }
  abort("场景里没有这个颜色的矩形")
}

///|
test "底栏：从右往左时整排镜像，最后一个（主要的）按钮贴着终点边（左边），第一个在它右边" {
  let cancel = @scene.rgb(0x112233U)
  let ok = @scene.rgb(0x445566U)
  // 终点边到按钮外沿的距离：从左往右量右边，从右往左量左边
  let gaps = []
  for rtl in [false, true] {
    dialog_rtl_run(rtl, h => {
      h.show((dialog, _, _) => {
        dialog
        .title("镜像")
        .footer(
          @kit.DialogFooter::new()
          .child(@ui.div().w(60.0).h(30.0).bg(cancel))
          .child(@ui.div().w(60.0).h(30.0).bg(ok)),
        )
      })
      let surface = h.surface(0)
      let first = dialog_quad_bounds(h, cancel)
      let last = dialog_quad_bounds(h, ok)
      if rtl {
        assert_true(last.x < first.x)
        gaps.push(last.x - surface.x)
      } else {
        assert_true(first.x < last.x)
        gaps.push(surface.x + surface.width - (last.x + last.width))
      }
      // 两个按钮之间留着 8 的间距，镜像前后一样
      assert_true(((first.x - last.x).abs() - (60.0 + 8.0)).abs() < 0.5)
    })
  }
  assert_true((gaps[0] - gaps[1]).abs() < 0.5)
}

///|
test "警示对话框：头部里的图标在起点边，从右往左时在文字右边，两个方向到表面边缘的距离一样" {
  let icon = @scene.rgb(0x778899U)
  let gaps = []
  for rtl in [false, true] {
    dialog_rtl_run(rtl, h => {
      @kit.open_alert_dialog(h.window, (alert, _, _) => {
        alert
        .icon(@ui.div().w(24.0).h(24.0).bg(icon))
        .title("删除？")
        .description("删除后无法恢复")
      })
      |> ignore
      h.draw()
      h.draw()
      let surface = h.surface(0)
      let bounds = dialog_quad_bounds(h, icon)
      if rtl {
        gaps.push(surface.x + surface.width - (bounds.x + bounds.width))
      } else {
        gaps.push(bounds.x - surface.x)
      }
    })
  }
  assert_true((gaps[0] - gaps[1]).abs() < 0.5)
  assert_true(gaps[0] > 0.0)
}

///|
test "关闭按钮：在终点边，从右往左时在表面左上角；另一边点不到它" {
  for rtl in [false, true] {
    dialog_rtl_run(rtl, h => {
      h.show((dialog, _, _) => dialog.title("关闭").child("正文"))
      let surface = h.surface(0)
      let top = surface.y + 28.0
      let near_end = if rtl {
        surface.x + 28.0
      } else {
        surface.x + surface.width - 28.0
      }
      let near_start = if rtl {
        surface.x + surface.width - 28.0
      } else {
        surface.x + 28.0
      }
      // 起点边的角上没有东西：点它不关闭
      h.click(near_start, top)
      assert_true(h.is_open())
      h.click(near_end, top)
      assert_false(h.is_open())
    })
  }
}

///|
/// 这个颜色的字形最靠左的 x（设备像素）。
fn dialog_glyph_left(h : DialogHarness, shade : @scene.Rgba) -> Float {
  let mut left : Float = 1000000.0
  for sprite in h.window.scene().sprites() {
    if sprite.color == shade {
      left = left.min(sprite.bounds.x)
    }
  }
  left
}

///|
test "根层：从右往左时对话框里的文字从右边起，自己设了靠左的元素不受影响；从左往右时都靠左" {
  let inherited = @scene.rgb(0xAA0000U)
  let own = @scene.rgb(0x00AA00U)
  for rtl in [false, true] {
    dialog_rtl_run(rtl, fonts=Block, h => {
      h.show((dialog, _, _) => {
        dialog
        .title("文字")
        .child(@ui.div().w_full().text_color(inherited).child("Hi"))
        .child(@ui.div().w_full().text_left().text_color(own).child("Hi"))
      })
      let left_of_inherited = dialog_glyph_left(h, inherited)
      let left_of_own = dialog_glyph_left(h, own)
      assert_true(left_of_own < 100000.0)
      if rtl {
        // 内容区几百像素宽：靠右的两个字母远在靠左的右边
        assert_true(left_of_inherited - left_of_own > 100.0)
      } else {
        assert_true((left_of_inherited - left_of_own).abs() < 1.5)
      }
    })
  }
}

///|
/// 编辑器在 `app_scale` 倍文字下、字号写成 `size` 画出来的图元位置，点一下 (`x`, `y`) 之后的
/// 选区，和运行中从 1 倍改过来以后的图元位置。
fn scale_shot(
  build : (@editor.Editor, @ui.Window, Float) -> @ui.Div,
  app_scale : Float,
  size : Float,
  live~ : Bool = false,
) -> (Array[@scene.Bounds], (Int32, Int32)) raise {
  let shot : Ref[(Array[@scene.Bounds], (Int32, Int32))] = Ref(([], (0, 0)))
  @testing.run(width=400.0, height=300.0, t => {
    if !live {
      t.set_text_scale(app_scale)
    }
    let editor = @editor.Editor::new(
      t.app(),
      text="fn main {\n  let answer = 42\n}\nlast line",
    )
    t.mount_element(() => {
      @ui.div()
      .w(360.0)
      .h(240.0)
      .flex()
      .flex_row()
      .child(build(editor, t.window(), size))
      .into_any()
    })
    t.redraw()
    if live {
      t.set_text_scale(app_scale)
      t.redraw()
    }
    t.tap_at({ x: 120.0, y: 1.5 * 1.45 * size * app_scale, })
    t.redraw()
    let scene = t.window().scene()
    shot.val = (
      [
        ..scene.quads().iter().map(q => q.bounds),
        ..scene.sprites().iter().map(s => s.bounds),
      ],
      editor.selection(),
    )
    t.allow_pending()
  })
  shot.val
}

///|
test "文字倍数：代码视图和编辑器按放大后的字号排版、定位点击，运行中改了也一样" {
  let ink = @scene.rgb(0x000000U)
  let code = (editor : @editor.Editor, window : @ui.Window, size : Float) => {
    editor.view(window, 360.0, 240.0, {
      language: "moonbit",
      size,
      family: "Moonbow Test",
      numbers: true,
      wrap: true,
      tab: 2,
      dark: false,
      foreground: ink,
      muted: ink,
      accent: ink,
    })
  }
  let plain = (editor : @editor.Editor, window : @ui.Window, size : Float) => {
    editor.element(
      { ..a11y_editor_style(), size, numbers: true, wrap: true, },
      on_change=() => (),
      window~,
    )
  }
  for build in [code, plain] {
    for scale in [0.85F, 1.3, 2.0, 3.1] {
      let expected = scale_shot(build, 1.0, 10.0 * scale)
      assert_true(expected.0.length() > 10)
      assert_true(expected.1.0 > 0)
      assert_eq(scale_shot(build, scale, 10.0), expected)
      assert_eq(scale_shot(build, scale, 10.0, live=true), expected)
    }
  }
}

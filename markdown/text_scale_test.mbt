///|
/// 检查树里所有的文字：内容和位置，按绘制顺序。
fn scale_texts(window : @ui.Window) -> Array[(String, @scene.Bounds)] {
  let out = []
  fn walk(node : @ui.InspectNode) -> Unit {
    if node.text is Some(text) && text != "" {
      out.push((text, node.bounds))
    }
    for child in node.children {
      walk(child)
    }
  }

  walk(window.inspect())
  out
}

///|
test "文字放大：段落、列表序号、代码块、表格一起变大，互不重叠；运行中改了也重新排版" {
  let source =
    #|# 标题
    #|
    #|正文里有 `行内代码` 和**粗体**，这一段足够长，窄窗口里要折成好几行。
    #|
    #|- 项目
    #|- [x] 完成
    #|
    #|99. 第九十九
    #|100. 第一百
    #|
    #|> 引用
    #|
    #|```rust
    #|fn main() {}
    #|```
    #|
    #|| 列一 | 列二 |
    #|| --- | ---: |
    #|| 甲 | 1 |
  let app = fonts()
  let window = @ui.Window::new(app)
  window.set_inspect(true)
  let doc = @markdown.Markdown::new(source)
  draw(window, doc, 360.0)
  let base = scale_texts(window)
  assert_true(base.any(e => e.0 == "100."))
  for scale in [1.3F, 2.0, 3.1] {
    app.set_text_scale(scale)
    draw(window, doc, 360.0)
    let texts = scale_texts(window)
    assert_eq(texts.map(e => e.0), base.map(e => e.0))
    for i, entry in texts {
      let (text, bounds) = entry
      if bounds.height < base[i].1.height * scale - 2.0 {
        fail("\{text} 在 \{scale} 倍下只有 \{bounds.height} 高")
      }
      for j in (i + 1)..<texts.length() {
        let (other, b) = texts[j]
        let width = bounds.right().min(b.right()) - bounds.x.max(b.x)
        let height = bounds.bottom().min(b.bottom()) - bounds.y.max(b.y)
        if width > 1.0 && height > 1.0 {
          fail("\{scale} 倍下 \{text} 和 \{other} 重叠")
        }
      }
    }
  }
  app.set_text_scale(1.0)
  draw(window, doc, 360.0)
  assert_eq(scale_texts(window), base)
}

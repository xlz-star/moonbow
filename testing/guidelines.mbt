// 无障碍检查（相当于 Flutter 的 `meetsGuideline`）。框架还没有读屏层，这里先做
// 能从检查树算出来的两项：点击区域大小和文字对比度。

///|
/// 一条检查规则。
pub struct Guideline {
  name : String
  priv check : (Array[Element]) -> Array[String]
}

///|
/// `outer` 完整盖住 `inner`（允许半个像素的取整误差）。
fn covers(outer : @scene.Bounds, inner : @scene.Bounds) -> Bool {
  let eps : Float = 0.5
  outer.x <= inner.x + eps &&
  outer.y <= inner.y + eps &&
  outer.x + outer.width + eps >= inner.x + inner.width &&
  outer.y + outer.height + eps >= inner.y + inner.height
}

///|
/// 可以点的元素可见部分至少 `min` x `min` 逻辑像素（iOS 建议 44 点，Android
/// 建议 48dp）。
///
/// 按合并后的点击区域算：元素自己不够大，但某个可点的祖先已经达标、并且完整
/// 盖住它（例如整行可点、里面是输入框或小图标），手指落在这一整块里都能触发，
/// 就不再单独报这个元素。祖先自己不达标时，祖先和里面的元素都照常报。里面的
/// 小元素有自己独立的动作（整行可点、行内还有一个小的删除按钮）、要逐个检查
/// 时，传 `merge_ancestors=false`。
pub fn tap_target(
  min~ : Float = 44.0,
  merge_ancestors~ : Bool = true,
) -> Guideline {
  {
    name: "点击区域不小于 \{min.to_int()}x\{min.to_int()}",
    check: elements => {
      let violations = []
      for e in elements {
        guard e.node.clickable && e.node.visible is Some(v) else { continue }
        if v.width >= min && v.height >= min {
          continue
        }
        let merged = merge_ancestors &&
          e.ancestors
          .iter()
          .any(a => {
            a.clickable &&
            a.visible is Some(av) &&
            av.width >= min &&
            av.height >= min &&
            covers(av, v)
          })
        if merged {
          continue
        }
        violations.push(
          "\{describe_node(e.node)}：只有 \{v.width.to_int()}x\{v.height.to_int()}",
        )
      }
      violations
    },
  }
}

///|
/// sRGB 分量的相对亮度（WCAG 2.x）。
fn luminance(c : @scene.Rgba) -> Double {
  let channel = (v : Float) => {
    let v = v.to_double()
    if v <= 0.04045 {
      v / 12.92
    } else {
      @math.pow((v + 0.055) / 1.055, 2.4)
    }
  }
  0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b)
}

///|
/// `top` 叠在不透明的 `below` 上。
fn over(top : @scene.Rgba, below : @scene.Rgba) -> @scene.Rgba {
  let a = top.a
  {
    r: top.r * a + below.r * (1.0 - a),
    g: top.g * a + below.g * (1.0 - a),
    b: top.b * a + below.b * (1.0 - a),
    a: 1.0,
  }
}

///|
/// 两种颜色的对比度，1 到 21。
pub fn contrast_ratio(a : @scene.Rgba, b : @scene.Rgba) -> Double {
  let la = luminance(a)
  let lb = luminance(b)
  let hi = la.max(lb)
  let lo = la.min(lb)
  (hi + 0.05) / (lo + 0.05)
}

///|
/// 文字和它下面的底色的对比度不低于 `min_ratio`（WCAG AA 正文为 4.5）。底色取
/// 祖先里的纯色背景，由近到远叠起来，最后叠在 `window`（默认白色）上；没有文字
/// 颜色的元素跳过。
pub fn text_contrast(
  min_ratio~ : Double = 4.5,
  window~ : @scene.Rgba = @scene.rgb(0xFFFFFFU),
) -> Guideline {
  {
    name: "文字对比度不低于 \{min_ratio}",
    check: elements => {
      let violations = []
      for e in elements {
        guard (e.node.kind is Text || e.node.kind is Input) &&
          e.node.visible is Some(_) &&
          e.node.text is Some(text) &&
          !text.is_empty() &&
          e.node.color is Some(color) else {
          continue
        }
        let mut background = window
        for a in e.ancestors {
          if a.background is Some(bg) {
            background = over(bg, background)
          }
        }
        let ratio = contrast_ratio(over(color, background), background)
        if ratio < min_ratio {
          let shown = (ratio * 100.0).round() / 100.0
          violations.push("\{describe_node(e.node)}：对比度 \{shown}")
        }
      }
      violations
    },
  }
}

///|
/// 检查最新一帧是否符合 `guideline`，不符合时列出所有违反的元素。
pub fn Tester::expect_guideline(
  self : Tester,
  guideline : Guideline,
) -> Unit raise TesterError {
  let violations = (guideline.check)(self.elements())
  if !violations.is_empty() {
    raise GuidelineFailed(guideline=guideline.name, violations~)
  }
}

// 头像和头像组的测试：尺寸、首字母、图片、叠放、省略、从右往左。

///|
/// 一个带编号的头像，测试靠编号找它。
fn tagged_avatar(id : String, name : String) -> @kit.Avatar {
  @kit.Avatar::new().name(name).refine(d => d.id(id))
}

///|
test "头像：四档尺寸是 16、24、48、80 像素；自定义边长原样使用" {
  kit_run(width=400.0, height=200.0, t => {
    t.mount_element(() => {
      @kit.h_flex()
      .gap(4.0)
      .child(tagged_avatar("xs", "A B").xsmall())
      .child(tagged_avatar("sm", "A B").small())
      .child(tagged_avatar("md", "A B"))
      .child(tagged_avatar("lg", "A B").large())
      .child(tagged_avatar("px", "A B").with_size(Px(32.0)))
      .into_any()
    })
    let expected : Array[(String, Float)] = [
      ("xs", 16.0),
      ("sm", 24.0),
      ("md", 48.0),
      ("lg", 80.0),
      ("px", 32.0),
    ]
    for pair in expected {
      let bounds = t.one(@testing.by_id(pair.0)).node.bounds
      assert_eq(bounds.width, pair.1)
      assert_eq(bounds.height, pair.1)
    }
  })
}

///|
test "头像：有姓名时画首字母，没有姓名也没有图片时画占位图标，不画文字" {
  kit_run(t => {
    t.mount_element(() => {
      @kit.h_flex()
      .gap(8.0)
      .child(tagged_avatar("named", "Jason Lee"))
      .child(@kit.Avatar::new().refine(d => d.id("anon")))
      .into_any()
    })
    t.expect_one(@testing.by_text("JL"))
    // 占位图标是一个 SVG，且只有姓名头像里有文字
    t.expect_one(@testing.by_kind(Svg).descendant(of=@testing.by_id("anon")))
    t.expect_none(@testing.by_kind(Svg).descendant(of=@testing.by_id("named")))
  })
}

///|
test "头像：图片铺满头像并按中心裁剪成正方形；图片加载失败时画首字母" {
  kit_run(t => {
    // 2x1 的图片（不是正方形）
    let pixels = Bytes::from_array(
      [255, 0, 0, 255, 0, 0, 255, 255].map(x => x.to_byte()),
    )
    t.mount_element(() => {
      @kit.h_flex()
      .gap(8.0)
      .child(
        @kit.Avatar::new()
        .name("Jason Lee")
        .src(Rgba(key="wide", width=2, height=1, pixels~))
        .large()
        .refine(d => d.id("pic")),
      )
      .child(
        @kit.Avatar::new()
        .name("Broken Pic")
        .src(File("/nonexistent/avatar.png"))
        .refine(d => d.id("broken")),
      )
      .into_any()
    })
    t.run_until_parked()
    t.redraw()
    let image = t.one(
      @testing.by_kind(Image).descendant(of=@testing.by_id("pic")),
    )
    // 80 的头像去掉 1 像素描边，图片是 78 的正方形
    assert_eq(image.node.bounds.width, 78.0)
    assert_eq(image.node.bounds.height, 78.0)
    // 坏图不显示图片，显示首字母
    t.expect_one(@testing.by_text("BP"))
  })
}

///|
test "头像组：后一个压住前一个的 30%，第一个画在最上面；超过上限的不显示" {
  kit_run(width=400.0, t => {
    t.mount_element(() => {
      @kit.v_flex()
      .child(
        @kit.AvatarGroup::new()
        .children([
          tagged_avatar("a", "Alice Zed"),
          tagged_avatar("b", "Bob Yu"),
          tagged_avatar("c", "Carol Xu"),
          tagged_avatar("d", "Dave Wu"),
        ])
        .refine(d => d.id("group")),
      )
      .into_any()
    })
    // 默认上限 3：第四个不显示
    t.expect_none(@testing.by_id("d"))
    let a = t.one(@testing.by_id("a")).node.bounds
    let b = t.one(@testing.by_id("b")).node.bounds
    let c = t.one(@testing.by_id("c")).node.bounds
    // 48 的头像，叠 30%：相邻两个的起点差 48 - 14.4
    assert_eq(a.width, 48.0)
    assert_true((b.x - a.x - 33.6).abs() < 1.0)
    assert_true((c.x - b.x - 33.6).abs() < 1.0)
    // 第一个在组的起点边
    let group = t.one(@testing.by_id("group")).node.bounds
    assert_eq(a.x, group.x)
  })
}

///|
test "头像组：开了省略号且超过上限时末尾多一个“⋯”；没超过或没开时没有" {
  kit_run(width=400.0, t => {
    let group = (count : Int32, ellipsis : Bool) => {
      let g = @kit.AvatarGroup::new()
        .children(Array::makei(count, i => tagged_avatar("m\{i}", "Name \{i}")))
        .small()
        .limit(2)
      if ellipsis {
        g.ellipsis() |> ignore
      }
      t.mount_element(() => @ui.div().child(g).into_any())
    }
    group(4, true)
    t.expect_one(@testing.by_text("⋯"))
    assert_eq(t.count(@testing.by_id("m0")), 1)
    assert_eq(t.count(@testing.by_id("m1")), 1)
    t.expect_none(@testing.by_id("m2"))
    group(4, false)
    t.expect_none(@testing.by_text("⋯"))
    group(2, true)
    t.expect_none(@testing.by_text("⋯"))
  })
}

///|
test "头像组：从右往左时第一个头像在右边，叠放方向跟着镜像" {
  kit_run(width=400.0, direction=Rtl, t => {
    t.mount_element(() => {
      @ui.div()
      .w(400.0)
      .child(
        @kit.AvatarGroup::new()
        .children([
          tagged_avatar("a", "Alice Zed"),
          tagged_avatar("b", "Bob Yu"),
        ])
        .refine(d => d.id("group")),
      )
      .into_any()
    })
    let a = t.one(@testing.by_id("a")).node.bounds
    let b = t.one(@testing.by_id("b")).node.bounds
    // 第一个在右、第二个在它左边并压在它下面（两者重叠 14.4）
    assert_true(a.x > b.x)
    assert_true((a.x - b.x - 33.6).abs() < 1.0)
  })
}

///|
test "头像：浅色、深色主题下首字母的文字对比度都不低于 4.5" {
  let results = @testing.variants(appearance=[Light, Dark], setup=kit_setup(), t => {
    t.mount_element(() => {
      @kit.h_flex()
      .gap(4.0)
      .children(
        ["Ann Lee", "Bo Chen", "Cy Dong", "Di Ek", "Ed Fox", "Fay Gu"].map(n => {
          tagged_avatar(n, n)
        }),
      )
      .into_any()
    })
    t.expect_guideline(@testing.text_contrast())
  })
  assert_eq(results.length(), 2)
}

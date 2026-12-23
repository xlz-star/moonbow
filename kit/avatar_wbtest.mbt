// 头像的首字母和颜色：移植自 gpui-kit `avatar/avatar.rs` 的测试。

///|
test "头像首字母：取前两个词的首字符；单个词取前两个字符；转大写；中文按字符取" {
  assert_eq(avatar_initials("Jason Lee"), "JL")
  assert_eq(avatar_initials("Foo Bar Dar"), "FB")
  assert_eq(avatar_initials("huacnlee"), "HU")
  // 多字节的首字符仍是一个字符：单个词照样取前两个字符
  assert_eq(avatar_initials("Élodie"), "ÉL")
  assert_eq(avatar_initials("张三"), "张三")
  assert_eq(avatar_initials("张 三丰"), "张三")
  assert_eq(avatar_initials(""), "")
  assert_eq(avatar_initials("x"), "X")
}

///|
test "头像颜色：12 个色相在浅色、深色下文字和底色的对比度都不低于 4.5（WCAG AA）" {
  for dark in [false, true] {
    for step in 0..<avatar_hue_count {
      let color = AvatarIdentity::from_hue(step, dark)
      let ratio = @testing.contrast_ratio(color.foreground, color.background)
      if ratio < 4.5 {
        fail(
          "色相 \{step}（深色 \{dark}）对比度 \{ratio}，低于 4.5",
        )
      }
    }
  }
}

///|
test "头像颜色：描边色在 sRGB 色域以内（超出会被钳到边缘，让三分之一的色环变成一样的饱和度）" {
  for dark in [false, true] {
    for step in 0..<avatar_hue_count {
      let (_, saturation, _) = to_hsl(
        AvatarIdentity::from_hue(step, dark).border,
      )
      if saturation >= 1.0 {
        fail(
          "色相 \{step}（深色 \{dark}）的描边被钳到了色域边缘",
        )
      }
    }
  }
}

///|
test "头像颜色：同一个首字母永远是同一个色相，色相格都在色环范围内" {
  for initials in ["JL", "FB", "HU", "ÉL", "张三", "⋯", ""] {
    let step = avatar_hue_step(initials)
    assert_true(step >= 0 && step < avatar_hue_count)
    assert_eq(step, avatar_hue_step(initials))
  }
  // 不同的首字母不会全落在同一格
  let steps : Array[Int32] = []
  for initials in ["AA", "BB", "CC", "DD", "EE", "FF", "GG", "HH"] {
    let step = avatar_hue_step(initials)
    if !steps.contains(step) {
      steps.push(step)
    }
  }
  assert_true(steps.length() > 3)
}

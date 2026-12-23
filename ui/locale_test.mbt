// 界面语言：系统偏好、应用支持的语言、应用自己选的语言、子树覆盖、切换后重画。

///|
fn lt(tag : String) -> @i18n.Locale {
  @i18n.Locale::of(tag)
}

///|
fn lts(tags : Array[String]) -> Array[@i18n.Locale] {
  tags.map(lt)
}

///|
/// 记下它所在位置的语言：`render` 时读 `Window::locale`。
struct LocaleProbe {
  seen : Ref[Array[String]]
}

///|
impl @ui.RenderOnce for LocaleProbe with fn render(self, window, _app) {
  self.seen.val.push(window.locale().to_tag())
  @ui.div().into_any()
}

///|
fn probe(seen : Ref[Array[String]]) -> @ui.AnyElement {
  @ui.component(LocaleProbe::{ seen, })
}

///|
test "语言：没有宿主告诉过时是 en；系统语言直接生效，布局方向跟着变" {
  let app = @ui.App::new()
  assert_eq(app.locale().to_tag(), "en")
  assert_eq(app.system_locales(), [])
  app.set_system_locale_tags(["zh_Hans_CN.UTF-8", "en-US"])
  assert_eq(app.locale().to_tag(), "zh-Hans-CN")
  assert_eq(app.system_locales().map(l => l.to_tag()), ["zh-Hans-CN", "en-US"])
  assert_eq(@ui.LayoutDirection::global(app), Ltr)
  app.set_system_locales([lt("ar-EG")])
  assert_eq(app.locale().to_tag(), "ar-EG")
  assert_eq(@ui.LayoutDirection::global(app), Rtl)
  // 系统语言读不到：回到回退语言
  app.set_system_locale_tags([])
  assert_eq(app.locale().to_tag(), "en")
  assert_eq(@ui.LayoutDirection::global(app), Ltr)
}

///|
test "语言：声明支持的语言后，按偏好匹配，匹配不上用回退语言" {
  let app = @ui.App::new()
  app.set_supported_locales(lts(["en", "zh", "zh-Hant"]))
  app.set_system_locale_tags(["zh-TW", "en"])
  assert_eq(app.locale().to_tag(), "zh-Hant")
  app.set_system_locale_tags(["zh-HK"])
  assert_eq(app.locale().to_tag(), "zh-Hant")
  app.set_system_locale_tags(["zh-CN"])
  assert_eq(app.locale().to_tag(), "zh")
  app.set_system_locale_tags(["fr-FR", "ja"])
  assert_eq(app.locale().to_tag(), "en")
  app.set_fallback_locale(lt("zh"))
  assert_eq(app.locale().to_tag(), "zh")
  // 支持的语言里没有阿拉伯语：系统是阿拉伯语时界面是回退语言，布局方向是从左往右
  app.set_system_locale_tags(["ar"])
  assert_eq(app.locale().to_tag(), "zh")
  assert_eq(@ui.LayoutDirection::global(app), Ltr)
  assert_eq(app.supported_locales().length(), 3)
}

///|
test "语言：应用自己选的语言不跟随系统，reset 之后重新跟随" {
  let app = @ui.App::new()
  app.set_supported_locales(lts(["en", "zh"]))
  app.set_system_locale_tags(["zh-CN"])
  assert_eq(app.locale().to_tag(), "zh")
  app.set_locale(lt("en"))
  assert_eq(app.locale().to_tag(), "en")
  app.set_system_locale_tags(["zh-CN", "ja"])
  assert_eq(app.locale().to_tag(), "en")
  // 自己选的语言不受支持列表限制
  app.set_locale(lt("fr"))
  assert_eq(app.locale().to_tag(), "fr")
  app.reset_locale()
  assert_eq(app.locale().to_tag(), "zh")
}

///|
test "语言：应用自己设置过布局方向时，语言变化不覆盖它" {
  let app = @ui.App::new()
  @ui.LayoutDirection::Ltr.set_global(app)
  app.set_system_locale_tags(["he-IL"])
  assert_eq(app.locale().to_tag(), "he-IL")
  assert_eq(@ui.LayoutDirection::global(app), Ltr)
}

///|
test "语言：观察者只在当前语言真的变了时调用，取消订阅后不再调用" {
  let app = @ui.App::new()
  let seen : Array[String] = []
  let subscription = app.observe_locale((locale, _) => {
    seen.push(locale.to_tag())
  })
  app.set_system_locale_tags(["ja-JP"])
  // 同样的语言、顺序不同但最优先的没变：不触发
  app.set_system_locale_tags(["ja-JP", "en"])
  app.set_locale(lt("ja-JP"))
  app.set_locale(lt("ko"))
  app.reset_locale()
  assert_eq(seen, ["ja-JP", "ko", "ja-JP"])
  subscription.unsubscribe()
  app.set_locale(lt("de"))
  assert_eq(seen.length(), 3)
}

///|
test "语言：窗口观察者收到窗口，语言变化让窗口重画" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let windows : Array[String] = []
  window.observe_locale((locale, w, _) => {
    windows.push("\{locale.to_tag()}@\{w.is_dirty()}")
  })
  |> ignore
  window.draw(@ui.div().into_any(), 100.0, 100.0, 1.0)
  assert_false(window.is_dirty())
  app.set_locale(lt("fr"))
  assert_true(window.is_dirty())
  assert_eq(windows.length(), 1)
  window.draw(@ui.div().into_any(), 100.0, 100.0, 1.0)
  // 设置同样的语言：不重画
  app.set_locale(lt("fr"))
  assert_false(window.is_dirty())
}

///|
test "子树覆盖：组件读到最近的祖先覆盖的语言，其余是应用的语言" {
  let app = @ui.App::new()
  app.set_system_locale_tags(["de"])
  let window = @ui.Window::new(app)
  let seen : Ref[Array[String]] = Ref([])
  let tree = @ui.div()
    .child(probe(seen))
    .child(
      @ui.div()
      .locale(lt("zh-Hant"))
      .child(probe(seen))
      .child(@ui.div().locale(lt("ja")).child(probe(seen)))
      .child(@ui.div().child(probe(seen))),
    )
    .child(probe(seen))
  window.draw(tree.into_any(), 200.0, 200.0, 1.0)
  assert_eq(seen.val, ["de", "zh-Hant", "ja", "zh-Hant", "de"])
  // 画完之后栈是空的：窗口自己的语言就是应用的语言
  assert_eq(window.locale().to_tag(), "de")
}

///|
test "子树覆盖：推迟绘制的内容在原位置的语言下渲染" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let seen : Ref[Array[String]] = Ref([])
  let tree = @ui.div().child(
    @ui.div().locale(lt("ko")).child(@ui.deferred(probe(seen))),
  )
  window.draw(tree.into_any(), 200.0, 200.0, 1.0)
  assert_true(seen.val.length() > 0)
  for tag in seen.val {
    assert_eq(tag, "ko")
  }
}

///|
/// 根视图：按当前语言写一行字。
struct Greeter {
  renders : Ref[Int32]
  log : Ref[Array[String]]
}

///|
impl @ui.Render for Greeter with fn render(self, window, _cx) {
  self.renders.val += 1
  self.log.val.push(window.locale().to_tag())
  @ui.div().into_any()
}

///|
test "切换语言：视图重新渲染（包括缓存视图），语言不变时不重画" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let renders = Ref(0)
  let log : Ref[Array[String]] = Ref([])
  let cached = app.new_entity(_ => Greeter::{ renders, log, })
  let root = app.new_entity(_ => HostView::{ cached, })
  window.set_root(root)
  assert_true(window.render_root(100.0, 100.0, 1.0))
  assert_eq(renders.val, 1)
  // 没有任何变化：缓存视图不重渲染，也不重画
  assert_false(window.render_root(100.0, 100.0, 1.0))
  app.set_locale(lt("ja"))
  assert_true(window.render_root(100.0, 100.0, 1.0))
  assert_eq(renders.val, 2)
  assert_eq(log.val, ["en", "ja"])
  app.set_locale(lt("ja"))
  assert_false(window.render_root(100.0, 100.0, 1.0))
  assert_eq(renders.val, 2)
}

///|
/// 根视图：里面放一个缓存视图。
struct HostView {
  cached : @ui.Entity[Greeter]
}

///|
impl @ui.Render for HostView with fn render(self, _window, _cx) {
  @ui.div()
  .child(@ui.cached_view(self.cached, @ui.div().w(50.0).h(50.0).style()))
  .into_any()
}

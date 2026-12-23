// 界面语言：`App` 的全局语言，加上 `Div::locale` 对子树的覆盖。
//
// 和系统外观（`Window::appearance`）、布局方向（`LayoutDirection::global`）一样，语言
// 是应用级的设置，宿主在启动时和系统语言变化时告诉框架，组件按所在位置读取：
//
// - 宿主（平台层）调用 `App::set_system_locales`，传入系统的语言偏好（从高到低）。
// - 应用用 `App::set_supported_locales` 声明自己支持哪些语言，框架按偏好列表匹配出当前
//   语言（`zh-Hant-HK` → `zh-Hant` → `zh`，规则见 `@i18n.match_locale`）；没声明时直接
//   用系统最优先的语言。匹配不上时用 `App::set_fallback_locale` 设的语言（默认 `en`）。
// - 用户在应用里选了语言就调用 `App::set_locale`，之后不再跟随系统，直到
//   `App::reset_locale`。
// - 当前语言变化时，所有窗口整窗重画（缓存视图也重新渲染），`App::observe_locale`
//   的回调被调用，布局方向跟着变成新语言的方向（应用用 `LayoutDirection::set_global`
//   自己设置过时不变）。
// - 组件在 `render` 里用 `Window::locale` 读它所在位置的语言：祖先 `Div::locale`
//   覆盖过的子树里是覆盖的语言，其余是 `App::locale`。覆盖只影响语言，不影响布局方向。

///|
/// 应用的语言状态，见 `App::locale`。
priv struct LocaleState {
  /// 系统的语言偏好，从高到低
  mut system : Array[@i18n.Locale]
  /// 应用支持的语言；空表示不限制
  mut supported : Array[@i18n.Locale]
  /// 偏好和支持的语言都匹配不上时用的语言
  mut fallback : @i18n.Locale
  /// 应用自己选的语言；设置过之后不再跟随系统
  mut selected : @i18n.Locale?
  /// 当前生效的语言
  mut current : @i18n.Locale
  observers : Array[(Int32, (@i18n.Locale, App) -> Unit)]
}

///|
fn LocaleState::new() -> LocaleState {
  let english = @i18n.Locale::of("en")
  {
    system: [],
    supported: [],
    fallback: english,
    selected: None,
    current: english,
    observers: [],
  }
}

///|
/// 当前生效的语言。没有宿主告诉过系统语言、应用也没选时是 `en`。
pub fn App::locale(self : App) -> @i18n.Locale {
  self.locale_state.current
}

///|
/// 系统的语言偏好（从高到低），宿主没告诉过时为空。
pub fn App::system_locales(self : App) -> Array[@i18n.Locale] {
  self.locale_state.system.copy()
}

///|
/// 应用声明的支持语言；空表示没有声明。
pub fn App::supported_locales(self : App) -> Array[@i18n.Locale] {
  self.locale_state.supported.copy()
}

///|
/// 按系统偏好、支持的语言和回退语言算出该用哪个语言。
fn App::negotiate_locale(self : App) -> @i18n.Locale {
  let state = self.locale_state
  if state.supported.is_empty() {
    if state.system.is_empty() {
      state.fallback
    } else {
      state.system[0]
    }
  } else {
    @i18n.resolve_locale(state.system, state.supported, state.fallback)
  }
}

///|
/// 重新算当前语言；变了就通知观察者、重画所有窗口，并让布局方向跟上。
fn App::update_locale(self : App) -> Unit {
  let state = self.locale_state
  let next = match state.selected {
    Some(locale) => locale
    None => self.negotiate_locale()
  }
  if next == state.current {
    return
  }
  state.current = next
  // 汉字字形跟着语言走，在通知观察者之前换好，它们量到的就是新字体
  self.text_system.set_locale(next.to_tag())
  self.update(() => {
    for entry in state.observers.copy() {
      (entry.1)(next, self)
    }
  })
  // 布局方向跟着语言走；应用自己设置过布局方向时 `set_system_layout_direction` 不覆盖
  self.set_system_layout_direction(if next.is_rtl() { Rtl } else { Ltr })
  self.refresh_windows()
}

///|
/// 宿主（平台层）读到系统语言偏好时调用：`locales` 从高到低。应用自己选过语言
/// （`App::set_locale`）时只记下偏好，当前语言不变。
pub fn App::set_system_locales(
  self : App,
  locales : Array[@i18n.Locale],
) -> Unit {
  self.locale_state.system = locales.copy()
  self.update_locale()
}

///|
/// 同 `App::set_system_locales`，参数是操作系统给的语言标签（`zh_CN.UTF-8`、
/// `zh-Hans-CN`、Java 的 `zh_CN_#Hans`）：解析不了的标签跳过，重复的只留第一个。
pub fn App::set_system_locale_tags(self : App, tags : Array[String]) -> Unit {
  self.set_system_locales(@i18n.locales_from_system(tags))
}

///|
/// 声明应用支持的语言。设置后当前语言是系统偏好在这些语言里的匹配结果，匹配不上时用
/// 回退语言；空数组表示不限制（直接用系统最优先的语言）。
pub fn App::set_supported_locales(
  self : App,
  locales : Array[@i18n.Locale],
) -> Unit {
  self.locale_state.supported = locales.copy()
  self.update_locale()
}

///|
/// 偏好和支持的语言都匹配不上、系统语言也未知时用的语言，默认 `en`。
pub fn App::set_fallback_locale(self : App, locale : @i18n.Locale) -> Unit {
  self.locale_state.fallback = locale
  self.update_locale()
}

///|
/// 应用自己选语言（用户在设置里切换）：之后不再跟随系统，也不看 `supported_locales`，
/// 直到 `App::reset_locale`。所有窗口重画。
pub fn App::set_locale(self : App, locale : @i18n.Locale) -> Unit {
  self.locale_state.selected = Some(locale)
  self.update_locale()
}

///|
/// 取消 `App::set_locale`，重新跟随系统语言。
pub fn App::reset_locale(self : App) -> Unit {
  self.locale_state.selected = None
  self.update_locale()
}

///|
/// 当前语言变化时调用 `f`，参数是新的语言。设置同样的语言不触发。
pub fn App::observe_locale(
  self : App,
  f : (@i18n.Locale, App) -> Unit,
) -> Subscription {
  let key = self.next_id()
  self.locale_state.observers.push((key, f))
  {
    cancel: Some(() => {
      self.locale_state.observers.retain(entry => entry.0 != key)
    }),
  }
}

///|
/// 同 `App::observe_locale`，回调多一个窗口参数（与 `Window::observe_appearance` 相同
/// 的形式）。
pub fn Window::observe_locale(
  self : Window,
  f : (@i18n.Locale, Window, App) -> Unit,
) -> Subscription {
  self.app.observe_locale((locale, app) => f(locale, self, app))
}

///|
/// 当前位置的语言：最近的祖先 `Div::locale` 覆盖的语言，没有就是 `App::locale`。
/// 在 `render` 里读，组件的文字、日期、数字格式化都按它。
pub fn Window::locale(self : Window) -> @i18n.Locale {
  match self.locale_stack.last() {
    Some(locale) => locale
    None => self.app.locale()
  }
}

///|
/// 在 `locale` 覆盖的语言下执行 `f`（`Div::locale` 对子树做的事；布局、预绘制、绘制
/// 三个阶段各自包一次）。
pub fn Window::with_locale(
  self : Window,
  locale : @i18n.Locale,
  f : () -> Unit,
) -> Unit {
  self.locale_stack.push(locale)
  f()
  self.locale_stack.pop() |> ignore
}

///|
/// 子树用 `locale`，不跟随应用的语言：双语对照的界面、预览另一种语言的效果。只影响
/// 语言（文字、日期、数字格式），不改变布局方向。
pub fn Div::locale(self : Div, locale : @i18n.Locale) -> Div {
  self.locale = Some(locale)
  self
}

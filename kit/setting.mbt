// 设置页：左边是页面列表（可带分区标题）和搜索框，右边是当前页的分组和设置项；每个设置项
// 左边是标题和说明，右边是控件（开关、复选框、选择、数字步进、输入框，或任意元素）。
// 搜索按标题、说明、关键词和分组标题过滤，没有匹配的页面从列表里消失，清掉搜索词后回到
// 原来选的页面。参照 gpui-component 的 `setting` 模块（Apache-2.0）。
//
// 用法和 `Tree`、`Command` 一样：状态放在 `SettingsState` 实体里（页面选择、搜索框、滚动），
// 每帧由 `Settings` 元素把当前的页面内容交给它再嵌进元素树。设置项的值由调用方保存，
// 控件变了调用设置项上的回调，调用方改完值再重画：
//
// ```mbt nocheck
// let state = cx.new_entity(SettingsState::new)
// Settings::new("prefs", state)
//   .page(SettingPage::new("外观")
//     .group(SettingGroup::new().title("主题")
//       .item(SettingItem::new("dark", "深色模式", SettingField::switch(dark, (v, _, a) => ...))
//         .description("跟随系统或手动切换"))))
// ```
//
// 键盘：Tab 在页面列表、搜索框、设置项的控件之间走；焦点在页面列表时上下方向键换页、Home、
// End 到头尾；搜索框里 Esc 先清掉搜索词，空了再 Esc 交给外层。触屏：页面列表和控件都是
// 普通的可点元素，内容区可以拖动滚动。
//
// 窄屏：自身宽度放不下页面列表加 320 像素的内容时（例如手机竖屏、窄对话框）改成单栏：搜索框和
// 页面列表在上面，页面折行排，不显示分区标题，和内容一起滚动；左右方向键也能换页。
//
// 无障碍：页面列表是 `TabList`、每页一个 `Tab`（选中、位置 n/共 m），内容区是 `TabPanel`，
// 分组是 `Group`（名字是分组标题），每个设置项是名字为标题、说明为描述的 `Group`，开关、
// 复选框在设置项里带自己的角色、名字、状态和点击动作；设置项带“重置”按钮时按钮有名字。
//
// 与上游的不同：
//
// - 上游的设置项用 `SettingField` 泛型包装值的读写；这里值由调用方持有，控件通过回调
//   报告变化，和 kit 里 `Slider`、`Switch` 一致；
// - 选择用下拉菜单（`DropdownMenu`），数字用步进器（减、数字、加）；
// - 没有 `reveal_item`（滚到某个设置项并高亮）、分组卡片的多种外观和侧栏拖动改宽；
//   侧栏宽度固定，`Settings::sidebar_width` 可调；
// - 页面标题上不带后缀元素（`title_suffix`）。

///|
/// 内容区至少要这么宽，才和页面列表左右并排。
let setting_min_content : Float = 320.0

// ---- 过滤规则（纯函数） ----

///|
/// 搜索词是否匹配这些文字：忽略大小写和首尾空白，搜索词是任何一段文字的子串就匹配，
/// 搜索词为空时总是匹配。
pub fn setting_matches(query : String, texts : Array[String]) -> Bool {
  let needle = query.trim().to_lower()
  if needle.is_empty() {
    return true
  }
  for text in texts {
    if text.to_lower().contains(needle) {
      return true
    }
  }
  false
}

// ---- 设置项和控件 ----

///|
priv enum SettingFieldKind {
  Switch(Bool, (Bool, @ui.Window, @ui.App) -> Unit)
  Checkbox(Bool, (Bool, @ui.Window, @ui.App) -> Unit)
  Choice(Array[String], Int32, (Int32, @ui.Window, @ui.App) -> Unit)
  Stepper(Double, Double, Double, Double, (Double, @ui.Window, @ui.App) -> Unit)
  Input(@ui.Entity[@ui.TextInput])
  Element((@ui.Window, @ui.App) -> @ui.AnyElement)
}

///|
/// 设置项右边的控件。
pub struct SettingField {
  priv kind : SettingFieldKind
}

///|
/// 开关。`value` 是当前值，点了调用 `on_change(新值)`，由调用方改了值再重画。
pub fn SettingField::switch(
  value : Bool,
  on_change : (Bool, @ui.Window, @ui.App) -> Unit,
) -> SettingField {
  { kind: Switch(value, on_change), }
}

///|
/// 复选框。
pub fn SettingField::checkbox(
  value : Bool,
  on_change : (Bool, @ui.Window, @ui.App) -> Unit,
) -> SettingField {
  { kind: Checkbox(value, on_change), }
}

///|
/// 选择：一个显示当前选项的按钮，点开下拉菜单。`selected` 是当前选项的序号（越界时显示空）。
pub fn SettingField::choice(
  options : Array[String],
  selected : Int32,
  on_change : (Int32, @ui.Window, @ui.App) -> Unit,
) -> SettingField {
  { kind: Choice(options, selected, on_change), }
}

///|
/// 数字步进：减、数字、加三块，值钳在 `min` 到 `max`，一次变化 `step`。
pub fn SettingField::stepper(
  value : Double,
  min~ : Double,
  max~ : Double,
  step~ : Double = 1.0,
  on_change : (Double, @ui.Window, @ui.App) -> Unit,
) -> SettingField {
  { kind: Stepper(value, min, max, step, on_change), }
}

///|
/// 输入框：用调用方创建的 `TextInput` 实体（和 `Form` 一样，值从实体里读）。
pub fn SettingField::input(input : @ui.Entity[@ui.TextInput]) -> SettingField {
  { kind: Input(input), }
}

///|
/// 任意元素；构建函数每帧调用一次。
pub fn SettingField::element(
  build : (@ui.Window, @ui.App) -> @ui.AnyElement,
) -> SettingField {
  { kind: Element(build), }
}

///|
/// 步进器点一下之后的值：加减一步，钳在范围里，并去掉浮点误差（0.1 加 0.2 不是 0.3 的问题）。
pub fn setting_step_value(
  value : Double,
  delta : Double,
  min : Double,
  max : Double,
) -> Double {
  let next = (value + delta).clamp(min~, max~)
  let decimals = chart_decimals(delta).max(chart_decimals(value))
  let scale = @math.pow(10.0, decimals.to_double())
  (next * scale).round() / scale
}

///|
/// 一个设置项：标题、可选说明、右边的控件。
pub struct SettingItem {
  priv id : String
  priv title : String
  priv field : SettingField
  priv mut description : String?
  priv mut keywords : Array[String]
  priv mut disabled : Bool
  priv mut vertical : Bool
  priv mut dirty : Bool
  priv mut on_reset : ((@ui.Window, @ui.App) -> Unit)?
}

///|
/// 新建设置项。`id` 在整个设置页里要唯一（控件、读屏节点和测试都按它找）。
pub fn SettingItem::new(
  id : String,
  title : String,
  field : SettingField,
) -> SettingItem {
  {
    id,
    title,
    field,
    description: None,
    keywords: [],
    disabled: false,
    vertical: false,
    dirty: false,
    on_reset: None,
  }
}

///|
/// 标题下面的说明。
pub fn SettingItem::description(
  self : SettingItem,
  description : String,
) -> SettingItem {
  self.description = Some(description)
  self
}

///|
/// 额外的搜索关键词（标题和说明之外）。
pub fn SettingItem::keywords(
  self : SettingItem,
  keywords : Array[String],
) -> SettingItem {
  self.keywords = keywords
  self
}

///|
/// 禁用：控件不能操作。
pub fn SettingItem::disabled(
  self : SettingItem,
  disabled : Bool,
) -> SettingItem {
  self.disabled = disabled
  self
}

///|
/// 控件放在标题下面（默认在右边），输入框一类需要宽度的控件用。
pub fn SettingItem::vertical(
  self : SettingItem,
  vertical : Bool,
) -> SettingItem {
  self.vertical = vertical
  self
}

///|
/// 值和默认值不同时（`dirty` 为真）在控件旁边显示“重置”按钮，点了调用 `reset`。
pub fn SettingItem::on_reset(
  self : SettingItem,
  dirty : Bool,
  reset : (@ui.Window, @ui.App) -> Unit,
) -> SettingItem {
  self.dirty = dirty
  self.on_reset = Some(reset)
  self
}

///|
fn SettingItem::matches(self : SettingItem, query : String) -> Bool {
  let texts = [self.title]
  if self.description is Some(d) {
    texts.push(d)
  }
  for k in self.keywords {
    texts.push(k)
  }
  setting_matches(query, texts)
}

///|
/// 一个分组：可选的标题和说明，加一组设置项。
pub struct SettingGroup {
  priv mut title : String?
  priv mut description : String?
  priv items : Array[SettingItem]
}

///|
pub fn SettingGroup::new() -> SettingGroup {
  { title: None, description: None, items: [], }
}

///|
pub fn SettingGroup::title(self : SettingGroup, title : String) -> SettingGroup {
  self.title = Some(title)
  self
}

///|
pub fn SettingGroup::description(
  self : SettingGroup,
  description : String,
) -> SettingGroup {
  self.description = Some(description)
  self
}

///|
pub fn SettingGroup::item(
  self : SettingGroup,
  item : SettingItem,
) -> SettingGroup {
  self.items.push(item)
  self
}

///|
/// 一个页面：标题、可选说明，加若干分组。
pub struct SettingPage {
  priv title : String
  priv mut description : String?
  priv mut icon : @icons.IconName?
  priv groups : Array[SettingGroup]
}

///|
pub fn SettingPage::new(title : String) -> SettingPage {
  { title, description: None, icon: None, groups: [], }
}

///|
pub fn SettingPage::description(
  self : SettingPage,
  description : String,
) -> SettingPage {
  self.description = Some(description)
  self
}

///|
/// 页面列表里标题前面的图标。
pub fn SettingPage::icon(
  self : SettingPage,
  icon : @icons.IconName,
) -> SettingPage {
  self.icon = Some(icon)
  self
}

///|
pub fn SettingPage::group(
  self : SettingPage,
  group : SettingGroup,
) -> SettingPage {
  self.groups.push(group)
  self
}

///|
/// 页面列表里的分区：一个标题加它下面的几个页面。
pub struct SettingSection {
  priv heading : String
  priv pages : Array[SettingPage]
}

///|
pub fn SettingSection::new(heading : String) -> SettingSection {
  { heading, pages: [], }
}

///|
pub fn SettingSection::page(
  self : SettingSection,
  page : SettingPage,
) -> SettingSection {
  self.pages.push(page)
  self
}

// ---- 过滤 ----

///|
/// 过滤后一个页面里留下的分组：分组序号和留下的设置项序号。
pub struct SettingGroupHit {
  group : Int32
  items : Array[Int32]
}

///|
/// 按搜索词过滤一个页面：分组标题匹配时整组留下，否则只留匹配的设置项；没有留下任何分组的
/// 页面返回 `None`（列表里隐藏）。
fn SettingPage::filter(
  self : SettingPage,
  query : String,
) -> Array[SettingGroupHit]? {
  let hits = []
  for g in 0..<self.groups.length() {
    let group = self.groups[g]
    let title_hit = match group.title {
      Some(t) => query.trim().is_empty() || setting_matches(query, [t])
      None => query.trim().is_empty()
    }
    let items = []
    for i in 0..<group.items.length() {
      if title_hit || group.items[i].matches(query) {
        items.push(i)
      }
    }
    if !items.is_empty() {
      hits.push({ group: g, items, })
    }
  }
  if hits.is_empty() {
    None
  } else {
    Some(hits)
  }
}

// ---- 状态 ----

///|
/// 页面列表里的一行：分区标题或页面。
priv enum SettingEntry {
  Heading(String)
  Page(Int32)
}

///|
/// 设置页的状态：选中的页面、搜索框、滚动位置，以及每帧由 `Settings` 交进来的页面内容。
pub struct SettingsState {
  priv query_input : @ui.Entity[@ui.TextInput]
  priv scroll : @ui.ScrollHandle
  /// 并排时页面列表的滚动
  priv pages_scroll : @ui.ScrollHandle
  /// 换了页面，下一帧把它滚进页面列表的可见范围
  priv mut reveal_page : Bool
  priv mut selected : Int32
  priv mut query : String
  priv mut id : String
  priv pages : Array[SettingPage]
  priv entries : Array[SettingEntry]
  priv mut searchable : Bool
  priv mut sidebar_width : Float
  /// 上一帧量出的自身宽度，还没画过时是 0
  priv mut width : Float
}

///|
pub fn SettingsState::new(cx : @ui.Context[SettingsState]) -> SettingsState {
  let input = cx.new_entity(icx => {
    @ui.TextInput::new(
      icx,
      placeholder=KitStrings::for_locale(icx.app().locale()).search_placeholder,
      style_fn=setting_search_style,
    )
  })
  let state : SettingsState = {
    query_input: input,
    scroll: @ui.ScrollHandle::new(),
    pages_scroll: @ui.ScrollHandle::new(),
    reveal_page: false,
    selected: 0,
    query: "",
    id: "settings",
    pages: [],
    entries: [],
    searchable: true,
    sidebar_width: 220.0,
    width: 0.0,
  }
  // 搜索框的内容变了：更新搜索词并重画；订阅随本实体一起释放
  cx.observe(input, (this, input, cx) => {
    let text = input.read(cx.app()).text().trim().to_owned()
    if text != this.query {
      this.query = text
      cx.notify()
    }
  })
  |> ignore
  state
}

///|
/// 搜索框的外观：没有边框，贴在侧栏上。
fn setting_search_style() -> @ui.TextInputStyle {
  { ..input_style(size=Small), border_width: 0.0, }
}

///|
/// 当前选中的页面序号（在所有页面里的序号，和过滤无关）。
pub fn SettingsState::selected_index(self : SettingsState) -> Int32 {
  self.selected
}

///|
/// 选中某个页面；序号越界时钳在范围里。
pub fn SettingsState::set_selected_index(
  self : SettingsState,
  index : Int32,
  cx : @ui.Context[SettingsState],
) -> Unit {
  let index = index.clamp(min=0, max=(self.pages.length() - 1).max(0))
  if index != self.selected {
    self.selected = index
    self.scroll.scroll_to(0.0)
    self.reveal_page = true
    cx.notify()
  }
}

///|
/// 当前的搜索词。
pub fn SettingsState::query(self : SettingsState) -> String {
  self.query
}

///|
/// 设置搜索词（同时写进搜索框）。
pub fn SettingsState::set_query(
  self : SettingsState,
  query : String,
  window : @ui.Window,
  cx : @ui.Context[SettingsState],
) -> Unit {
  let query = query.trim().to_owned()
  if query != self.query {
    self.query = query
    self.query_input.update(cx.app(), (input, icx) => input.set_text(query, icx))
    cx.notify()
  }
  ignore(window)
}

///|
/// 现在列表里可见的页面（搜索词过滤后），按页面序号。
fn SettingsState::visible_pages(self : SettingsState) -> Array[Int32] {
  let out = []
  for i in 0..<self.pages.length() {
    if self.pages[i].filter(self.query) is Some(_) {
      out.push(i)
    }
  }
  out
}

///|
/// 实际显示的页面：选中的页面在过滤后还在就是它，否则是第一个可见的页面（不改选中的序号，
/// 清掉搜索词后回到原来的页面）；一个也没有是 -1。
fn SettingsState::shown_page(self : SettingsState) -> Int32 {
  let visible = self.visible_pages()
  if visible.is_empty() {
    -1
  } else if visible.contains(self.selected) {
    self.selected
  } else {
    visible[0]
  }
}

// ---- 元素 ----

///|
/// 设置页元素：每帧把页面内容交给状态，再嵌进去。
pub struct Settings {
  priv id : String
  priv state : @ui.Entity[SettingsState]
  priv pages : Array[SettingPage]
  priv entries : Array[SettingEntry]
  priv mut searchable : Bool
  priv mut sidebar_width : Float
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
/// 新建设置页。`id` 在窗口里要唯一，根元素的 id 是 `<id>`，页面列表里的页面是
/// `<id>-page-<序号>`，搜索框是 `<id>-search`。
pub fn Settings::new(
  id : String,
  state : @ui.Entity[SettingsState],
) -> Settings {
  {
    id,
    state,
    pages: [],
    entries: [],
    searchable: true,
    sidebar_width: 220.0,
    refine: None,
  }
}

///|
pub fn Settings::page(self : Settings, page : SettingPage) -> Settings {
  self.entries.push(Page(self.pages.length()))
  self.pages.push(page)
  self
}

///|
/// 加一个分区：页面列表里先是它的标题，再是它的页面。
pub fn Settings::section(self : Settings, section : SettingSection) -> Settings {
  self.entries.push(Heading(section.heading))
  for page in section.pages {
    self.page(page) |> ignore
  }
  self
}

///|
/// 是否有搜索框，默认有。
pub fn Settings::searchable(self : Settings, searchable : Bool) -> Settings {
  self.searchable = searchable
  self
}

///|
/// 页面列表的宽度，默认 220。窄到改成单栏时不用它。
pub fn Settings::sidebar_width(self : Settings, width : Float) -> Settings {
  self.sidebar_width = width
  self
}

///|
pub fn Settings::refine(self : Settings, f : (@ui.Div) -> @ui.Div) -> Settings {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for Settings with fn into_any(self) {
  @ui.component(self)
}

///|
pub extend Settings with @ui.IntoElement::{into_any}

///|
pub impl @ui.RenderOnce for Settings with fn render(self, _window, app) {
  self.state.update(app, (state, _) => {
    state.id = self.id
    state.pages.clear()
    for page in self.pages {
      state.pages.push(page)
    }
    state.entries.clear()
    for entry in self.entries {
      state.entries.push(entry)
    }
    state.searchable = self.searchable
    state.sidebar_width = self.sidebar_width
    if state.selected >= self.pages.length() {
      state.selected = (self.pages.length() - 1).max(0)
    }
  })
  let root = @ui.div().id(self.id).size_full().child(self.state)
  let root = match self.refine {
    Some(f) => f(root)
    None => root
  }
  root.into_any()
}

// ---- 画 ----

///|
/// 一个设置项的控件。
fn SettingItem::control(
  self : SettingItem,
  window : @ui.Window,
  app : @ui.App,
) -> @ui.AnyElement {
  let theme = Theme::global()
  let recording = window.accessibility_recording()
  // 控件的名字和说明来自设置项的外框（`a11y_field`，见 `SettingItem::build`）
  match self.field.kind {
    Switch(value, change) =>
      @ui.div()
      .id("\{self.id}-control")
      .child(
        Switch::new(self.id)
        .checked(value)
        .disabled(self.disabled)
        .on_change(change),
      )
      .into_any()
    Checkbox(value, change) =>
      @ui.div()
      .id("\{self.id}-control")
      .child(
        Checkbox::new(self.id)
        .checked(value)
        .disabled(self.disabled)
        .on_change(change),
      )
      .into_any()
    Choice(options, selected, change) => {
      let current = if selected >= 0 && selected < options.length() {
        options[selected]
      } else {
        ""
      }
      let button = Button::new("\{self.id}-choice")
        .label(current)
        .outline()
        .small()
        .disabled(self.disabled)
        .dropdown_caret(true)
      let menu = button
        .dropdown_menu((menu, _, _) => {
          for i in 0..<options.length() {
            menu.item(
              PopupMenuItem::new(options[i])
              .checked(i == selected)
              .on_click((_, window, app) => change(i, window, app)),
            )
            |> ignore
          }
          menu
        })
        .choice(self.title_id(), current)
      @ui.div().id("\{self.id}-control").child(menu).into_any()
    }
    Stepper(value, min, max, step, change) => {
      let apply = (delta : Double, window : @ui.Window, app : @ui.App) => {
        if !self.disabled {
          let next = setting_step_value(value, delta, min, max)
          if next != value {
            change(next, window, app)
          }
        }
      }
      let button = (delta : Double, name : String, icon : @icons.IconName) => {
        let b = @ui.div()
          .flex_none()
          .w(28.0)
          .h(28.0)
          .flex()
          .items_center()
          .justify_center()
          .child(@icons.icon(icon).size(14.0).decorative())
        cb_activatable(b, "\{self.id}-\{name}", window, radius=theme.radius, (
          _,
          window,
          app,
        ) => apply(delta, window, app))
        |> ignore
        if recording {
          let text = KitStrings::of(window)
          b
          .a11y_role(Button)
          .a11y_label(if delta > 0.0 { text.increase } else { text.decrease })
          |> ignore
        }
        b
      }
      let control = h_flex()
        .id("\{self.id}-control")
        .rounded(theme.radius)
        .border(1.0)
        .border_color(theme.colors.input)
        .bg(theme.input_background())
        .child(button(-step, "decrease", Minus))
        .child(
          @ui.div()
          .min_w(40.0)
          .px(4.0)
          .text_center()
          .text_size(13.0)
          .child(chart_format_value(value)),
        )
        .child(button(step, "increase", Plus))
      if self.disabled {
        control.opacity(0.5) |> ignore
      }
      if recording {
        control.a11y_role(SpinButton).a11y_range(value, min~, max~, step~)
        |> ignore
        if self.disabled {
          control.a11y_disabled() |> ignore
        } else {
          control
          .a11y_on_increment((window, app) => apply(step, window, app))
          .a11y_on_decrement((window, app) => apply(-step, window, app))
          |> ignore
        }
      }
      control.into_any()
    }
    Input(input) => {
      let host = @ui.div().id("\{self.id}-control").w_full().child(input)
      host.into_any()
    }
    Element(build) => build(window, app)
  }
}

///|
/// 标题元素的编号，控件的名字引用它。
fn SettingItem::title_id(self : SettingItem) -> String {
  "\{self.id}-title"
}

///|
/// 一个设置项：左边标题说明，右边控件；`vertical` 或 `stacked`（一行放不下）时控件在
/// 下面。
fn SettingItem::build(
  self : SettingItem,
  stacked : Bool,
  window : @ui.Window,
  app : @ui.App,
  text : KitStrings,
) -> @ui.Div {
  let theme = Theme::global()
  let c = theme.colors
  let recording = window.accessibility_recording()
  let title = @ui.div()
    .text_size(14.0)
    .line_height(20.0)
    .font_weight(500)
    .child(self.title)
  if recording {
    title.id(self.title_id()).a11y_role(Label) |> ignore
  }
  let heading = v_flex().flex_1().min_w(0.0).gap(2.0).child(title)
  let note_id = "\{self.id}-note"
  if self.description is Some(description) {
    let note = @ui.div()
      .text_size(12.0)
      .line_height(16.0)
      .text_color(c.muted_foreground)
      .child(description)
    if recording {
      note.id(note_id).a11y_role(Label) |> ignore
    }
    heading.child(note) |> ignore
  }
  let controls = dir_row(app).gap(8.0).flex_none()
  let vertical = self.vertical || stacked
  if vertical {
    controls.w_full() |> ignore
  }
  if self.dirty && self.on_reset is Some(reset) {
    let button = @ui.div()
      .flex_none()
      .px(8.0)
      .h(fit_text_height(window, 24.0, 12.0 * 1.4))
      .flex()
      .items_center()
      .gap(4.0)
      .text_size(12.0)
      .text_color(c.muted_foreground)
      .child(@icons.icon(Undo2).size(12.0).decorative())
      .child(text.setting_reset)
    cb_activatable(button, "\{self.id}-reset", window, radius=theme.radius, (
      _,
      window,
      app,
    ) => reset(window, app))
    |> ignore
    button.hover(s => s.bg(c.accent)) |> ignore
    if window.accessibility_recording() {
      button
      .a11y_role(Button)
      .a11y_label(kit_format(text.setting_reset_item, [self.title]))
      |> ignore
    }
    controls.child(button) |> ignore
  }
  controls.child(self.control(window, app)) |> ignore
  let row = if vertical {
    v_flex().gap(8.0).child(heading).child(controls)
  } else {
    dir_row(app).gap(16.0).child(heading).child(controls)
  }
  let row = row.id("\{self.id}-row").px(16.0).py(12.0)
  if recording {
    row.a11y_role(Group).a11y_field().a11y_labelled_by([self.title_id()])
    |> ignore
    if self.description is Some(_) {
      row.a11y_described_by([note_id]) |> ignore
    }
  }
  row
}

///|
/// 按键换到相邻或头尾的可见页面，返回是不是换页的键。
fn SettingsState::move_page(
  self : SettingsState,
  key : String,
  window : @ui.Window,
  cx : @ui.Context[SettingsState],
) -> Bool {
  let visible = self.visible_pages()
  if visible.is_empty() {
    return false
  }
  let position = visible.search(self.shown_page()).unwrap_or(0)
  let next = match key {
    "down" => (position + 1).min(visible.length() - 1)
    "up" => (position - 1).max(0)
    "home" => 0
    "end" => visible.length() - 1
    _ => return false
  }
  self.set_selected_index(visible[next], cx)
  window.refresh()
  true
}

///|
/// 页面列表四周的留白。
let setting_pages_padding : Float = 8.0

///|
/// 把页面列表里的当前项滚进可见范围 `view`；第一项连同上面的分区标题一起露出来。
fn SettingsState::reveal_page_item(
  self : SettingsState,
  item : @scene.Bounds,
  view : @scene.Bounds,
  first : Bool,
) -> Unit {
  let top = view.y + setting_pages_padding
  let bottom = view.bottom() - setting_pages_padding
  if first {
    self.pages_scroll.scroll_to(0.0)
  } else if item.y < top {
    self.pages_scroll.scroll_by(item.y - top)
  } else if item.bottom() > bottom {
    self.pages_scroll.scroll_by(item.bottom() - bottom)
  }
}

///|
fn SettingsState::build_sidebar(
  self : SettingsState,
  shown : Int32,
  compact : Bool,
  window : @ui.Window,
  app : @ui.App,
  cx : @ui.Context[SettingsState],
  text : KitStrings,
  rtl : Bool,
) -> @ui.Div {
  let theme = Theme::global()
  let c = theme.colors
  let visible = self.visible_pages()
  let list = if compact {
    // 左右方向键只在页面列表上换页，搜索框里仍是移动光标
    dir_row(app)
    .flex_wrap()
    .gap(4.0)
    .p(8.0)
    .on_key_down((event, window, _) => {
      let key = match event.keystroke.key {
        "left" => if rtl { "down" } else { "up" }
        "right" => if rtl { "up" } else { "down" }
        _ => return
      }
      if self.move_page(key, window, cx) {
        window.stop_propagation()
      }
    })
  } else {
    v_flex()
    .id("\{self.id}-pages")
    .gap(2.0)
    .p(setting_pages_padding)
    .size_full()
    .overflow_y_scroll(self.pages_scroll)
  }
  let mut position = 0
  let mut heading : String? = None
  // 当前页面那一项这一帧画在哪儿
  let active_item : Ref[@scene.Bounds?] = Ref(None)
  for entry in self.entries {
    match entry {
      Heading(title) => heading = Some(title)
      Page(index) => {
        if !visible.contains(index) {
          continue
        }
        if !compact && heading is Some(title) {
          list.child(
            @ui.div()
            .px(8.0)
            .pt(if position == 0 { 0.0 } else { 12.0 })
            .pb(4.0)
            .text_size(12.0)
            .text_color(c.muted_foreground)
            .child(title),
          )
          |> ignore
          heading = None
        }
        let page = self.pages[index]
        let active = index == shown
        let item = dir_row(app)
          .gap(8.0)
          .px(8.0)
          .py(6.0)
          .rounded(theme.radius)
          .text_size(14.0)
          .line_height(20.0)
          .text_color(
            if active {
              c.sidebar_accent_foreground
            } else {
              c.sidebar_foreground
            },
          )
        if active {
          item.bg(c.sidebar_accent).font_weight(500) |> ignore
          if !compact {
            item.child(
              fill_probe((bounds, _) => active_item.val = Some(bounds)),
            )
            |> ignore
          }
        } else {
          item.hover(s => s.bg(c.sidebar_accent.opacity(0.6))) |> ignore
        }
        if page.icon is Some(icon) {
          item.child(@icons.icon(icon).size(16.0).decorative()) |> ignore
        }
        let title = @ui.div().truncate().child(page.title)
        if compact {
          title.min_w(0.0) |> ignore
        } else {
          title.flex_1() |> ignore
        }
        item.child(title) |> ignore
        let count = visible.length()
        let ordinal = position + 1
        cb_activatable(
          item,
          "\{self.id}-page-\{index}",
          window,
          radius=theme.radius,
          (_, window, _) => {
            self.set_selected_index(index, cx)
            window.refresh()
          },
        )
        |> ignore
        if window.accessibility_recording() {
          item
          .a11y_role(Tab)
          .a11y_label(page.title)
          .a11y_selected(active)
          .a11y_position(ordinal, count)
          |> ignore
        }
        list.child(item) |> ignore
        position += 1
      }
    }
  }
  let list = if compact {
    list
  } else {
    // 探针画在列表之后，拿到的是同一帧的当前项
    @ui.div()
    .flex_1()
    .min_h(0.0)
    .child(list)
    .child(
      fill_probe((view, window) => {
        if self.reveal_page && active_item.val is Some(item) {
          self.reveal_page = false
          self.reveal_page_item(item, view, visible.get(0) == Some(shown))
          window.request_animation_frame()
        }
      }),
    )
  }
  let sidebar = v_flex()
    .id("\{self.id}-sidebar")
    .flex_none()
    .bg(c.sidebar)
    .border_color(c.sidebar_border)
  if compact {
    sidebar.w_full().border_b(1.0) |> ignore
  } else {
    sidebar.w(self.sidebar_width).h_full() |> ignore
    if rtl {
      sidebar.border_l(1.0) |> ignore
    } else {
      sidebar.border_r(1.0) |> ignore
    }
  }
  if self.searchable {
    sidebar.child(
      dir_row(app)
      .id("\{self.id}-search")
      .gap(8.0)
      .mx(8.0)
      .mt(8.0)
      .px(8.0)
      .py(2.0)
      .rounded(theme.radius)
      .border(1.0)
      .border_color(c.input)
      .bg(theme.input_background())
      .child(
        @icons.icon(Search)
        .size(14.0)
        .decorative()
        .text_color(c.muted_foreground),
      )
      .child(@ui.div().flex_1().min_w(0.0).child(self.query_input)),
    )
    |> ignore
  }
  sidebar.child(list) |> ignore
  // 上下方向键、Home、End 在可见页面间换页
  sidebar.on_key_down((event, window, _) => {
    if self.move_page(event.keystroke.key, window, cx) {
      window.stop_propagation()
    }
  })
  |> ignore
  if window.accessibility_recording() {
    sidebar.a11y_role(TabList).a11y_label(text.setting_pages) |> ignore
    if compact {
      sidebar.a11y_orientation(Horizontal) |> ignore
    }
  }
  sidebar
}

///|
fn SettingsState::build_content(
  self : SettingsState,
  shown : Int32,
  compact : Bool,
  window : @ui.Window,
  app : @ui.App,
  text : KitStrings,
) -> @ui.Div {
  let theme = Theme::global()
  let c = theme.colors
  let content = v_flex().id("\{self.id}-content").min_w(0.0)
  if compact {
    // 单栏时连同页面列表一起滚动，滚动容器是外面的根元素
    content.w_full().flex_none() |> ignore
  } else {
    content.flex_1().h_full().overflow_y_scroll(self.scroll) |> ignore
  }
  let inner = v_flex()
    .w_full()
    .max_w(760.0)
    .p(if compact { 16.0 } else { 24.0 })
    .gap(24.0)
  if shown < 0 {
    inner.child(
      @ui.div()
      .text_color(c.muted_foreground)
      .text_size(14.0)
      .child(KitStrings::of(window).no_results),
    )
    |> ignore
    return content.child(inner)
  }
  let page = self.pages[shown]
  inner.child(
    v_flex()
    .gap(4.0)
    .child(
      @ui.div()
      .text_size(20.0)
      .line_height(28.0)
      .font_weight(600)
      .child(page.title),
    )
    .child(
      @ui.div()
      .text_size(14.0)
      .text_color(c.muted_foreground)
      .child(page.description.unwrap_or("")),
    ),
  )
  |> ignore
  // 窄窗口里大号文字和控件排在一行会把标题挤成一字一行
  let stacked = compact && window.text_scale() >= 1.5
  for hit in page.filter(self.query).unwrap_or([]) {
    let group = page.groups[hit.group]
    let box = v_flex()
      .rounded(theme.radius_lg)
      .border(1.0)
      .border_color(c.border)
      .bg(c.background)
    for k in 0..<hit.items.length() {
      let item = group.items[hit.items[k]]
      let row = item.build(stacked, window, app, text)
      if k > 0 {
        row.border_t(1.0).border_color(c.border) |> ignore
      }
      box.child(row) |> ignore
    }
    let section = v_flex().gap(8.0)
    if group.title is Some(title) {
      let heading = v_flex()
        .gap(2.0)
        .child(@ui.div().text_size(14.0).font_weight(600).child(title))
      if group.description is Some(description) {
        heading.child(
          @ui.div()
          .text_size(12.0)
          .text_color(c.muted_foreground)
          .child(description),
        )
        |> ignore
      }
      section.child(heading) |> ignore
    }
    section.child(box) |> ignore
    if window.accessibility_recording() {
      section
      .id("\{self.id}-group-\{shown}-\{hit.group}")
      .a11y_role(Group)
      .a11y_label(group.title.unwrap_or(page.title))
      |> ignore
    }
    inner.child(section) |> ignore
  }
  if window.accessibility_recording() {
    content.a11y_role(TabPanel).a11y_label(page.title) |> ignore
  }
  content.child(inner)
}

///|
pub impl @ui.Render for SettingsState with fn render(self, window, cx) {
  let text = KitStrings::of(window)
  let app = window.app()
  // 搜索框的占位文字跟着语言；读屏的名字同它（输入了文字后占位文字就不显示了）
  let placeholder = KitStrings::of(window).search_placeholder
  self.query_input.update(app, (input, icx) => {
    input.set_placeholder(placeholder, icx)
    input.set_a11y_label(Some(placeholder), icx)
  })
  let shown = self.shown_page()
  let rtl = @ui.LayoutDirection::global(app).is_rtl()
  // 第一帧还没量过，先按窗口宽度算
  let width = if self.width > 0.0 {
    self.width
  } else {
    window.viewport_size().0
  }
  // 文字放大后内容要的宽度跟着变大
  let min_content = setting_min_content * window.text_scale().max(1.0)
  let narrow = (width : Float) => width < self.sidebar_width + min_content
  let compact = narrow(width)
  let layout = if compact {
    v_flex().id("\{self.id}-body").overflow_y_scroll(self.scroll)
  } else {
    @ui.div().flex().flex_row_dir(app).items_start()
  }
  let root = layout
    .size_full()
    .bg(Theme::global().colors.background)
    .text_color(Theme::global().colors.foreground)
    // Esc 先清搜索词，空了就交给外层
    .on_key_down((event, window, _) => {
      if event.keystroke.key == "escape" && !self.query.is_empty() {
        self.set_query("", window, cx)
        window.stop_propagation()
        window.refresh()
      }
    })
    .child(self.build_sidebar(shown, compact, window, app, cx, text, rtl))
    .child(self.build_content(shown, compact, window, app, text))
    .child(
      fill_probe((bounds, window) => {
        self.width = bounds.width
        if narrow(bounds.width) != compact {
          window.request_animation_frame()
        }
      }),
    )
  root.into_any()
}

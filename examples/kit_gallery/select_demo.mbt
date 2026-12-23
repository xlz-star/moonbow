// 下拉框和列表的演示：四档尺寸、占位文字、禁用、清除按钮、自定义图标和标题前缀、
// 可搜索（高亮匹配）、分组、自定义行（图标加副标题、禁用项）、一万项的虚拟化、
// 无外观、固定菜单宽度和空状态；还有一个分区的 `List`：分区头、尾，键盘选中，
// 右键标记，加载中。各控件的状态都存在这里，选了就改，`notify` 重画。

///|
/// 演示页的逻辑宽度。
pub let select_demo_width : Float = 980.0

///|
pub let select_demo_height : Float = 1180.0

///|
/// 一块带标题的卡片。
fn sd_section(title : String, description : String) -> @ui.Div {
  let theme = @kit.Theme::global()
  let c = theme.colors
  @kit.v_flex()
  .gap(12.0)
  .p(16.0)
  .rounded(theme.radius_lg)
  .border(1.0)
  .border_color(c.border)
  .bg(c.background)
  .child(
    @kit.v_flex()
    .gap(2.0)
    .child(@ui.div().text_size(@kit.rem(1.0)).font_weight(600).child(title))
    .child(
      @ui.div()
      .text_size(@kit.rem(0.8125))
      .text_color(c.muted_foreground)
      .child(description),
    ),
  )
}

///|
/// 控件下面的小字：当前选中的值。
fn sd_readout(text : String) -> @ui.Div {
  @ui.div()
  .text_size(@kit.rem(0.75))
  .text_color(@kit.Theme::global().colors.muted_foreground)
  .child(text)
}

///|
/// 一格：小标题、控件、选中的值。
fn sd_cell(
  label : String,
  width : Float,
  content : @ui.AnyElement,
  readout : String,
) -> @ui.Div {
  @kit.v_flex()
  .w(width)
  .min_w(0.0)
  .gap(6.0)
  .child(
    @ui.div()
    .text_size(@kit.rem(0.75))
    .text_color(@kit.Theme::global().colors.muted_foreground)
    .child(label),
  )
  .child(content)
  .child(sd_readout(readout))
}

///|
/// 演示用的字符串列表。
fn sd_strings(titles : Array[String]) -> @kit.SearchableListDelegate[String] {
  @kit.SearchableVec::new(@kit.SearchableItem::of_strings(titles)).delegate()
}

///|
let sd_languages : Array[String] = [
  "Rust", "Go", "MoonBit", "TypeScript", "Python", "Swift", "Kotlin", "Zig", "C++",
  "Java", "Ruby", "Elixir", "Haskell",
]

///|
/// 带图标和副标题的自定义行：值是编号，标题是名字。
fn sd_people() -> @kit.SearchableListDelegate[Int32] {
  let theme = @kit.Theme::global()
  let people : Array[(String, String, @icons.IconName)] = [
    ("张三", "设计 · 上海", Eye),
    ("李四", "研发 · 北京", Cpu),
    ("王五", "产品 · 深圳", Bell),
    ("赵六", "研发 · 杭州（休假中）", Clock),
    ("钱七", "运营 · 成都", Hash),
  ]
  let items = Array::makei(people.length(), i => {
    let (name, role, icon) = people[i]
    let item = @kit.SearchableItem::new(i, name)
      .with_render((_, _) => {
        @kit.h_flex()
        .gap(8.0)
        .child(
          @icons.icon(icon).size(16.0).text_color(theme.colors.muted_foreground),
        )
        .child(
          @kit.v_flex()
          .child(@ui.text(name))
          .child(
            @ui.div()
            .text_size(@kit.rem(0.75))
            .text_color(theme.colors.muted_foreground)
            .child(role),
          ),
        )
        .into_any()
      })
      .with_display_title(() => {
        @kit.h_flex()
        .gap(6.0)
        .child(
          @icons.icon(icon).size(14.0).text_color(theme.colors.muted_foreground),
        )
        .child(@ui.text(name))
        .into_any()
      })
    if i == 3 {
      item.disabled(true)
    } else {
      item
    }
  })
  @kit.SearchableVec::new(items).delegate()
}

///|
/// 分组的数据：水果、蔬菜、肉类。
fn sd_groups() -> @kit.SearchableGroups[String] {
  @kit.SearchableGroups::new([
    @kit.SearchableGroup::new("水果").with_items(
      @kit.SearchableItem::of_strings(["苹果", "香蕉", "橙子", "葡萄"]),
    ),
    @kit.SearchableGroup::new("蔬菜").with_items(
      @kit.SearchableItem::of_strings([
        "白菜", "土豆", "番茄", "黄瓜", "菠菜",
      ]),
    ),
    @kit.SearchableGroup::new("肉类").with_items(
      @kit.SearchableItem::of_strings(["牛肉", "猪肉", "鸡肉"]),
    ),
  ])
}

///|
/// 一万项：虚拟化，只构建看得见的行。
fn sd_many() -> @kit.SearchableListDelegate[String] {
  sd_strings(Array::makei(10000, i => "第 \{i + 1} 项"))
}

///|
/// 演示用的 `List` 委托：三个分区，分区头、尾，点击或回车确认，右键标记。
pub struct DemoListDelegate {
  titles : Array[Array[String]]
  mut confirmed : @kit.IndexPath?
  mut right_clicked : @kit.IndexPath?
  loading : Bool
  mut matched : Array[Array[String]]
  mut last_event : String
}

///|
fn DemoListDelegate::new() -> DemoListDelegate {
  let titles = [
    ["收件箱", "星标邮件", "草稿"],
    ["工作", "家人", "旅行", "购物", "财务", "学习"],
    ["已发送", "归档", "垃圾邮件"],
  ]
  {
    titles,
    confirmed: None,
    right_clicked: None,
    loading: false,
    matched: titles,
    last_event: "",
  }
}

///|
impl @kit.ListDelegate for DemoListDelegate with fn sections_count(self, _) {
  self.matched.length()
}

///|
impl @kit.ListDelegate for DemoListDelegate with fn items_count(
  self,
  section,
  _,
) {
  self.matched[section].length()
}

///|
impl @kit.ListDelegate for DemoListDelegate with fn render_item(self, ix, _, _) {
  let title = self.matched[ix.section][ix.row]
  let item = @kit.ListItem::new("item")
    .rounded(@kit.Theme::global().radius)
    .check_icon(Check)
    .confirmed(self.confirmed == Some(ix))
    .child(title)
  Some(@kit.ListRow::new(item))
}

///|
impl @kit.ListDelegate for DemoListDelegate with fn render_section_header(
  _,
  section,
  _,
  _,
) {
  let names = ["常用", "标签", "其他"]
  Some(
    @ui.div()
    .px(12.0)
    .py(4.0)
    .text_size(@kit.rem(0.75))
    .text_color(@kit.Theme::global().colors.muted_foreground)
    .child(names[section % 3])
    .into_any(),
  )
}

///|
impl @kit.ListDelegate for DemoListDelegate with fn render_section_footer(
  _,
  section,
  _,
  _,
) {
  if section == 2 {
    None
  } else {
    Some(
      @ui.div()
      .mx(12.0)
      .my(2.0)
      .h(1.0)
      .bg(@kit.Theme::global().colors.border)
      .into_any(),
    )
  }
}

///|
impl @kit.ListDelegate for DemoListDelegate with fn set_selected_index(
  _,
  _,
  _,
  _,
) {
  ()
}

///|
impl @kit.ListDelegate for DemoListDelegate with fn set_right_clicked_index(
  self,
  ix,
  _,
  _,
) {
  self.right_clicked = ix
}

///|
impl @kit.ListDelegate for DemoListDelegate with fn confirm(
  self,
  secondary,
  _,
  cx,
) {
  let state = cx.entity().read(cx.app())
  self.confirmed = state.selected_index()
  self.last_event = if secondary { "次要确认" } else { "确认" }
}

///|
impl @kit.ListDelegate for DemoListDelegate with fn cancel(self, _, _) {
  self.last_event = "取消"
}

///|
impl @kit.ListDelegate for DemoListDelegate with fn loading(self, _) {
  self.loading
}

///|
impl @kit.ListDelegate for DemoListDelegate with fn perform_search(
  self,
  query,
  _,
  _,
) {
  let lowered = query.to_lower()
  self.matched = self.titles.map(section => {
    section.filter(title => title.to_lower().contains(lowered))
  })
}

///|
/// 演示里用到的所有下拉框和列表，第一次画的时候才创建：创建下拉框状态要有窗口。
priv struct SelectParts {
  sizes : Array[@ui.Entity[@kit.SelectState[String]]]
  placeholder : @ui.Entity[@kit.SelectState[String]]
  chosen : @ui.Entity[@kit.SelectState[String]]
  disabled : @ui.Entity[@kit.SelectState[String]]
  cleanable : @ui.Entity[@kit.SelectState[String]]
  prefixed : @ui.Entity[@kit.SelectState[String]]
  searchable : @ui.Entity[@kit.SelectState[String]]
  grouped : @ui.Entity[@kit.SelectState[String]]
  many : @ui.Entity[@kit.SelectState[String]]
  people : @ui.Entity[@kit.SelectState[Int32]]
  flat : @ui.Entity[@kit.SelectState[String]]
  wide : @ui.Entity[@kit.SelectState[String]]
  empty : @ui.Entity[@kit.SelectState[String]]
  list : @ui.Entity[@kit.ListState[DemoListDelegate]]
  list_search : @ui.Entity[@kit.ListState[DemoListDelegate]]
}

///|
pub struct SelectDemo {
  priv mut parts : SelectParts?
  /// 每个下拉框最近一次确认的值，显示在它下面
  priv last : Map[String, String]
}

///|
pub fn SelectDemo::new(_cx : @ui.Context[SelectDemo]) -> SelectDemo {
  { parts: None, last: {}, }
}

///|
fn make_select(
  cx : @ui.Context[SelectDemo],
  key : String,
  window : @ui.Window,
  items : @kit.SearchableListDelegate[String],
  selected~ : @kit.IndexPath? = None,
  searchable~ : Bool = false,
  last~ : Map[String, String],
) -> @ui.Entity[@kit.SelectState[String]] {
  let entity = cx.new_entity(select_cx => {
    @kit.SelectState::new(items, selected, window, select_cx).searchable(
      searchable,
    )
  })
  entity
  .read(cx.app())
  .events()
  .subscribe((event, _) => {
    last[key] = match event {
      Confirm(Some(value)) => value
      Confirm(None) => "（已清除）"
    }
  })
  |> ignore
  // 选中后重画，下面的“当前值”才会更新
  cx.observe(entity, (_, _, cx) => cx.notify()) |> ignore
  entity
}

///|
fn sd_path(section : Int32, row : Int32) -> @kit.IndexPath {
  { section, row, column: 0, }
}

///|
fn build_parts(
  cx : @ui.Context[SelectDemo],
  window : @ui.Window,
  last : Map[String, String],
) -> SelectParts {
  let sizes = ["xs", "sm", "md", "lg"].map(key => {
    make_select(
      cx,
      key,
      window,
      sd_strings(sd_languages),
      selected=Some(sd_path(0, 2)),
      last~,
    )
  })
  let people = cx.new_entity(select_cx => {
    @kit.SelectState::new(sd_people(), None, window, select_cx).searchable(true)
  })
  people
  .read(cx.app())
  .events()
  .subscribe((event, _) => {
    last["people"] = match event {
      Confirm(Some(value)) => "编号 \{value}"
      Confirm(None) => "（已清除）"
    }
  })
  |> ignore
  cx.observe(people, (_, _, cx) => cx.notify()) |> ignore
  let list = cx.new_entity(list_cx => {
    @kit.ListState::new(DemoListDelegate::new(), window, list_cx)
  })
  let list_search = cx.new_entity(list_cx => {
    @kit.ListState::new(DemoListDelegate::new(), window, list_cx)
  })
  list_search.update(cx.app(), (state, state_cx) => {
    state.set_searchable(true, state_cx)
  })
  cx.observe(list, (_, _, cx) => cx.notify()) |> ignore
  cx.observe(list_search, (_, _, cx) => cx.notify()) |> ignore
  {
    sizes,
    placeholder: make_select(
      cx,
      "placeholder",
      window,
      sd_strings(sd_languages),
      last~,
    ),
    chosen: make_select(
      cx,
      "chosen",
      window,
      sd_strings(sd_languages),
      selected=Some(sd_path(0, 1)),
      last~,
    ),
    disabled: make_select(
      cx,
      "disabled",
      window,
      sd_strings(sd_languages),
      selected=Some(sd_path(0, 0)),
      last~,
    ),
    cleanable: make_select(
      cx,
      "cleanable",
      window,
      sd_strings(sd_languages),
      selected=Some(sd_path(0, 2)),
      last~,
    ),
    prefixed: make_select(
      cx,
      "prefixed",
      window,
      sd_strings(sd_languages),
      selected=Some(sd_path(0, 3)),
      last~,
    ),
    searchable: make_select(
      cx,
      "searchable",
      window,
      sd_strings(sd_languages),
      searchable=true,
      last~,
    ),
    grouped: make_select(
      cx,
      "grouped",
      window,
      sd_groups().delegate(),
      searchable=true,
      selected=Some(sd_path(1, 2)),
      last~,
    ),
    many: make_select(cx, "many", window, sd_many(), searchable=true, last~),
    people,
    flat: make_select(cx, "flat", window, sd_strings(sd_languages), last~),
    wide: make_select(
      cx,
      "wide",
      window,
      sd_strings(["短", "一个很长很长很长很长很长的选项标题"]),
      last~,
    ),
    empty: make_select(cx, "empty", window, sd_strings([]), last~),
    list,
    list_search,
  }
}

///|
fn SelectDemo::value_text(self : SelectDemo, key : String) -> String {
  match self.last.get(key) {
    Some(text) => "最近确认：\{text}"
    None => "还没有确认过"
  }
}

///|
impl @ui.Render for SelectDemo with fn render(self, window, cx) {
  let theme = @kit.Theme::global()
  let c = theme.colors
  let parts = match self.parts {
    Some(parts) => parts
    None => {
      let parts = build_parts(cx, window, self.last)
      self.parts = Some(parts)
      parts
    }
  }
  let languages_size = (label : String, size : @kit.Size, index : Int32) => {
    sd_cell(
      label,
      200.0,
      @ui.component(
        @kit.Select::new(parts.sizes[index])
        .a11y_label(label)
        .with_size(size)
        .w(190.0),
      ),
      self.value_text(["xs", "sm", "md", "lg"][index]),
    )
  }
  let sizes = flow()
    .child(languages_size("XSmall", XSmall, 0))
    .child(languages_size("Small", Small, 1))
    .child(languages_size("Medium", Medium, 2))
    .child(languages_size("Large", Large, 3))
  let states = flow()
    .child(
      sd_cell(
        "占位文字",
        200.0,
        @ui.component(
          @kit.Select::new(parts.placeholder)
          .a11y_label("语言")
          .w(190.0)
          .placeholder("选一种语言"),
        ),
        self.value_text("placeholder"),
      ),
    )
    .child(
      sd_cell(
        "已选",
        200.0,
        @ui.component(
          @kit.Select::new(parts.chosen).a11y_label("已选语言").w(190.0),
        ),
        self.value_text("chosen"),
      ),
    )
    .child(
      sd_cell(
        "禁用",
        200.0,
        @ui.component(
          @kit.Select::new(parts.disabled)
          .a11y_label("禁用的语言")
          .w(190.0)
          .disabled(true),
        ),
        "不能打开",
      ),
    )
    .child(
      sd_cell(
        "可清除",
        200.0,
        @ui.component(
          @kit.Select::new(parts.cleanable)
          .a11y_label("可清除的语言")
          .w(190.0)
          .cleanable(true),
        ),
        self.value_text("cleanable"),
      ),
    )
  let options = flow()
    .child(
      sd_cell(
        "标题前缀 + 自定义图标",
        200.0,
        @ui.component(
          @kit.Select::new(parts.prefixed)
          .a11y_label("带前缀的语言")
          .w(190.0)
          .title_prefix("语言：")
          .icon(Search),
        ),
        self.value_text("prefixed"),
      ),
    )
    .child(
      sd_cell(
        "无外观",
        200.0,
        @ui.component(
          @kit.Select::new(parts.flat)
          .a11y_label("无外观的语言")
          .w(190.0)
          .appearance(false),
        ),
        self.value_text("flat"),
      ),
    )
    .child(
      sd_cell(
        "固定菜单宽度 320，最高 140",
        200.0,
        @ui.component(
          @kit.Select::new(parts.wide)
          .a11y_label("固定菜单宽度的语言")
          .w(190.0)
          .menu_width(320.0)
          .menu_max_h(140.0),
        ),
        self.value_text("wide"),
      ),
    )
    .child(
      sd_cell(
        "空状态",
        200.0,
        @ui.component(
          @kit.Select::new(parts.empty).a11y_label("空列表").w(190.0),
        ),
        "没有任何选项",
      ),
    )
  let searching = flow()
    .child(
      sd_cell(
        "可搜索，高亮匹配",
        200.0,
        @ui.component(
          @kit.Select::new(parts.searchable)
          .a11y_label("搜索语言")
          .w(190.0)
          .highlight_matches(true)
          .search_placeholder("搜索语言…")
          .placeholder("搜索并选择"),
        ),
        self.value_text("searchable"),
      ),
    )
    .child(
      sd_cell(
        "分组 + 搜索",
        200.0,
        @ui.component(
          @kit.Select::new(parts.grouped)
          .a11y_label("分组语言")
          .w(190.0)
          .highlight_matches(true),
        ),
        self.value_text("grouped"),
      ),
    )
    .child(
      sd_cell(
        "一万项（虚拟化）",
        200.0,
        @ui.component(
          @kit.Select::new(parts.many)
          .a11y_label("一万项")
          .w(190.0)
          .placeholder("一万项")
          .highlight_matches(true),
        ),
        self.value_text("many"),
      ),
    )
    .child(
      sd_cell(
        "自定义行（灰显的是禁用项）",
        200.0,
        @ui.component(
          @kit.Select::new(parts.people)
          .a11y_label("人员")
          .w(190.0)
          .placeholder("选一个人"),
        ),
        self.value_text("people"),
      ),
    )
  let list_state = parts.list.read(cx.app())
  let list_delegate = list_state.delegate()
  let confirmed_title = match list_delegate.confirmed {
    Some(ix) => list_delegate.matched[ix.section][ix.row]
    None => "无"
  }
  let list_readout = "最近：\{list_delegate.last_event}  已确认：\{confirmed_title}"
  let plain_list = @ui.div()
    .w(260.0)
    .h(260.0)
    .rounded(theme.radius)
    .border(1.0)
    .border_color(c.border)
    .overflow_hidden()
    .child(@kit.List::new(parts.list))
  let search_list = @ui.div()
    .w(260.0)
    .h(260.0)
    .rounded(theme.radius)
    .border(1.0)
    .border_color(c.border)
    .overflow_hidden()
    .child(
      @kit.List::new(parts.list_search).search_placeholder("筛选文件夹"),
    )
  let loading_list = @ui.div()
    .w(260.0)
    .h(260.0)
    .rounded(theme.radius)
    .border(1.0)
    .border_color(c.border)
    .overflow_hidden()
    .child(@kit.list_loading())
  let lists = flow()
    .child(
      @kit.v_flex()
      .w(260.0)
      .gap(6.0)
      .child(
        sd_readout("分区、点击确认、右键标记、上下键移动"),
      )
      .child(plain_list)
      .child(sd_readout(list_readout)),
    )
    .child(
      @kit.v_flex()
      .w(260.0)
      .gap(6.0)
      .child(sd_readout("带搜索框，输入筛选"))
      .child(search_list),
    )
    .child(
      @kit.v_flex()
      .w(260.0)
      .gap(6.0)
      .child(sd_readout("加载中的骨架屏"))
      .child(loading_list),
    )
  @kit.v_flex()
  .size_full()
  .p(20.0)
  .gap(16.0)
  .bg(c.background)
  .text_color(c.foreground)
  .text_size(@kit.rem(0.875))
  .child(
    sd_section(
      "尺寸", "四档尺寸，打开后弹出列表和触发框一样宽。",
    ).child(sizes),
  )
  .child(
    sd_section("状态", "占位文字、已选、禁用、可清除。").child(
      states,
    ),
  )
  .child(
    sd_section(
      "选项", "标题前缀、自定义图标、无外观、固定菜单宽度和最大高度、空状态。",
    ).child(options),
  )
  .child(
    sd_section(
      "搜索、分组、虚拟化", "可搜索的下拉框打开后焦点在搜索框里；一万项只构建看得见的行。",
    ).child(searching),
  )
  .child(
    sd_section(
      "列表", "`List` 本身：分区头、分区尾、键盘和鼠标选中、搜索、加载中。",
    ).child(lists),
  )
  .into_any()
}

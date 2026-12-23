// 组合框的演示：单选、多选（点一项切换，菜单保持打开）、可搜索并高亮匹配、可清除、
// 分组、四档尺寸、自定义触发框（标签）、底部区域、自定义图标、禁用、一万项的
// 虚拟化。各组合框的状态存在这里，选了就改，`notify` 重画；每个组合框下面显示
// 最近一次 `Change` 和 `Confirm` 带来的值。

///|
/// 演示页的逻辑宽度。
pub let combobox_demo_width : Float = 980.0

///|
pub let combobox_demo_height : Float = 780.0

///|
/// 一块带标题的卡片。
fn cd_section(title : String, description : String) -> @ui.Div {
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
/// 一格：小标题、控件、选中的值。
fn cd_cell(
  label : String,
  width : Float,
  content : @ui.AnyElement,
  readout : String,
) -> @ui.Div {
  let muted = @kit.Theme::global().colors.muted_foreground
  @kit.v_flex()
  .w(width)
  .min_w(0.0)
  .gap(6.0)
  .child(@ui.div().text_size(@kit.rem(0.75)).text_color(muted).child(label))
  .child(content)
  .child(@ui.div().text_size(@kit.rem(0.75)).text_color(muted).child(readout))
}

///|
let cd_frameworks : Array[String] = [
  "React", "Vue", "Angular", "Svelte", "Solid", "Qwik", "Ember", "Lit", "Preact",
]

///|
fn cd_strings(titles : Array[String]) -> @kit.SearchableListDelegate[String] {
  @kit.SearchableVec::new(@kit.SearchableItem::of_strings(titles)).delegate()
}

///|
fn cd_groups() -> @kit.SearchableGroups[String] {
  @kit.SearchableGroups::new([
    @kit.SearchableGroup::new("前端").with_items(
      @kit.SearchableItem::of_strings(["React", "Vue", "Svelte"]),
    ),
    @kit.SearchableGroup::new("后端").with_items(
      @kit.SearchableItem::of_strings(["Rust", "Go", "Elixir", "Kotlin"]),
    ),
    @kit.SearchableGroup::new("工具").with_items(
      @kit.SearchableItem::of_strings(["Vite", "Webpack"]),
    ),
  ])
}

///|
fn cd_path(row : Int32) -> @kit.IndexPath {
  { section: 0, row, column: 0, }
}

///|
priv struct ComboboxParts {
  single : @ui.Entity[@kit.ComboboxState[String]]
  multiple : @ui.Entity[@kit.ComboboxState[String]]
  grouped : @ui.Entity[@kit.ComboboxState[String]]
  sizes : Array[@ui.Entity[@kit.ComboboxState[String]]]
  tags : @ui.Entity[@kit.ComboboxState[String]]
  footer : @ui.Entity[@kit.ComboboxState[String]]
  icons : @ui.Entity[@kit.ComboboxState[String]]
  disabled : @ui.Entity[@kit.ComboboxState[String]]
  many : @ui.Entity[@kit.ComboboxState[String]]
}

///|
pub struct ComboboxDemo {
  priv mut parts : ComboboxParts?
  /// 每个组合框最近发出的事件，显示在它下面
  priv last : Map[String, String]
}

///|
pub fn ComboboxDemo::new(_cx : @ui.Context[ComboboxDemo]) -> ComboboxDemo {
  { parts: None, last: {}, }
}

///|
fn make_combobox(
  cx : @ui.Context[ComboboxDemo],
  key : String,
  window : @ui.Window,
  items : @kit.SearchableListDelegate[String],
  selected~ : Array[@kit.IndexPath] = [],
  multiple~ : Bool = false,
  searchable~ : Bool = false,
  last~ : Map[String, String],
) -> @ui.Entity[@kit.ComboboxState[String]] {
  let entity = cx.new_entity(combo_cx => {
    @kit.ComboboxState::new(items, selected, window, combo_cx)
    .multiple(multiple)
    .searchable(searchable)
  })
  let describe = (values : Array[String]) => {
    if values.is_empty() {
      "（空）"
    } else {
      values.join("、")
    }
  }
  entity
  .read(cx.app())
  .events()
  .subscribe((event, _) => {
    last[key] = match event {
      Change(values) => "变化：\{describe(values)}"
      Confirm(values) => "确认：\{describe(values)}"
    }
  })
  |> ignore
  // 事件之后重画，下面的文字才会更新
  cx.observe(entity, (_, _, cx) => cx.notify()) |> ignore
  entity
}

///|
fn build_combobox_parts(
  cx : @ui.Context[ComboboxDemo],
  window : @ui.Window,
  last : Map[String, String],
) -> ComboboxParts {
  {
    single: make_combobox(
      cx,
      "single",
      window,
      cd_strings(cd_frameworks),
      selected=[cd_path(1)],
      last~,
    ),
    multiple: make_combobox(
      cx,
      "multiple",
      window,
      cd_strings(cd_frameworks),
      selected=[cd_path(0), cd_path(2)],
      multiple=true,
      searchable=true,
      last~,
    ),
    grouped: make_combobox(
      cx,
      "grouped",
      window,
      cd_groups().delegate(),
      multiple=true,
      searchable=true,
      last~,
    ),
    sizes: ["xs", "sm", "md", "lg"].map(key => {
      make_combobox(
        cx,
        key,
        window,
        cd_strings(cd_frameworks),
        selected=[cd_path(0), cd_path(1)],
        multiple=true,
        last~,
      )
    }),
    tags: make_combobox(
      cx,
      "tags",
      window,
      cd_strings(cd_frameworks),
      selected=[cd_path(0), cd_path(3), cd_path(5)],
      multiple=true,
      last~,
    ),
    footer: make_combobox(
      cx,
      "footer",
      window,
      cd_strings(cd_frameworks),
      selected=[cd_path(1)],
      multiple=true,
      last~,
    ),
    icons: make_combobox(
      cx,
      "icons",
      window,
      cd_strings(cd_frameworks),
      selected=[cd_path(2)],
      multiple=true,
      last~,
    ),
    disabled: make_combobox(
      cx,
      "disabled",
      window,
      cd_strings(cd_frameworks),
      selected=[cd_path(0), cd_path(1)],
      multiple=true,
      last~,
    ),
    many: make_combobox(
      cx,
      "many",
      window,
      cd_strings(Array::makei(10000, i => "第 \{i + 1} 项")),
      multiple=true,
      searchable=true,
      last~,
    ),
  }
}

///|
fn ComboboxDemo::readout(self : ComboboxDemo, key : String) -> String {
  match self.last.get(key) {
    Some(text) => text
    None => "还没有事件"
  }
}

///|
/// 触发框里的标签：每个选中的值一个小标签，放不下的折成“+N”。
fn cd_tags(context : @kit.ComboboxTriggerContext[String]) -> @ui.AnyElement {
  let theme = @kit.Theme::global()
  let selection = context.selection()
  if selection.is_empty() {
    return @ui.div()
      .text_color(theme.colors.muted_foreground)
      .child("选几个框架")
      .into_any()
  }
  let row = @kit.h_flex().gap(4.0)
  for i, entry in selection {
    if i >= 2 {
      row.child(@kit.Tag::new().secondary().child("+\{selection.length() - 2}"))
      |> ignore
      break
    }
    row.child(@kit.Tag::new().primary().child(entry.1.title)) |> ignore
  }
  row.into_any()
}

///|
impl @ui.Render for ComboboxDemo with fn render(self, window, cx) {
  let theme = @kit.Theme::global()
  let c = theme.colors
  let parts = match self.parts {
    Some(parts) => parts
    None => {
      let parts = build_combobox_parts(cx, window, self.last)
      self.parts = Some(parts)
      parts
    }
  }
  let sizes = ["XSmall", "Small", "Medium", "Large"]
  let size_values : Array[@kit.Size] = [XSmall, Small, Medium, Large]
  let size_keys = ["xs", "sm", "md", "lg"]
  let size_row = flow()
  for i in 0..<4 {
    size_row.child(
      cd_cell(
        sizes[i],
        200.0,
        @ui.component(
          @kit.Combobox::new(parts.sizes[i])
          .a11y_label(sizes[i])
          .with_size(size_values[i])
          .w(190.0),
        ),
        self.readout(size_keys[i]),
      ),
    )
    |> ignore
  }
  let basic = flow()
    .child(
      cd_cell(
        "单选：点一项替换并关闭",
        280.0,
        @ui.component(
          @kit.Combobox::new(parts.single)
          .a11y_label("框架")
          .w(270.0)
          .placeholder("选一个框架")
          .cleanable(true),
        ),
        self.readout("single"),
      ),
    )
    .child(
      cd_cell(
        "多选 + 搜索 + 清除 + 高亮",
        280.0,
        @ui.component(
          @kit.Combobox::new(parts.multiple)
          .a11y_label("多个框架")
          .w(270.0)
          .placeholder("选几个框架")
          .search_placeholder("搜索框架…")
          .highlight_matches(true)
          .cleanable(true),
        ),
        self.readout("multiple"),
      ),
    )
    .child(
      cd_cell(
        "分组多选",
        280.0,
        @ui.component(
          @kit.Combobox::new(parts.grouped)
          .a11y_label("技术栈")
          .w(270.0)
          .placeholder("选技术栈"),
        ),
        self.readout("grouped"),
      ),
    )
  let custom = flow()
    .child(
      cd_cell(
        "自定义触发框（标签）",
        280.0,
        @ui.component(
          @kit.Combobox::new(parts.tags)
          .a11y_label("框架标签")
          .w(270.0)
          .render_trigger((context, _, _) => cd_tags(context)),
        ),
        self.readout("tags"),
      ),
    )
    .child(
      cd_cell(
        "底部区域",
        280.0,
        @ui.component(
          @kit.Combobox::new(parts.footer)
          .a11y_label("带底部区域的框架")
          .w(270.0)
          .footer((_, app) => {
            let entity = parts.footer
            @kit.h_flex()
            .gap(4.0)
            .child(
              @kit.Button::new("all")
              .label("全选")
              .small()
              .ghost()
              .on_click((_, app) => {
                entity.update(app, (state, state_cx) => {
                  state.set_selected_indices(
                    Array::makei(cd_frameworks.length(), i => cd_path(i)),
                    state_cx,
                  )
                })
              }),
            )
            .child(
              @kit.Button::new("none")
              .label("清空")
              .small()
              .ghost()
              .on_click((_, app) => {
                entity.update(app, (state, state_cx) => {
                  state.clear_selection(state_cx)
                })
              }),
            )
            .child(
              @ui.div()
              .ml_auto()
              .text_size(@kit.rem(0.75))
              .text_color(c.muted_foreground)
              .child(
                "已选 \{entity.read(app).selected_values().length()} 项",
              ),
            )
            .into_any()
          }),
        ),
        self.readout("footer"),
      ),
    )
    .child(
      cd_cell(
        "自定义图标",
        280.0,
        @ui.component(
          @kit.Combobox::new(parts.icons)
          .a11y_label("自定义图标的框架")
          .w(270.0)
          .icon(Search)
          .check_icon(CircleCheck),
        ),
        self.readout("icons"),
      ),
    )
  let more = flow()
    .child(
      cd_cell(
        "禁用",
        280.0,
        @ui.component(
          @kit.Combobox::new(parts.disabled)
          .a11y_label("禁用的框架")
          .w(270.0)
          .disabled(true),
        ),
        "不能打开",
      ),
    )
    .child(
      cd_cell(
        "一万项（虚拟化）",
        280.0,
        @ui.component(
          @kit.Combobox::new(parts.many)
          .a11y_label("一万项里选几个")
          .w(270.0)
          .placeholder("一万项里选几个")
          .highlight_matches(true),
        ),
        self.readout("many"),
      ),
    )
  @kit.v_flex()
  .size_full()
  .p(20.0)
  .gap(16.0)
  .bg(c.background)
  .text_color(c.foreground)
  .text_size(@kit.rem(0.875))
  .child(
    cd_section(
      "单选、多选、分组", "多选时点一项切换，菜单保持打开，按 Esc、点外面或再点触发框关闭。",
    ).child(basic),
  )
  .child(cd_section("尺寸", "四档尺寸。").child(size_row))
  .child(
    cd_section("自定义", "自定义触发框、底部区域、图标。").child(
      custom,
    ),
  )
  .child(
    cd_section(
      "禁用和大数据", "禁用的不能打开；一万项只构建看得见的行。",
    ).child(more),
  )
  .into_any()
}

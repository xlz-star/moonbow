// 数据与输入组件的演示：树（单选、多选、懒加载、一万个节点）、表单（排版、校验、提交）、
// 命令面板（模糊搜索、分组、快捷键提示）。各控件的状态都存在这里，操作了就改，`notify` 重画。
// 键盘操作需要先 `@kit.setup(app)`。

///|
/// 演示页的逻辑宽度。
pub let data_demo_width : Float = 940.0

///|
pub let data_demo_height : Float = 1420.0

///|
/// 一块带标题的卡片。
fn da_section(title : String, description : String) -> @ui.Div {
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
/// 树放进的有边框的框。
fn da_frame(content : @ui.Div, width : Float, height : Float) -> @ui.Div {
  let theme = @kit.Theme::global()
  content
  .w(width)
  .h(height)
  .flex_none()
  .rounded(theme.radius)
  .border(1.0)
  .border_color(theme.colors.border)
  .overflow_hidden()
}

///|
fn da_files() -> Array[@kit.TreeItem] {
  [
    @kit.TreeItem::new("src", "src")
    .expanded(true)
    .child(
      @kit.TreeItem::new("src/ui", "ui")
      .expanded(true)
      .child(@kit.TreeItem::new("src/ui/div.mbt", "div.mbt"))
      .child(@kit.TreeItem::new("src/ui/text.mbt", "text.mbt")),
    )
    .child(
      @kit.TreeItem::new("src/kit", "kit")
      .child(@kit.TreeItem::new("src/kit/button.mbt", "button.mbt"))
      .child(@kit.TreeItem::new("src/kit/tree.mbt", "tree.mbt")),
    )
    .child(@kit.TreeItem::new("src/main.mbt", "main.mbt")),
    @kit.TreeItem::new("docs", "docs")
    .child(@kit.TreeItem::new("docs/guide.md", "guide.md"))
    .child(@kit.TreeItem::new("docs/draft.md", "draft.md").disabled(true)),
    @kit.TreeItem::new("moon.mod", "moon.mod").icon(Settings),
  ]
}

///|
/// 表单、命令面板要用窗口创建，第一次画的时候才建。
priv struct DataParts {
  form : @ui.Entity[@kit.FormState]
  name : @ui.Entity[@ui.TextInput]
  email : @ui.Entity[@ui.TextInput]
  age : @ui.Entity[@ui.TextInput]
  command : @ui.Entity[@kit.CommandState]
  subscriptions : Array[@ui.Subscription]
}

///|
pub struct DataDemo {
  files : @ui.Entity[@kit.TreeState]
  multi : @ui.Entity[@kit.TreeState]
  remote : @ui.Entity[@kit.TreeState]
  big : @ui.Entity[@kit.TreeState]
  subscriptions : Array[@ui.Subscription]
  priv mut parts : DataParts?
  /// 最近一次操作，显示在各卡片下面
  mut last : String
}

///|
pub fn DataDemo::new(cx : @ui.Context[DataDemo]) -> DataDemo {
  let files = cx.new_entity(tcx => {
    let state = @kit.TreeState::new(tcx)
    state.set_items(da_files(), tcx)
    state.set_selected_index(Some(1), tcx)
    state
  })
  let multi = cx.new_entity(tcx => {
    let state = @kit.TreeState::new(tcx, multiple=true)
    state.set_items(da_files(), tcx)
    state.set_selected_indices([1, 2], tcx)
    state
  })
  let remote = cx.new_entity(tcx => {
    let state = @kit.TreeState::new(tcx)
    state.set_items(
      [
        @kit.TreeItem::new("cloud", "云端的文件夹").folder(true),
        @kit.TreeItem::new("local", "本地的文件夹").child(
          @kit.TreeItem::new("local/a", "a.txt"),
        ),
        @kit.TreeItem::new("empty", "空文件夹").folder(true),
      ],
      tcx,
    )
    state
  })
  let big = cx.new_entity(tcx => {
    let state = @kit.TreeState::new(tcx, row_height=24.0)
    state.set_items(
      Array::makei(10000, i => @kit.TreeItem::new("n\{i}", "节点 \{i}")),
      tcx,
    )
    state
  })
  let subscriptions = [
    // 懒加载：展开没有子节点的文件夹时开始“加载”，半秒后给出子节点
    remote
    .read(cx.app())
    .events()
    .subscribe((event, app) => {
      match event {
        Expanded(id) =>
          match remote.read(app).index_of(id) {
            Some(ix) =>
              if remote.read(app).entry(ix).unwrap().item.children.is_empty() &&
                id == "cloud" {
                remote.update(app, (state, tcx) => {
                  state.set_loading(id, true, tcx)
                })
                cx.after(600.0, (_, cx) => {
                  remote.update(cx.app(), (state, tcx) => {
                    state.set_children(
                      id,
                      [
                        @kit.TreeItem::new("cloud/1", "report.pdf"),
                        @kit.TreeItem::new("cloud/2", "photos").folder(true),
                      ],
                      tcx,
                    )
                  })
                })
                |> ignore
              }
            None => ()
          }
        _ => ()
      }
    }),
  ]
  { files, multi, remote, big, subscriptions, parts: None, last: "", }
}

///|
fn DataDemo::ensure_parts(
  self : DataDemo,
  window : @ui.Window,
  cx : @ui.Context[DataDemo],
) -> DataParts {
  if self.parts is Some(parts) {
    return parts
  }
  let entity = cx.entity()
  let form = cx.new_entity(fcx => {
    @kit.FormState::new(fcx)
    .with_field("name", rules=[
      @kit.FormRule::required(),
      @kit.FormRule::min_length(2),
    ])
    .with_field("email", rules=[
      @kit.FormRule::required(),
      @kit.FormRule::email(),
    ])
    .with_field("age", rules=[
      @kit.FormRule::number(),
      @kit.FormRule::min_value(18.0, message="未满 18 岁"),
    ])
    .with_field("terms", value="false", rules=[
      @kit.FormRule::accepted(message="请先同意条款"),
    ])
  })
  let make = (name : String, placeholder : String) => {
    form.update(cx.app(), (state, fcx) => {
      state.new_input(name, window, fcx, placeholder~)
    })
  }
  let name = make("name", "你的名字")
  let email = make("email", "name@example.com")
  let age = make("age", "18 以上")
  let command = cx.new_entity(ccx => {
    @kit.CommandState::new(
      [
        Item(
          @kit.CommandItem::new("打开设置")
          .icon(Settings)
          .keywords(["preferences", "config"])
          .shortcut("cmd-,"),
        ),
        Group(
          @kit.CommandGroup::new()
          .label("文件")
          .item(
            @kit.CommandItem::new("新建文件")
            .icon(FileText)
            .shortcut("cmd-n"),
          )
          .item(
            @kit.CommandItem::new("打开文件夹")
            .icon(FolderOpen)
            .shortcut("cmd-o"),
          )
          .item(
            @kit.CommandItem::new("保存全部")
            .disabled(true)
            .shortcut("cmd-alt-s"),
          ),
        ),
        Separator,
        Group(
          @kit.CommandGroup::new()
          .label("视图")
          .item(@kit.CommandItem::new("显示侧边栏").checked(true))
          .item(
            @kit.CommandItem::new("切换终端")
            .icon(Terminal)
            .shortcut("ctrl-`"),
          )
          .item(
            @kit.CommandItem::new("命令面板")
            .icon(Command)
            .shortcut("cmd-shift-p"),
          ),
        ),
      ],
      window,
      ccx,
    )
  })
  let subscriptions = [
    form
    .read(cx.app())
    .events()
    .subscribe((event, app) => {
      entity.update(app, (this, dcx) => {
        match event {
          Submitted => this.last = "表单已提交"
          Invalid(names) => this.last = "没通过校验：\{names.join("、")}"
          Changed(_) => ()
        }
        dcx.notify()
      })
    }),
    command
    .read(cx.app())
    .events()
    .subscribe((event, app) => {
      entity.update(app, (this, dcx) => {
        match event {
          Confirmed(index) => this.last = "确认了命令 \{index}"
          Cancelled => this.last = "取消命令面板"
        }
        dcx.notify()
      })
    }),
  ]
  let parts = { form, name, email, age, command, subscriptions, }
  self.parts = Some(parts)
  parts
}

///|
fn DataDemo::trees(self : DataDemo) -> @ui.Div {
  let theme = @kit.Theme::global()
  let note = (text : String) => {
    @ui.div()
    .text_size(@kit.rem(0.75))
    .text_color(theme.colors.muted_foreground)
    .child(text)
  }
  let column = (title : String, tree : @ui.Div, text : String) => {
    @kit.v_flex().gap(6.0).child(note(title)).child(tree).child(note(text))
  }
  da_section(
    "树", "点文件夹展开、折叠；方向键移动、展开；多选：Cmd/Ctrl 点击增减、Shift 点击选范围、Shift+方向键扩选；一万个节点只构建看得见的行",
  ).child(
    flow()
    .child(
      column(
        "单选",
        da_frame(
          @ui.div().child(
            @kit.Tree::new(self.files).id("files").a11y_label("单选"),
          ),
          200.0,
          220.0,
        ),
        "禁用的节点点不动",
      ),
    )
    .child(
      column(
        "多选",
        da_frame(
          @ui.div().child(
            @kit.Tree::new(self.multi).id("multi").a11y_label("多选"),
          ),
          200.0,
          220.0,
        ),
        "已选 1、2 行",
      ),
    )
    .child(
      column(
        "懒加载",
        da_frame(
          @ui.div().child(
            @kit.Tree::new(self.remote).id("remote").a11y_label("懒加载"),
          ),
          200.0,
          220.0,
        ),
        "展开“云端”取子节点",
      ),
    )
    .child(
      column(
        "一万个节点",
        da_frame(
          @ui.div().child(
            @kit.Tree::new(self.big)
            .id("big")
            .a11y_label("一万个节点")
            .scroll_bounce(false),
          ),
          200.0,
          220.0,
        ),
        "滚到底看第 10000 个",
      ),
    ),
  )
}

///|
fn DataDemo::form_card(
  parts : DataParts,
  cx : @ui.Context[DataDemo],
) -> @ui.Div {
  let entity = cx.entity()
  let form = parts.form
  let state = form.read(cx.app())
  let field = (name : String, label : String, input : @ui.Entity[@ui.TextInput]) => {
    state.field(name).label(label).child(input)
  }
  let submit = (window : @ui.Window, app : @ui.App) => {
    form.update(app, (s, fcx) => ignore(s.submit(window, fcx)))
  }
  da_section(
    "表单", "标签在左边、必填星号、说明；输入时不报错，离开输入框后才显示；提交时全部校验，焦点回到第一个出错的输入框；焦点在表单里按回车也提交",
  ).child(
    @ui.div()
    .w_full()
    .max_w(560.0)
    .child(
      @kit.Form::horizontal()
      .state(form)
      .label_width(96.0)
      .child(field("name", "名字", parts.name).description("至少两个字"))
      .child(field("email", "邮箱", parts.email))
      .child(field("age", "年龄", parts.age))
      .child(
        state
        .field("terms")
        .label("条款")
        .child(
          @kit.Checkbox::new("terms")
          .label("我同意服务条款")
          .checked(state.value_bool("terms"))
          .on_click((next, _, app) => {
            form.update(app, (s, fcx) => {
              s.set_bool("terms", next, fcx)
              s.touch("terms", fcx)
            })
          }),
        ),
      )
      .footer(
        @kit.h_flex()
        .gap(8.0)
        .child(
          @kit.Button::new("form-reset")
          .label("重置")
          .on_click((_, app) => {
            form.update(app, (s, fcx) => s.reset(fcx))
            entity.update(app, (this, dcx) => {
              this.last = "表单已重置"
              dcx.notify()
            })
          }),
        )
        .child(
          @kit.Button::new("form-submit")
          .label("提交")
          .primary()
          .on_click(submit),
        ),
      ),
    ),
  )
}

///|
fn DataDemo::command_card(parts : DataParts) -> @ui.Div {
  da_section(
    "命令面板", "输入“sz”这样的缩写模糊匹配；上下方向键跳过禁用项；回车确认；Esc 先清空搜索词",
  ).child(
    @ui.div()
    .w_full()
    .max_w(520.0)
    .child(@kit.Command::new(parts.command).max_h(220.0)),
  )
}

///|
pub impl @ui.Render for DataDemo with fn render(self, window, cx) {
  let c = @kit.Theme::global().colors
  let parts = self.ensure_parts(window, cx)
  // 订阅要一直活着
  ignore(parts.subscriptions.length() + self.subscriptions.length())
  @kit.v_flex()
  .size_full()
  .gap(16.0)
  .p(20.0)
  .bg(c.background)
  .text_color(c.foreground)
  .child(self.trees())
  .child(DataDemo::form_card(parts, cx))
  .child(DataDemo::command_card(parts))
  .child(
    @ui.div()
    .text_size(@kit.rem(0.8125))
    .text_color(c.muted_foreground)
    .child(
      "最近一次操作：\{if self.last.is_empty() { "无" } else { self.last }}",
    ),
  )
  .into_any()
}

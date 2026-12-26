// 新线程用哪个 agent：项目“+”菜单里选，记成默认值（存在 state.json 里）；侧栏和
// 标题栏标出线程用的 agent。内置的 agent 见 `agents.mbt`。

///|
/// 新线程用的 agent；编号不在内置的 agent 里（state.json 是别的版本写的）时用不
/// 认识的 agent，开出的线程会说明原因。
fn Workspace::agent_spec(self : Workspace) -> AgentSpec {
  find_agent(self.agents, self.agent).unwrap_or(AgentSpec::unknown(self.agent))
}

///|
/// 选 `id` 作为新线程的默认 agent，存盘。不能用的 agent 选不了。
fn Workspace::choose_agent(
  self : Workspace,
  id : String,
  cx : @ui.Context[Workspace],
) -> Unit {
  guard find_agent(self.agents, id) is Some(spec) && spec.available() else {
    return
  }
  self.agent = id
  self.save(cx)
  cx.notify()
}

///|
/// 有不止一个能用的 agent：侧栏才给每个线程标上它用的 agent，只有一个时没有
/// 区别，不占地方。
fn Workspace::multi_agent(self : Workspace) -> Bool {
  self.agents.filter(agent => agent.available()).length() > 1
}

///|
/// 名字的第一个词（侧栏里地方小，“Claude Code”只写“Claude”）。
fn short_name(name : String) -> String {
  match name.find(" ") {
    Some(i) => name.clamped_view(end=i).to_owned()
    None => name
  }
}

///|
/// 侧栏线程行里的 agent 标记。
fn agent_label(name : String) -> @ui.Div {
  @ui.div()
  .flex_none()
  .px(5.0)
  .h(16.0)
  .flex_row()
  .items_center()
  .rounded(4.0)
  .bg(surface_hover)
  .text_size(10.0)
  .text_color(text_subtle)
  .child(short_name(name))
}

///|
/// 标题栏里线程用的 agent。
fn Workspace::agent_tag(self : Workspace, chat : Chat) -> @ui.Div {
  ignore(self)
  @ui.div()
  .id("top-agent")
  .flex_none()
  .flex_row()
  .items_center()
  .gap(4.0)
  .px(6.0)
  .h(22.0)
  .rounded(6.0)
  .bg(surface)
  .text_size(12.0)
  .text_color(text_muted)
  .child(glyph(Cpu).size(12.0))
  .child(chat.agent_spec.name)
}

///|
/// 新线程菜单里的一个 agent：当前选中的有对勾，没装的变灰并写明缺什么。
fn Workspace::agent_row(
  self : Workspace,
  spec : AgentSpec,
  cx : @ui.Context[Workspace],
) -> @ui.Div {
  let id = spec.id
  let available = spec.available()
  let mark = @ui.div().flex_none().w(14.0)
  if spec.id == self.agent {
    mark.child(@icons.icon(Check).size(14.0).text_color(accent).alt("已选"))
    |> ignore
  }
  let name = @ui.div()
    .line_height(18.0)
    .text_color(if available { text_primary } else { text_subtle })
    .child(spec.name)
  let label = @ui.div().flex_col().child(name)
  if !available {
    label.child(
      @ui.div()
      .text_size(11.0)
      .line_height(15.0)
      .text_color(text_subtle)
      .child("未安装：\{spec.missing.join("、")}"),
    )
    |> ignore
  }
  let row = @ui.div()
    .id("agent-\{id}")
    .flex_row()
    .items_center()
    .gap(10.0)
    .px(10.0)
    .py(5.0)
    .rounded(6.0)
    .child(mark)
    .child(label)
  if available {
    row
    .cursor_pointer()
    .hover(s => s.bg(surface_hover))
    .on_click(cx.listener((this, _, _, cx) => this.choose_agent(id, cx)))
    |> ignore
  }
  row
}

///|
/// 新线程菜单：开在项目目录里，或者开在新的 worktree 里（项目是 git 仓库时），
/// 下面选新线程用的 agent。
fn Workspace::thread_menu_card(
  self : Workspace,
  index : Int32,
  cx : @ui.Context[Workspace],
) -> @ui.Div {
  let item = (
    id : String,
    icon : @icons.IconName,
    label : String,
    detail : String,
    worktree : Bool,
  ) => {
    @ui.div()
    .id(id)
    .flex_row()
    .items_start()
    .gap(10.0)
    .px(10.0)
    .py(8.0)
    .rounded(6.0)
    .cursor_pointer()
    .hover(s => s.bg(surface_hover))
    .on_click(
      cx.listener((this, _, _, cx) => this.open_thread(index, worktree, cx)),
    )
    .child(
      @ui.div()
      .flex_none()
      .pt(2.0)
      .child(glyph(icon).size(14.0).text_color(text_muted)),
    )
    .child(
      @ui.div()
      .flex_col()
      .gap(2.0)
      .child(@ui.div().line_height(18.0).child(label))
      .child(
        @ui.div()
        .text_size(12.0)
        .line_height(16.0)
        .text_color(text_subtle)
        .child(detail),
      ),
    )
  }
  let card = menu_card()
    .w(240.0)
    .occlude()
    .on_mouse_down_out(
      cx.listener((this, _, window, cx) => {
        this.thread_menu = None
        cx.notify()
        window.stop_propagation()
      }),
    )
    .child(item("menu-local", Folder, "新线程", "在项目目录里", false))
  if self.projects[index].repo is Some(_) {
    card.child(
      item(
        "menu-worktree",
        GitBranch,
        "新线程（新 worktree）",
        "独立的分支和目录",
        true,
      ),
    )
    |> ignore
  }
  card.child(
    @ui.div()
    .px(10.0)
    .pt(8.0)
    .pb(2.0)
    .border_t(1.0)
    .border_color(border)
    .text_size(11.0)
    .text_color(text_subtle)
    .child("用哪个 agent"),
  )
  |> ignore
  for spec in self.agents {
    card.child(self.agent_row(spec, cx)) |> ignore
  }
  @ui.div().absolute().top(26.0).right(0.0).child(card)
}

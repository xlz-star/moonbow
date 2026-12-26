// 改动页顶部的 Git 卡片：分支和领先落后、未提交和相对主分支的改动量，下面是
// 提交、推送、PR 三个按钮，提交展开一个小表单，操作的进度和结果显示在最下面。

///|
/// 卡片里的文字按钮；不可用时变灰、不响应点击（调用方只给可用的按钮挂事件）。
fn card_button(
  id : String,
  icon : @icons.IconName,
  label : String,
  enabled : Bool,
  primary~ : Bool = false,
) -> @ui.Div {
  let button = @ui.div()
    .id(id)
    .flex_none()
    .flex_row()
    .items_center()
    .gap(5.0)
    .h(26.0)
    .px(10.0)
    .rounded(6.0)
    .text_size(12.0)
    .child(glyph(icon).size(13.0))
    .child(label)
  if !enabled {
    button.border(1.0).border_color(border).text_color(text_subtle)
  } else if primary {
    button
    .bg(accent)
    .text_color(on_accent)
    .cursor_pointer()
    .hover(s => s.bg(accent_hover))
  } else {
    button
    .border(1.0)
    .border_color(border_strong)
    .text_color(text_primary)
    .cursor_pointer()
    .hover(s => s.bg(surface_hover))
  }
}

///|
/// 一行“标签 文件数 增删行数”，`target` 是比较的对象（分支名），放在行尾。
fn change_row(
  label : String,
  stats : ChangeStats,
  target~ : String = "",
) -> @ui.Div {
  let row = @ui.div()
    .flex_none()
    .flex_row()
    .items_center()
    .gap(8.0)
    .text_size(12.0)
    .text_color(text_muted)
    .child(@ui.div().flex_none().w(76.0).text_color(text_subtle).child(label))
  if stats.files == 0 {
    row.child(
      @ui.div().flex_none().text_color(text_subtle).child("没有改动"),
    )
    |> ignore
  } else {
    row
    .child(@ui.div().flex_none().child("\{stats.files} 个文件"))
    .child(line_stats(stats.added, stats.removed))
    |> ignore
  }
  if !target.is_empty() {
    row
    .child(@ui.div().flex_1())
    .child(
      @ui.div().min_w(0.0).truncate().text_color(text_subtle).child(target),
    )
    |> ignore
  }
  row
}

///|
/// 分支那一行右边的领先落后：有上游时 `↑2 ↓1`，没有时说明还没推送。
fn sync_label(status : GitStatus) -> @ui.Div {
  let label = @ui.div().flex_none().flex_row().gap(6.0).text_size(12.0)
  if status.branch.is_empty() {
    return label
  }
  match status.upstream {
    None =>
      if status.push_remote() is Some(_) {
        label.child(@ui.div().text_color(text_subtle).child("未推送"))
      } else {
        label
      }
    Some(_) =>
      if status.ahead == 0 && status.behind == 0 {
        label.child(@ui.div().text_color(text_subtle).child("已同步"))
      } else {
        if status.ahead > 0 {
          label.child(@ui.div().text_color(success).child("↑\{status.ahead}"))
          |> ignore
        }
        if status.behind > 0 {
          label.child(
            @ui.div().text_color(warning).child("↓\{status.behind}"),
          )
          |> ignore
        }
        label
      }
  }
}

///|
/// 提交、推送、PR 的进度或结果。
fn Chat::git_note_row(self : Chat, entity : @ui.Entity[Chat]) -> @ui.Div? {
  let card = self.diff.git
  let row = @ui.div()
    .flex_none()
    .flex_row()
    .items_start()
    .gap(6.0)
    .text_size(12.0)
    .line_height(18.0)
  if card.busy is Some(text) {
    return Some(
      row
      .text_color(text_muted)
      .child(glyph(LoaderCircle).size(13.0))
      .child(@ui.div().flex_1().min_w(0.0).child(text)),
    )
  }
  match card.note {
    Some(Done(text)) =>
      Some(
        row
        .id("git-note")
        .cursor_pointer()
        .text_color(success)
        .child(glyph(CircleCheck).size(13.0))
        .child(@ui.div().flex_1().min_w(0.0).child(text))
        .on_click((_, _, app) => {
          entity.update(app, (c, cx) => {
            c.set_git_note(None)
            cx.notify()
          })
        }),
      )
    Some(Problem(text)) =>
      Some(
        row
        .id("git-note")
        .cursor_pointer()
        .text_color(danger)
        .child(glyph(OctagonX).size(13.0))
        .child(@ui.div().flex_1().min_w(0.0).child(text))
        .on_click((_, _, app) => {
          entity.update(app, (c, cx) => {
            c.set_git_note(None)
            cx.notify()
          })
        }),
      )
    None => None
  }
}

///|
/// 提交表单：提交信息输入框、提交按钮，agent 有 `/commit` 时再加“让 agent 提交”。
fn Chat::commit_form(self : Chat, entity : @ui.Entity[Chat]) -> @ui.Div {
  let card = self.diff.git
  let idle = card.busy is None
  let can_commit = idle && self.has_uncommitted() && card.commit_ready
  let boxed = @ui.div()
    .flex_none()
    .px(8.0)
    .py(4.0)
    .min_h(48.0)
    .rounded(6.0)
    .border(1.0)
    .border_color(border_strong)
    .bg(surface)
    .text_size(12.0)
    .line_height(18.0)
    .text_color(text_primary)
  if card.commit_input is Some(input) {
    boxed.child(input) |> ignore
  }
  let commit = card_button(
    "git-commit-submit",
    GitCommitHorizontal,
    "提交",
    can_commit,
    primary=true,
  )
  if can_commit {
    commit.on_click((_, _, app) => {
      entity.update(app, (c, cx) => c.commit_changes(cx))
    })
    |> ignore
  }
  let buttons = @ui.div()
    .flex_none()
    .flex_row()
    .items_center()
    .gap(6.0)
    .child(commit)
  if self.has_commit_command() {
    let ask = card_button("git-commit-agent", Bot, "让 agent 提交", idle)
    if idle {
      ask.on_click((_, _, app) => {
        entity.update(app, (c, cx) => c.ask_agent_to_commit(cx))
      })
      |> ignore
    }
    buttons.child(ask) |> ignore
  }
  buttons
  .child(@ui.div().flex_1())
  .child(
    @ui.div()
    .flex_none()
    .text_size(11.0)
    .text_color(text_subtle)
    .child("\{command_enter_label}提交 · Esc 收起"),
  )
  |> ignore
  @ui.div().flex_none().flex_col().gap(6.0).child(boxed).child(buttons)
}

///|
/// 改动页顶部的 Git 卡片；不是仓库时没有。
fn Chat::git_card(self : Chat, entity : @ui.Entity[Chat]) -> @ui.Div? {
  guard self.repo is Repo(info) else { return None }
  let card = self.diff.git
  let page = @ui.div()
    .flex_none()
    .flex_col()
    .gap(8.0)
    .px(12.0)
    .py(8.0)
    .border_b(1.0)
    .border_color(border)
  let toggle = (_ : @ui.ClickEvent, _ : @ui.Window, app : @ui.App) => {
    entity.update(app, (c, cx) => {
      c.diff.git.open = !c.diff.git.open
      cx.notify()
    })
  }
  let header = @ui.div()
    .id("git-card-toggle")
    .flex_row()
    .items_center()
    .gap(6.0)
    .h(24.0)
    .cursor_pointer()
    .on_click(toggle)
    .child(
      glyph(if card.open { ChevronDown } else { ChevronRight })
      .size(13.0)
      .text_color(text_subtle),
    )
    .child(glyph(GitBranch).size(14.0).text_color(text_muted))
  guard card.status is Some(status) else {
    let text = match card.error {
      Some(error) => "读取 git 状态失败：\{error}"
      None => "正在读取 git 状态…"
    }
    return Some(
      page.child(
        header.child(
          @ui.div()
          .flex_1()
          .min_w(0.0)
          .truncate()
          .text_size(12.0)
          .text_color(if card.error is Some(_) { warning } else { text_subtle })
          .child(text),
        ),
      ),
    )
  }
  let branch = if status.branch.is_empty() {
    "（HEAD 不在任何分支上）"
  } else {
    status.branch
  }
  page.child(
    header
    .child(
      @ui.div()
      .min_w(0.0)
      .truncate()
      .text_size(13.0)
      .font_weight(600)
      .text_color(text_primary)
      .child(branch),
    )
    .child(sync_label(status))
    .child(@ui.div().flex_1()),
  )
  |> ignore
  guard card.open else { return Some(page) }
  page.child(change_row("未提交", status.uncommitted)) |> ignore
  if status.main is Some(main) {
    page.child(change_row("相对主分支", main.stats, target=main.name))
    |> ignore
  }
  // 按钮：提交、推送、PR
  let idle = card.busy is None
  let commit = card_button(
    "git-commit",
    GitCommitHorizontal,
    "提交",
    card.form_open || self.has_uncommitted(),
  )
  if card.form_open || self.has_uncommitted() {
    commit.on_click((_, window, app) => {
      entity.update(app, (c, cx) => c.toggle_commit_form(window, cx))
    })
    |> ignore
  }
  let buttons = @ui.div()
    .flex_none()
    .flex_row()
    .items_center()
    .gap(6.0)
    .child(commit)
  // 没有远程时也能点：点了提示怎么添加
  let can_push = idle && !status.branch.is_empty() && !status.pushed()
  let push = card_button("git-push", Upload, "推送", can_push)
  if can_push {
    push.on_click((_, _, app) => {
      entity.update(app, (c, cx) => c.push_branch(cx))
    })
    |> ignore
  }
  buttons.child(push) |> ignore
  if !status.branch.is_empty() &&
    status.push_remote() is Some(_) &&
    !status.on_main() {
    let (icon, label, enabled) = match card.pr {
      PrFound(_, number, state) =>
        (
          @icons.ExternalLink,
          match state {
            "MERGED" => "PR #\{number}（已合并）"
            "CLOSED" => "PR #\{number}（已关闭）"
            _ => "查看 PR #\{number}"
          },
          idle,
        )
      PrChecking | PrUnknown => (@icons.GitPullRequest, "PR…", false)
      PrNone | PrError | GhMissing | GhLoggedOut =>
        (@icons.GitPullRequest, "创建 PR", idle)
    }
    let pr = card_button("git-pr", icon, label, enabled)
    if enabled {
      pr.on_click((_, _, app) => entity.update(app, (c, cx) => c.pr_action(cx)))
      |> ignore
    }
    buttons.child(pr) |> ignore
  }
  page.child(buttons) |> ignore
  if card.form_open {
    page.child(self.commit_form(entity)) |> ignore
  }
  if self.git_note_row(entity) is Some(row) {
    page.child(row) |> ignore
  }
  ignore(info)
  Some(page)
}

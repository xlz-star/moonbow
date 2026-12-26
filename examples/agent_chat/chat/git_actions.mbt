// Git 卡片上的操作：提交（`git add -A` + `git commit`）、推送（`git push -u`）、
// 看 PR 和创建 PR（`gh`）。提交走线程的 git 队列；推送和 `gh` 可能要等网络，
// 不占队列（队列里还有每轮的快照），直接在仓库根目录运行。同一时刻只做一件事，
// 做的过程显示在卡片里，结果和失败时输出的最后几行留在卡片底部。

///|
/// 卡片底部的一条说明。
priv enum GitNote {
  Done(String)
  Problem(String)
}

///|
/// 当前分支的 PR 状态（`gh pr view`）。
priv enum PrState {
  /// 还没查过
  PrUnknown
  PrChecking
  /// 查过了，没有 PR
  PrNone
  /// 链接、编号、状态（`OPEN`、`MERGED`、`CLOSED`）
  PrFound(String, Int32, String)
  /// 没装 `gh`
  GhMissing
  /// `gh` 没有登录
  GhLoggedOut
  /// `gh pr view` 失败了，原因不是上面几种（网络等）：当作没有 PR，点“创建 PR”
  /// 时会再试一次并显示错误
  PrError
}

///|
/// 改动页顶部 Git 卡片的状态。
priv struct GitCard {
  mut status : GitStatus?
  /// 读 git 状态失败的说明
  mut error : String?
  mut loading : Bool
  /// 取的过程中又要求刷新：取完再取一次
  mut stale : Bool
  /// 卡片展开（收起时只剩分支那一行）
  mut open : Bool
  /// 提交表单展开
  mut form_open : Bool
  /// 提交信息输入框，第一次展开表单时才建
  mut commit_input : @ui.Entity[@ui.TextInput]?
  /// 提交信息输入框里有字（提交按钮能不能点）
  mut commit_ready : Bool
  /// 正在做的操作
  mut busy : String?
  mut note : GitNote?
  mut pr : PrState
  /// `pr` 是哪个分支的
  mut pr_branch : String?
}

///|
fn GitCard::new() -> GitCard {
  {
    status: None,
    error: None,
    loading: false,
    stale: false,
    open: true,
    form_open: false,
    commit_input: None,
    commit_ready: false,
    busy: None,
    note: None,
    pr: PrUnknown,
    pr_branch: None,
  }
}

///|
/// 提交脚本：`sh -c 脚本 sh <提交信息>`。输出提交的缩写对象名。
let commit_script : String =
  #|set -e
  #|git add -A
  #|git commit -q -m "$1"
  #|git rev-parse --short HEAD

///|
/// 推送脚本：`sh -c 脚本 sh <远程>`。不能等用户输入：缺凭据时直接失败。
let push_script : String =
  #|export GIT_TERMINAL_PROMPT=0
  #|export GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh} -o BatchMode=yes"
  #|exec git push -u "$1" HEAD

///|
/// `gh` 脚本：`sh -c 脚本 sh <gh 的参数>`。从图形界面启动时 PATH 里没有
/// Homebrew 的目录，补上。
let gh_script : String =
  #|export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
  #|export GH_PROMPT_DISABLED=1 GH_NO_UPDATE_NOTIFIER=1
  #|exec gh "$@"

///|
/// 标准错误（没有时用标准输出）的最后 `count` 行非空行。
fn CommandResult::tail(self : CommandResult, count : Int32) -> String {
  let keep = (lines : Array[String]) => {
    lines.filter(line => !line.trim().is_empty())
  }
  let errors = keep(self.err)
  let lines = if errors.is_empty() { keep(self.out) } else { errors }
  if lines.is_empty() {
    return "退出状态 \{self.code}"
  }
  let shown = lines[lines.length().max(count) - count:].to_owned()
  shown.map(line => line.trim_end().to_owned()).join("\n")
}

///|
/// `gh pr view --json url,state,number` 的结果。
fn parse_pr_view(result : CommandResult) -> PrState {
  if result.code == 0 {
    let json = @json.parse(result.out.join("\n")) catch { _ => return PrError }
    return match (get_string(json, "url"), get_number(json, "number")) {
      (Some(url), Some(number)) =>
        PrFound(url, number.to_int(), get_string(json, "state").unwrap_or(""))
      _ => PrError
    }
  }
  let message = result.tail(4)
  if result.code == 127 {
    GhMissing
  } else if result.code == 4 || message.contains("gh auth login") {
    GhLoggedOut
  } else if message.contains("no pull requests found") {
    PrNone
  } else {
    PrError
  }
}

///|
/// `gh pr create` 的输出里的 PR 链接：最后一行以 `http` 开头的。
fn pr_url_from_output(lines : ArrayView[String]) -> String? {
  for i = lines.length() - 1; i >= 0; i = i - 1 {
    let line = lines[i].trim()
    if line.has_prefix("https://") || line.has_prefix("http://") {
      return Some(line.to_owned())
    }
  }
  None
}

///|
/// PR 链接末尾的编号（`https://github.com/a/b/pull/12`）。
fn pr_number_from_url(url : String) -> Int32? {
  match url.rev_find("/") {
    Some(i) => parse_count(url.clamped_view(start=i + 1))
    None => None
  }
}

///|
fn Chat::set_git_note(self : Chat, note : GitNote?) -> Unit {
  self.diff.git.note = note
}

///|
/// 一次操作结束后：卡片和改动都重新读。
fn Chat::after_git_change(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  self.refresh_git_status(cx)
  self.refresh_diff(cx)
}

///|
/// 手动刷新：改动、Git 卡片和 PR 状态都重新读。
fn Chat::refresh_panel(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  self.diff.git.pr_branch = None
  self.refresh_diff(cx)
  self.refresh_git_status(cx)
}

// ---- 提交 ----

///|
/// 提交信息输入框，第一次用时建。
fn Chat::commit_input(
  self : Chat,
  cx : @ui.Context[Chat],
) -> @ui.Entity[@ui.TextInput] {
  match self.diff.git.commit_input {
    Some(input) => input
    None => {
      let input = cx.new_entity(cx => {
        @ui.TextInput::new(
          cx,
          placeholder="提交信息（Shift+回车换行，\{command_enter_label}提交）",
          style=bare_input_style(),
          multiline=true,
          max_lines=6,
        )
      })
      input.update(cx.app(), (input, cx) => {
        input.set_key_context("CommitInput", cx)
      })
      // 文字变了，提交按钮能不能点也跟着变
      cx.observe(input, (this, input, cx) => {
        this.diff.git.commit_ready = !input
          .read(cx.app())
          .text()
          .trim()
          .is_empty()
        cx.notify()
      })
      |> ignore
      self.diff.git.commit_input = Some(input)
      input
    }
  }
}

///|
/// 展开或收起提交表单；展开时光标放进输入框。
fn Chat::toggle_commit_form(
  self : Chat,
  window : @ui.Window,
  cx : @ui.Context[Chat],
) -> Unit {
  let card = self.diff.git
  card.form_open = !card.form_open
  card.note = None
  if card.form_open {
    self.commit_input(cx).read(cx.app()).focus_handle().focus(window)
  }
  cx.notify()
}

///|
/// 提交信息，去掉首尾空白。
fn Chat::commit_message(self : Chat, app : @ui.App) -> String {
  match self.diff.git.commit_input {
    Some(input) => input.read(app).text().trim().to_owned()
    None => ""
  }
}

///|
/// 有可以提交的改动。
fn Chat::has_uncommitted(self : Chat) -> Bool {
  match self.diff.git.status {
    Some(status) => status.uncommitted.files > 0
    None => false
  }
}

///|
/// 提交：`git add -A` 之后 `git commit -m`，在仓库（或 worktree）的根目录里，
/// 走线程的 git 队列。没有改动、没写提交信息或者正在做别的事时什么也不做。
fn Chat::commit_changes(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  let card = self.diff.git
  guard card.busy is None && self.repo is Repo(_) && self.has_uncommitted() else {
    return
  }
  let message = self.commit_message(cx.app())
  guard !message.is_empty() else { return }
  card.busy = Some("提交中…")
  card.note = None
  cx.notify()
  self.git_command(
    "/bin/sh",
    ["-c", commit_script, "sh", message],
    (this, result, cx) => {
      let card = this.diff.git
      card.busy = None
      if result.code == 0 {
        card.note = Some(Done("已提交 \{result.out.last().unwrap_or("")}"))
        card.form_open = false
        if card.commit_input is Some(input) {
          input.update(cx.app(), (input, cx) => input.set_text("", cx))
        }
        this.after_git_change(cx)
      } else {
        card.note = Some(Problem(result.tail(4)))
      }
      cx.notify()
    },
    cx,
  )
}

///|
/// 让 agent 提交：agent 有 `/commit` 命令时发出这条提示（omp 的 `/commit` 只提交
/// 这个 agent 和它的子 agent 做的改动）。
fn Chat::ask_agent_to_commit(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  guard self.has_commit_command() else { return }
  if self.submit_text("/commit", cx) {
    self.diff.git.form_open = false
    self.diff.git.note = Some(Done("已让 agent 提交"))
  } else {
    self.diff.git.note = Some(Problem("agent 还没有就绪，稍后再试"))
  }
  cx.notify()
}

///|
fn Chat::has_commit_command(self : Chat) -> Bool {
  self.commands.any(command => command.name == "commit")
}

///|
/// 发出一条没有附件的提示，见 `Chat::submit`。
fn Chat::submit_text(
  self : Chat,
  text : String,
  cx : @ui.Context[Chat],
) -> Bool {
  self.submit({ text, attachments: [], }, cx)
}

// ---- 推送 ----

///|
/// 一次推送：在 `root` 里把 `branch` 推到 `remote`。
priv struct Push {
  root : String
  remote : String
  branch : String
}

///|
/// 推送当前分支。
fn Chat::push_branch(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  guard self.start_push(cx) is Some(push) else { return }
  cx.spawn((this, app) => push.run(this, app) |> ignore) |> ignore
}

///|
/// 准备推送当前分支，远程是 `origin`（没有就取第一个）；推不了时在卡片上写明原因。
fn Chat::start_push(self : Chat, cx : @ui.Context[Chat]) -> Push? {
  let card = self.diff.git
  guard card.busy is None &&
    self.repo is Repo(info) &&
    card.status is Some(status) else {
    return None
  }
  if status.branch.is_empty() {
    card.note = Some(Problem("HEAD 不在任何分支上，没法推送"))
    cx.notify()
    return None
  }
  guard status.push_remote() is Some(remote) else {
    card.note = Some(
      Problem(
        "这个仓库没有配置远程，先添加：git remote add origin <地址>",
      ),
    )
    cx.notify()
    return None
  }
  card.busy = Some("推送到 \{remote}…")
  card.note = None
  cx.notify()
  Some({ root: info.root, remote, branch: status.branch, })
}

///|
/// `git push -u <远程> HEAD`，结果写在卡片上，返回有没有推成功。
async fn Push::run(
  self : Push,
  chat : @ui.WeakEntity[Chat],
  app : @ui.App,
) -> Bool noraise {
  let result = run_command(
    app,
    "/bin/sh",
    ["-c", push_script, "sh", self.remote],
    self.root,
  )
  chat.update(app, (chat, cx) => {
    let card = chat.diff.git
    card.busy = None
    if result.code == 0 {
      card.note = Some(Done("已推送到 \{self.remote}/\{self.branch}"))
      // 推送之后 PR 的情况可能变了
      card.pr_branch = None
      chat.after_git_change(cx)
    } else {
      card.note = Some(Problem(result.tail(4)))
    }
    cx.notify()
  })
  result.code == 0
}

// ---- PR ----

///|
/// 当前分支就是主分支：不用开 PR。
fn GitStatus::on_main(self : GitStatus) -> Bool {
  match detect_main_branch(self.origin_head, self.refs) {
    Some(main) => is_same_branch(main, self.branch, self.remotes)
    None => false
  }
}

///|
/// 有远程、分支不是主分支、还没查过这个分支的 PR 时，查一次。
fn Chat::check_pr_if_needed(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  let card = self.diff.git
  guard self.diff.visible && card.status is Some(status) else { return }
  guard !status.branch.is_empty() &&
    status.push_remote() is Some(_) &&
    !status.on_main() &&
    card.pr_branch != Some(status.branch) else {
    return
  }
  self.check_pr(cx)
}

///|
/// `gh pr view`：当前分支有没有 PR。
fn Chat::check_pr(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  let card = self.diff.git
  guard self.repo is Repo(info) && card.status is Some(status) else { return }
  let branch = status.branch
  card.pr_branch = Some(branch)
  card.pr = PrChecking
  cx.spawn((this, app) => {
    let result = run_command(
      app,
      "/bin/sh",
      ["-c", gh_script, "sh", "pr", "view", "--json", "url,state,number"],
      info.root,
    )
    this.update(app, (this, cx) => {
      let card = this.diff.git
      // 等的时候换了分支，或者刚创建好 PR：这份结果作废
      if card.pr_branch == Some(branch) && card.pr is PrChecking {
        card.pr = parse_pr_view(result)
        cx.notify()
      }
    })
  })
  |> ignore
}

///|
/// 用系统浏览器打开链接，环境变量 `AGENT_CHAT_OPEN` 可以换成别的
/// 程序（其它桌面环境，或者验收时记录链接的脚本）。
fn open_url(url : String) -> Unit {
  guard url.has_prefix("https://") || url.has_prefix("http://") else { return }
  match @env.get_env_var("AGENT_CHAT_OPEN") {
    Some(program) =>
      (@process.spawn(program, [url]) catch { _ => return }) |> ignore
    None => @process.open(url)
  }
}

///|
/// 卡片上的 PR 按钮：有 PR 就在浏览器里打开，没有就创建。
fn Chat::pr_action(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  let card = self.diff.git
  guard card.busy is None else { return }
  match card.pr {
    PrFound(url, _, _) => open_url(url)
    GhMissing => {
      card.note = Some(
        Problem(
          "没有找到 gh，创建 PR 需要 GitHub CLI：brew install gh",
        ),
      )
      cx.notify()
    }
    GhLoggedOut => {
      card.note = Some(
        Problem("gh 还没有登录，先在终端里运行 gh auth login"),
      )
      cx.notify()
    }
    PrChecking => ()
    _ => self.create_pr(cx)
  }
}

///|
/// 创建 PR：`gh pr create --fill`，成功后打开链接。分支还没推送时先推送。
fn Chat::create_pr(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  let card = self.diff.git
  guard card.busy is None &&
    card.status is Some(status) &&
    self.repo is Repo(info) else {
    return
  }
  let push = if status.pushed() {
    None
  } else {
    guard self.start_push(cx) is Some(push) else { return }
    Some(push)
  }
  cx.spawn((this, app) => {
    if push is Some(push) && !push.run(this, app) {
      return
    }
    this.update(app, (this, cx) => {
      this.diff.git.busy = Some("创建 PR…")
      this.diff.git.note = None
      cx.notify()
    })
    let result = run_command(
      app,
      "/bin/sh",
      ["-c", gh_script, "sh", "pr", "create", "--fill"],
      info.root,
    )
    this.update(app, (this, cx) => {
      let card = this.diff.git
      card.busy = None
      if result.code == 0 && pr_url_from_output(result.out[:]) is Some(url) {
        let number = pr_number_from_url(url).unwrap_or(0)
        card.pr = PrFound(url, number, "OPEN")
        card.note = Some(Done("已创建 PR #\{number}"))
        open_url(url)
      } else if result.code == 127 {
        card.pr = GhMissing
        card.note = Some(
          Problem(
            "没有找到 gh，创建 PR 需要 GitHub CLI：brew install gh",
          ),
        )
      } else if result.code == 4 || result.tail(4).contains("gh auth login") {
        card.pr = GhLoggedOut
        card.note = Some(
          Problem("gh 还没有登录，先在终端里运行 gh auth login"),
        )
      } else {
        card.note = Some(Problem(result.tail(4)))
      }
      cx.notify()
    })
  })
  |> ignore
}

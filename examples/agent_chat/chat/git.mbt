// 线程和 git 打交道的部分（与 T3 Code 的做法相同）：
//
// - 新线程可以开在独立的 worktree 里：`git worktree add -b agent-chat/<编号>`，
//   放在 `~/.agent-chat/worktrees/<项目>/<编号>`，起点是项目当前的 HEAD
// - 每轮开始前、结束后把工作区快照成 tree：用线程自己的临时 index
//   （`~/.agent-chat/indexes/<编号>`）`git add -A` 再 `git write-tree`，包含未
//   跟踪的文件、遵守 `.gitignore`，不碰仓库自己的 index，也不写 ref。临时 index
//   留着各文件的 stat 信息，之后的快照只重新读改过的文件
// - 本轮改动是两次快照的比较；未提交的改动是 HEAD 和当前快照的比较；分支改动
//   是 worktree 的起点和当前快照的比较
//
// 同一个线程的 git 命令排队依次执行：快照共用一个临时 index。

///|
/// 应用自己的数据目录：`~/.agent-chat`；设了 `AGENT_CHAT_DATA` 时用它（验收时
/// 用真实 agent 的登录，又不碰用户的线程）。
fn data_dir() -> String {
  match @env.get_env_var("AGENT_CHAT_DATA") {
    Some(dir) if dir != "" => @host.slashes(dir)
    _ => {
      let home = match @env.get_env_var("HOME") {
        Some(home) => home
        None => @env.get_env_var("USERPROFILE").unwrap_or("/tmp")
      }
      "\{@host.slashes(home)}/.agent-chat"
    }
  }
}

///|
let thread_counter : Ref[Int32] = Ref(0)

///|
/// 线程编号：毫秒时间戳的 36 进制加一个序号，用在分支名、目录名里。
fn new_thread_id() -> String {
  let digits = "0123456789abcdefghijklmnopqrstuvwxyz"
  let mut n = @env.now()
  let out = StringBuilder()
  let chars = []
  while n > 0 {
    chars.push(digits[(n % 36).to_int()].to_int().unsafe_to_char())
    n = n / 36
  }
  for i = chars.length() - 1; i >= 0; i = i - 1 {
    out.write_char(chars[i])
  }
  thread_counter.val += 1
  "\{out}\{thread_counter.val}"
}

///|
/// 一次命令的结果：退出状态，标准输出和标准错误的各行；输出太多时只留前面的
/// 部分，`truncated` 为真。
priv struct CommandResult {
  code : Int32
  out : Array[String]
  err : Array[String]
  truncated : Bool
}

///|
/// 标准错误里的说明，没有时用退出状态。
fn CommandResult::message(self : CommandResult) -> String {
  let lines = self.err.filter(line => !line.trim().is_empty())
  if lines.is_empty() {
    "退出状态 \{self.code}"
  } else {
    lines.join("\n")
  }
}

///|
/// 在 `cwd` 里运行命令，等它结束。输出超过 `max_lines` 行时停止收集并结束子进程；启动失败时
/// 状态是 -1，原因在标准错误里。等它的任务取消后命令照常跑完：提交、推送不能停在一半。
async fn run_command(
  app : @ui.App,
  program : String,
  args : Array[String],
  cwd : String,
  max_lines~ : Int32 = 200000,
) -> CommandResult noraise {
  // Windows 的 Git 脚本由 Git for Windows 的 sh 运行，不经 cmd.exe 拼接参数。
  let program = if @host.WINDOWS && program == "/bin/sh" {
    let git_sh = @env.get_env_var("ProgramFiles").unwrap_or("C:/Program Files") +
      "/Git/bin/sh.exe"
    if @fs.path_exists(git_sh) {
      git_sh
    } else {
      "sh.exe"
    }
  } else {
    program
  }
  let child = @process.spawn(program, args, cwd~) catch {
    @process.ProcessError(message) =>
      return { code: -1, out: [], err: [message], truncated: false, }
  }
  child.close_stdin()
  let out = []
  let err = []
  let mut truncated = false
  app.wait_callback(done => {
    // 标准错误先登记：两个流同时结束，同一轮投递里它的消息先送到
    app.listen(child.stderr(), (bytes, _) => {
      if err.length() < 200 {
        err.push(@utf8.decode_lossy(bytes))
      }
    })
    app.listen(
      child.stdout(),
      (bytes, _) => {
        if out.length() < max_lines {
          out.push(@utf8.decode_lossy(bytes))
        } else if !truncated {
          truncated = true
          child.kill()
        }
      },
      on_finished=(code, _) => done({ code, out, err, truncated, }),
    )
    () => ()
  })
}

///|
/// 线程的工作目录是不是 git 仓库。
priv enum Repo {
  /// 还在查（或者 worktree 还在建）
  Checking
  NotRepo
  Repo(GitInfo)
}

///|
priv struct GitInfo {
  /// 仓库（或 worktree）的根目录
  root : String
  /// 快照用的临时 index
  index : String
  /// 线程自己的 worktree；开在项目目录里的线程是 `None`
  worktree : Worktree?
}

///|
priv struct Worktree {
  branch : String
  /// 建 worktree 时项目 HEAD 所在的 commit：分支改动和它比
  base : String
}

///|
/// 一轮的快照和改动。
priv struct TurnGit {
  /// 发出提示前、回复结束后的快照（tree 的对象名）
  mut before : String?
  mut after : String?
  /// 两次快照之间的改动，算完之前是 `None`
  mut files : Array[DiffFile]?
  /// 快照或 diff 失败了，算不出这一轮的改动
  mut failed : Bool
}

///|
fn TurnGit::new() -> TurnGit {
  { before: None, after: None, files: None, failed: false, }
}

///|
/// 这一轮的改动还在算（结束后的快照和 diff 排着队）。
fn TurnGit::pending(self : TurnGit) -> Bool {
  self.before is Some(_) && self.files is None && !self.failed
}

///|
/// 统一的 git 参数：路径不转义非 ASCII 字符，diff 的路径相对仓库根目录。
let git_config : Array[String] = [
  "-c", "core.quotePath=false", "-c", "core.splitIndex=false", "-c", "diff.relative=false",
]

///|
/// `git diff` 的参数：不用外部 diff 和 textconv，检测改名，前缀固定。
let diff_args : Array[String] = [
  "diff", "--no-color", "--no-ext-diff", "--no-textconv", "-M", "--src-prefix=a/",
  "--dst-prefix=b/",
]

///|
/// 快照脚本的前半：`sh -c 脚本 sh <临时 index> ...`。临时 index 不存在时从 HEAD
/// 建，`git add -A` 之后 `$tree` 是工作区快照的 tree。
let snapshot_setup : String =
  #|set -e
  #|export GIT_INDEX_FILE="$1"
  #|g() { git -c core.quotePath=false -c core.splitIndex=false -c diff.relative=false "$@"; }
  #|if [ ! -f "$GIT_INDEX_FILE" ]; then
  #|  mkdir -p "$(dirname "$GIT_INDEX_FILE")"
  #|  g read-tree HEAD 2>/dev/null || g read-tree --empty
  #|fi
  #|g add -A
  #|tree=$(g write-tree)

///|
/// 快照脚本的后半：输出 tree，给了比较的起点时再输出起点（对象名）和 diff。
let snapshot_tail : String =
  #|echo "$tree"
  #|case "$2" in
  #|  "") exit 0 ;;
  #|  head) from=$(g rev-parse -q --verify 'HEAD^{tree}' || g hash-object -t tree /dev/null) ;;
  #|  *) from="$2" ;;
  #|esac
  #|echo "$from"
  #|g diff --no-color --no-ext-diff --no-textconv -M --src-prefix=a/ --dst-prefix=b/ "$from" "$tree"

///|
/// 快照脚本：`sh -c 脚本 sh <临时 index> [比较的起点]`。先输出快照的 tree；给了
/// 起点时接着输出起点的对象名（起点是 `head` 时取 HEAD 的 tree，还没有提交时取
/// 空树）和起点与快照之间的 diff。
let snapshot_script : String = snapshot_setup + "\n" + snapshot_tail

///|
/// 建 worktree：`sh -c 脚本 sh <项目目录> <worktree 目录> <分支>`。输出起点
/// commit 和项目目录在仓库里的相对位置（`git rev-parse --show-prefix`）。
let worktree_script : String =
  #|set -e
  #|cd "$1"
  #|base=$(git rev-parse --verify -q HEAD) || { echo "仓库还没有提交，不能建 worktree" >&2; exit 1; }
  #|prefix=$(git rev-parse --show-prefix)
  #|mkdir -p "$(dirname "$2")"
  #|git worktree add -q -b "$3" "$2" "$base" >&2
  #|echo "$base"
  #|echo "$prefix"

///|
/// 新 worktree 的目录和分支名。
fn worktree_location(project : String, id : String) -> (String, String) {
  ("\{data_dir()}/worktrees/\{basename(project)}/\{id}", "agent-chat/\{id}")
}

///|
/// 排一个 git 任务，前面的都做完才轮到它：快照、提交、删 worktree 共用仓库，不能同时做。
fn Chat::git_queue(self : Chat, job : GitJob, cx : @ui.Context[Chat]) -> Unit {
  self.git_jobs.push(job)
  guard !self.git_busy else { return }
  self.git_busy = true
  cx.spawn((this, app) => {
    while this.upgrade() is Some(chat) {
      let next = chat.update(app, (chat, _) => {
        if chat.git_jobs.is_empty() {
          chat.git_busy = false
          None
        } else {
          Some(chat.git_jobs.remove(0))
        }
      })
      guard next is Some(job) else { break }
      (job.0)(this, app)
    }
  })
  |> ignore
}

///|
/// git 队列里的一个任务。改聊天的状态用弱句柄的 `update`，线程已经删掉时什么也不做。
priv struct GitJob(async (@ui.WeakEntity[Chat], @ui.App) -> Unit noraise)

///|
/// 排一个命令：在仓库根目录（还不知道时在工作目录）运行，结束后回调。
fn Chat::git_command(
  self : Chat,
  program : String,
  args : Array[String],
  on_done : (Chat, CommandResult, @ui.Context[Chat]) -> Unit,
  cx : @ui.Context[Chat],
) -> Unit {
  self.git_queue(
    GitJob((this, app) => {
      guard this.upgrade() is Some(chat) else { return }
      let cwd = match chat.read(app).repo {
        Repo(info) => info.root
        _ => chat.read(app).cwd
      }
      let result = run_command(app, program, args, cwd)
      this.update(app, (this, cx) => on_done(this, result, cx))
    }),
    cx,
  )
}

///|
/// 查工作目录是不是 git 仓库；是的话先拍一次快照，把临时 index 建好。
fn Chat::detect_repo(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  self.git_command(
    "git",
    ["rev-parse", "--show-toplevel"],
    (this, result, cx) => {
      if result.code == 0 && result.out.length() > 0 {
        this.repo = Repo({
          root: result.out[0],
          index: "\{data_dir()}/indexes/\{this.thread_id}",
          worktree: None,
        })
        this.snapshot((_, _, _) => (), cx)
        this.ensure_diff(cx)
        this.refresh_git_status(cx)
      } else {
        this.repo = NotRepo
      }
      cx.notify()
    },
    cx,
  )
}

///|
/// 在新 worktree 里开线程：建好后切到 worktree 里的对应目录，再启动 agent。
fn Chat::create_worktree(
  self : Chat,
  project : String,
  cx : @ui.Context[Chat],
) -> Unit {
  let (dir, branch) = worktree_location(project, self.thread_id)
  self.git_command(
    "/bin/sh",
    ["-c", worktree_script, "sh", project, dir, branch],
    (this, result, cx) => {
      if result.code != 0 || result.out.is_empty() {
        this.repo = NotRepo
        this.fail("创建 worktree 失败：\{result.message()}")
        cx.notify()
        return
      }
      let prefix = if result.out.length() > 1 {
        result.out[1].trim_end(chars="/").to_owned()
      } else {
        ""
      }
      this.cwd = if prefix.is_empty() { dir } else { "\{dir}/\{prefix}" }
      this.repo = Repo({
        root: dir,
        index: "\{data_dir()}/indexes/\{this.thread_id}",
        worktree: Some({ branch, base: result.out[0], }),
      })
      this.phase = Starting
      this.start_agent(cx)
      this.snapshot((_, _, _) => (), cx)
      this.ensure_diff(cx)
      this.refresh_git_status(cx)
      cx.notify()
    },
    cx,
  )
}

///|
/// 排一次快照，回调拿到 tree 的对象名；不是仓库或者失败时是 `None`。
fn Chat::snapshot(
  self : Chat,
  on_done : (Chat, String?, @ui.Context[Chat]) -> Unit,
  cx : @ui.Context[Chat],
) -> Unit {
  self.git_queue(
    GitJob((this, app) => {
      guard this.upgrade() is Some(chat) else { return }
      let tree = if chat.read(app).repo is Repo(info) {
        let result = run_command(
          app,
          "/bin/sh",
          ["-c", snapshot_script, "sh", info.index],
          info.root,
        )
        if result.code == 0 {
          result.out.get(0)
        } else {
          None
        }
      } else {
        None
      }
      this.update(app, (this, cx) => on_done(this, tree, cx))
    }),
    cx,
  )
}

///|
/// 一轮结束：拍结束后的快照，算出这一轮的改动。
fn Chat::finish_turn_git(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  let turn = self.turn_git.length() - 1
  guard turn >= 0 && !(self.repo is NotRepo) else { return }
  self.snapshot(
    (this, tree, cx) => {
      let git = this.turn_git[turn]
      git.after = tree
      match (git.before, tree) {
        (Some(before), Some(after)) =>
          this.diff_snapshots(turn, before, after, cx)
        _ => git.failed = true
      }
      // 未提交、分支改动也变了；看这一轮的话等上面算好
      if !(this.diff.source is Turn) {
        this.refresh_diff(cx)
      }
      this.refresh_git_status(cx)
      cx.emit(this.events, Changed)
      cx.notify()
    },
    cx,
  )
}

///|
/// 排一次 diff，算出第 `turn` 轮两次快照之间的改动。
fn Chat::diff_snapshots(
  self : Chat,
  turn : Int32,
  before : String,
  after : String,
  cx : @ui.Context[Chat],
) -> Unit {
  if before == after {
    self.turn_git[turn].files = Some([])
    return
  }
  self.git_command(
    "git",
    [..git_config, ..diff_args, before, after],
    (this, result, cx) => {
      let git = this.turn_git[turn]
      if result.code == 0 {
        git.files = Some(with_revs(parse_diff(result.out[:]), before, after))
        this.ensure_sources(cx)
      } else {
        git.failed = true
      }
      cx.notify()
    },
    cx,
  )
}

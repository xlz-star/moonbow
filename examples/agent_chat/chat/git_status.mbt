// 改动页顶部 Git 卡片的数据：当前分支、相对上游的领先和落后、未提交的改动量、
// 相对主分支的改动量。一次拿全，在线程的 git 队列里跑（和快照共用临时 index）：
//
// - 第一步：分支、上游、领先落后、远程、主分支的候选，加上工作区快照和它相对
//   HEAD 的 `--numstat`
// - 第二步（认出主分支后）：主分支和 HEAD 的 merge-base，以及它到快照的
//   `--numstat`；“相对主分支”的 diff 也是从这个 merge-base 比到当前快照

///|
/// 一组改动的合计。
priv struct ChangeStats {
  files : Int32
  added : Int32
  removed : Int32
}

///|
let no_changes : ChangeStats = { files: 0, added: 0, removed: 0, }

///|
/// 主分支和它的改动量。
priv struct MainBranch {
  /// 引用名，比如 `origin/main`、`main`
  name : String
  /// 和 HEAD 的 merge-base（commit 的对象名）
  merge_base : String
  /// merge-base 到当前工作区快照的改动量，包括未提交的
  stats : ChangeStats
}

///|
priv struct GitStatus {
  /// 当前分支；HEAD 不在任何分支上时是空串
  branch : String
  /// 上游分支（`origin/feature`）
  upstream : String?
  ahead : Int32
  behind : Int32
  remotes : Array[String]
  /// `refs/remotes/origin/HEAD` 指向的分支
  origin_head : String?
  /// 存在的主分支候选
  refs : Array[String]
  /// 当前工作区快照的 tree
  tree : String
  /// 工作区相对 HEAD 的改动量，包括未跟踪的文件
  uncommitted : ChangeStats
  mut main : MainBranch?
}

///|
/// 第一步脚本的后半。
let status_tail : String =
  #|echo "branch $(g symbolic-ref -q --short HEAD 2>/dev/null || true)"
  #|up=$(g rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null || true)
  #|if [ -n "$up" ]; then
  #|  echo "upstream $up"
  #|  echo "counts $(g rev-list --left-right --count 'HEAD...@{u}' 2>/dev/null || true)"
  #|fi
  #|for r in $(g remote 2>/dev/null); do echo "remote $r"; done
  #|oh=$(g symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null || true)
  #|if [ -n "$oh" ] && g rev-parse -q --verify "$oh^{commit}" >/dev/null 2>&1; then echo "origin-head $oh"; fi
  #|for b in main master origin/main origin/master; do
  #|  if g rev-parse -q --verify "refs/heads/$b^{commit}" >/dev/null 2>&1 || g rev-parse -q --verify "refs/remotes/$b^{commit}" >/dev/null 2>&1; then echo "ref $b"; fi
  #|done
  #|echo "tree $tree"
  #|from=$(g rev-parse -q --verify 'HEAD^{tree}' || g hash-object -t tree /dev/null)
  #|echo "---numstat"
  #|g diff --numstat -M "$from" "$tree"

///|
/// 第一步的脚本：`sh -c 脚本 sh <临时 index>`。每行 `键 值`，最后是 `---numstat`
/// 和工作区相对 HEAD 的 `git diff --numstat`。
let status_script : String = snapshot_setup + "\n" + status_tail

///|
/// 第二步的脚本：`sh -c 脚本 sh <主分支> <快照的 tree>`。输出 merge-base 和它到
/// 快照的 `--numstat`；没有共同祖先时失败。
let main_stats_script : String =
  #|set -e
  #|g() { git -c core.quotePath=false -c core.splitIndex=false -c diff.relative=false "$@"; }
  #|base=$(g merge-base HEAD "$1")
  #|echo "base $base"
  #|echo "---numstat"
  #|g diff --numstat -M "$base" "$2"

///|
/// 没有符号位、纯数字的计数。
fn parse_count(text : StringView) -> Int32? {
  guard !text.is_empty() else { return None }
  let mut value = 0
  for c in text {
    guard c >= '0' && c <= '9' else { return None }
    value = value * 10 + (c.to_int() - '0'.to_int())
  }
  Some(value)
}

///|
/// `git diff --numstat` 的输出：每行 `增加<TAB>删除<TAB>路径`，二进制文件的
/// 两个数是 `-`（只算文件数）。
fn parse_numstat(lines : ArrayView[String]) -> ChangeStats {
  let mut files = 0
  let mut added = 0
  let mut removed = 0
  for line in lines {
    let parts = line.split("\t").to_array()
    guard parts.length() >= 3 else { continue }
    files += 1
    added += parse_count(parts[0]).unwrap_or(0)
    removed += parse_count(parts[1]).unwrap_or(0)
  }
  { files, added, removed, }
}

///|
/// `git rev-list --left-right --count HEAD...@{u}` 的输出 `领先<TAB>落后`。
fn parse_ahead_behind(text : StringView) -> (Int32, Int32)? {
  let fields : Array[String] = []
  let mut word = ""
  for c in text {
    if c == ' ' || c == '\t' {
      if !word.is_empty() {
        fields.push(word)
        word = ""
      }
    } else {
      word += c.to_string()
    }
  }
  if !word.is_empty() {
    fields.push(word)
  }
  guard fields.length() == 2 else { return None }
  match (parse_count(fields[0]), parse_count(fields[1])) {
    (Some(ahead), Some(behind)) => Some((ahead, behind))
    _ => None
  }
}

///|
/// 认主分支：`origin/HEAD` 指的分支优先；没有时按 main、master、origin/main、
/// origin/master 的顺序取存在的第一个。认不出来是 `None`。
fn detect_main_branch(origin_head : String?, refs : Array[String]) -> String? {
  if origin_head is Some(head) && !head.is_empty() {
    return Some(head)
  }
  for name in ["main", "master", "origin/main", "origin/master"] {
    if refs.contains(name) {
      return Some(name)
    }
  }
  None
}

///|
/// `main` 就是 `branch` 本身（本地的或者某个远程上的同名分支）。
fn is_same_branch(
  main : String,
  branch : String,
  remotes : Array[String],
) -> Bool {
  !branch.is_empty() &&
  (main == branch || remotes.any(r => main == "\{r}/\{branch}"))
}

///|
/// 解析第一步脚本的输出；输出里没有 tree 时解析失败。
fn parse_status(lines : ArrayView[String]) -> GitStatus? {
  let mut branch = ""
  let mut upstream = None
  let mut ahead = 0
  let mut behind = 0
  let remotes = []
  let mut origin_head = None
  let refs = []
  let mut tree = ""
  let mut uncommitted = no_changes
  for i, line in lines {
    if line == "---numstat" {
      uncommitted = parse_numstat(lines[i + 1:])
      break
    }
    let (key, value) = match line.find(" ") {
      Some(at) =>
        (
          line.clamped_view(end=at).to_owned(),
          line.clamped_view(start=at + 1).trim().to_owned(),
        )
      None => (line, "")
    }
    match key {
      "branch" => branch = value
      "upstream" => upstream = if value.is_empty() { None } else { Some(value) }
      "counts" =>
        if parse_ahead_behind(value) is Some((a, b)) {
          ahead = a
          behind = b
        }
      "remote" => remotes.push(value)
      "origin-head" => origin_head = Some(value)
      "ref" => refs.push(value)
      "tree" => tree = value
      _ => ()
    }
  }
  guard !tree.is_empty() else { return None }
  Some({
    branch,
    upstream,
    ahead,
    behind,
    remotes,
    origin_head,
    refs,
    tree,
    uncommitted,
    main: None,
  })
}

///|
/// 解析第二步脚本的输出：（merge-base，改动量）。
fn parse_main_stats(lines : ArrayView[String]) -> (String, ChangeStats)? {
  guard lines.length() > 0 && lines[0].has_prefix("base ") else { return None }
  let base = lines[0].clamped_view(start=5).trim().to_owned()
  guard !base.is_empty() else { return None }
  let stats = if lines.length() > 2 && lines[1] == "---numstat" {
    parse_numstat(lines[2:])
  } else {
    no_changes
  }
  Some((base, stats))
}

///|
/// 推送的目标远程：有 `origin` 用它，否则用第一个；没有远程是 `None`。
fn GitStatus::push_remote(self : GitStatus) -> String? {
  if self.remotes.contains("origin") {
    Some("origin")
  } else {
    self.remotes.get(0)
  }
}

///|
/// 当前分支已经推送、没有领先的提交。
fn GitStatus::pushed(self : GitStatus) -> Bool {
  self.upstream is Some(_) && self.ahead == 0
}

///|
/// 刷新 Git 卡片的数据。只在改动页显示着的时候取；取的过程中又要求刷新就取完
/// 再取一次。
fn Chat::refresh_git_status(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  guard self.diff.visible && self.repo is Repo(_) else { return }
  let card = self.diff.git
  if card.loading {
    card.stale = true
    return
  }
  card.loading = true
  self.git_queue(
    GitJob((this, app) => {
      guard this.upgrade() is Some(chat) else { return }
      guard chat.read(app).repo is Repo(info) else {
        this.update(app, (this, _) => this.diff.git.loading = false)
        return
      }
      let result = run_command(
        app,
        "/bin/sh",
        ["-c", status_script, "sh", info.index],
        info.root,
      )
      let status = if result.code == 0 {
        parse_status(result.out[:])
      } else {
        None
      }
      guard status is Some(status) else {
        this.update(app, (this, cx) => {
          this.finish_git_status(None, Some(result.tail(3)), cx)
        })
        return
      }
      // 不在主分支上时，再算相对主分支的改动
      let main = detect_main_branch(status.origin_head, status.refs)
      if main is Some(main) &&
        !is_same_branch(main, status.branch, status.remotes) {
        let result = run_command(
          app,
          "/bin/sh",
          ["-c", main_stats_script, "sh", main, status.tree],
          info.root,
        )
        if result.code == 0 &&
          parse_main_stats(result.out[:]) is Some((merge_base, stats)) {
          status.main = Some({ name: main, merge_base, stats, })
        }
      }
      this.update(app, (this, cx) => {
        this.finish_git_status(Some(status), None, cx)
      })
    }),
    cx,
  )
}

///|
fn Chat::finish_git_status(
  self : Chat,
  status : GitStatus?,
  error : String?,
  cx : @ui.Context[Chat],
) -> Unit {
  let card = self.diff.git
  let old_base = match card.status {
    Some({ main: Some(main), .. }) => Some(main.merge_base)
    _ => None
  }
  card.status = status
  card.error = error
  card.loading = false
  if card.stale {
    card.stale = false
    self.refresh_git_status(cx)
  }
  // 看“相对主分支”时，merge-base 变了（主分支前进了）就重新取
  let new_base = match status {
    Some({ main: Some(main), .. }) => Some(main.merge_base)
    _ => None
  }
  if self.diff.source is MainBranch && old_base != new_base {
    self.refresh_diff(cx)
  }
  self.check_pr_if_needed(cx)
  cx.notify()
}

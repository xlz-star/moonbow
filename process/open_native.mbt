///|
/// 用系统默认的程序打开网址、邮件地址或文件。`target` 作为独立的参数交给系统的
/// 打开命令（见 `@host.opener`），不经过 shell。打不开时静默忽略。
pub fn open(target : String) -> Unit {
  (spawn(@host.opener(), [target]) catch { _ => return }) |> ignore
}

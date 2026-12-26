///|
/// 在 Android 上打开组件库展示页，验收系统外观、语言和布局方向的切换也用它。
fn main {
  // 工作端也从这里启动，执行到 serve 就开始等请求，不往下走
  if @worker.serve(@kit_gallery.register_workers) {
    return
  }
  @android.run(@ui.App::new(), @kit_gallery.mount_gallery)
}

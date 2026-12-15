///|
// Node 随框架的构建环境提供。原生 CLI 携带工具源码，不依赖当前目录有 CLI 仓库。
async fn watch_project(
  platform : String,
  entry : String,
  script : String,
  custom : String?,
  env : Map[String, String],
) -> Int32 {
  let tools = @fs.tmpdir(prefix="moonbow-watch")
  defer @fs.rmdir(tools, recursive=true)
  for
    (name, source) in [
      ("session", session_js),
      ("compiler", compiler_js),
      ("render", render_js),
      ("runtime", runtime_js),
      ("transport", transport_js),
    ] {
    @fs.write_file("\{tools}/\{name}.cjs", source)
  }
  let driver = if custom is Some(_) || script.is_empty() {
    script
  } else {
    @fs.realpath(script)
  }
  env["MOONBOW_CLI"] = @env.args()[0]
  @process.run(
    "node",
    ["\{tools}/session.cjs", platform, entry, driver],
    extra_env=env,
    stdin=@stdio.stdin,
  )
}

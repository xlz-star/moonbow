# 生命周期和状态恢复

`Window::is_active` 只说明一个窗口有没有键盘焦点。应用整体在不在前台、会不会马上被系统结束，用 `App::lifecycle`；应用在后台被系统回收以后回到原来的页面和草稿，用 `App::restorable`。用链接打开应用见[链接](links.md)。

## 生命周期

```moonbit
app.observe_lifecycle((state, app) => {
  match state {
    Active => player.resume()
    Inactive => player.pause()
    Background => prefs.flush(_ => ())
    Terminating => ()
  }
})
|> ignore
```

`App::lifecycle()` 返回现在的状态，`App::observe_lifecycle` 在变化时通知，在实体里用 `Context::observe_lifecycle`，实体释放时自动取消。

| 状态 | 含义 | iOS | Android | 鸿蒙 | macOS、Windows、Linux | Web |
|---|---|---|---|---|---|---|
| `Active` | 在前台，可以操作 | 应用激活 | 界面在前台并有窗口焦点 | 窗口获得焦点 | 有窗口拿着键盘焦点 | 页面可见并有焦点 |
| `Inactive` | 看得见，不能操作 | 来电、控制中心、切换器 | 系统弹窗、通知栏、分屏里的另一个应用 | 窗口失去焦点 | 焦点在别的应用 | 页面可见，焦点在别处 |
| `Background` | 看不见 | 进入后台 | 界面停止 | 退到后台 | 全部窗口最小化，macOS 上还包括隐藏应用 | 标签页切走、浏览器最小化 |
| `Terminating` | 正常退出，马上结束 | 系统通知应用终止 | 用户退出界面 | 界面销毁 | 退出，或关掉最后一个窗口 | 离开或关闭页面 |

- 每个状态通知一次，不重复，也不跳过中间的：从 `Active` 到 `Background` 先收到 `Inactive`，回来时也一样。
- 启动后、到前台之前是 `Inactive`。
- 移动端在后台被系统直接结束时没有任何通知，`Terminating` 也不会来。要保存的东西在 `Background` 里处理完，不要等到 `Terminating`。
- 移动端进入 `Background` 以后没有帧和定时器，`App::spawn` 的任务也停住，回到前台再继续。
- Android 上退出界面后进程可能还在，用户再打开时应用从 `Terminating` 回到 `Active`，实体都还是原来的。
- Android 上应用自己的另一个全屏 Activity 盖住 Moonbow 界面时也算 `Background`。

## 状态恢复

手机内存紧张时，系统会结束后台的应用，但在最近任务里仍留着它。用户再点开时，应用从头启动，看起来却应当和离开时一样。登记要保留的值，框架在退到后台时取最新的交给系统，重新启动时在 `init` 之前放回来。

现成的接入，在持有它们的实体的构造函数里各调用一次：

```moonbit
///|
#derive(Eq, ToJson, FromJson)
enum Route {
  Home
  Note(String)
}

///|
fn Shell::new(cx : @ui.Context[Shell]) -> Shell {
  let nav = @kit.Navigation::new("main")
  let list = @ui.ScrollHandle::new()
  list.restorable("home/list", cx)
  { nav, list, stack: nav.restorable(cx).unwrap_or([Home]) }
}

///|
fn editor(app : @ui.App, id : String) -> @ui.Entity[@ui.TextInput] {
  app.new_entity(cx => {
    let input = @ui.TextInput::new(cx, multiline=true)
    input.restorable("note/\{id}/text", cx)
    input
  })
}
```

| 方法 | 恢复什么 |
|---|---|
| `Navigation::restorable(cx)` | 路由栈，返回恢复的栈，没有时是 `None`。键是 `navigation/` 加 `Navigation` 的编号 |
| `ScrollHandle::restorable(key, cx)` | 横向、纵向的滚动位置 |
| `ListState::restorable(key, cx)` | 看着的那一项和里面的位置；停在末尾的聊天列表仍停在末尾 |
| `GridState::restorable(key, cx)` | 最上面的那一行，列数变了也对得上 |
| `TextInput::restorable(key, cx)` | 文字和选区。密码框和一次性验证码框不保存，调用没有效果 |

内容晚一点才加载出来时，滚动位置会等：5 秒之内内容够长了就滚过去，期间用户滚过或应用自己指定了位置就不再动。

其他的值自己登记，内容是 JSON：

```moonbit
let tab = match cx.app().take_restored("home/tab") {
  Some(Number(n, ..)) => n.to_int()
  _ => 0
}
cx.restorable("home/tab", home => Some(Json::number(home.tab.to_double())))
|> ignore
```

- `take_restored` 从 `init` 开始可用，在 `main` 里调用 `run` 之前还没有。每个值只能取一次。一直没有取走的值（例如还没打开的页面）下次退到后台时原样再保存。
- 键在整个应用里唯一。同一种页面会同时有几份时，把编号写进键里。同一个键再次登记，换掉旧的。
- 损坏的、版本不认识的内容当作没有。取回的值仍要检查：应用可能升级过，值的含义变了。
- 全部内容加起来最多 65536 个 UTF-16 码元（约 6 万字）。超出时打印警告，去掉最大的几项，其余照常保存。大段内容存进文件，这里只放编号。
- 内容由系统按普通应用数据保存，没有加密。密码、令牌用 [`moonbow_secure_storage`](storage.md)。

### 什么时候会恢复

| | 系统回收后再打开 | 用户主动结束 | 其他 |
|---|---|---|---|
| iOS | 恢复 | 在切换器里划掉后不恢复 | 应用更新后仍恢复 |
| Android | 恢复 | 从最近任务划掉、按返回退出后不恢复 | 重启手机后不恢复 |
| 鸿蒙 | 从最近任务打开时恢复 | 从最近任务划掉后不恢复 | 系统保存 7 天；点桌面图标启动、重启设备后不恢复；PC 和二合一设备没有这个机制；需要 API 14 |
| 桌面、Web | 没有这个机制 | | `take_restored` 总是 `None`，登记没有效果 |

桌面和 Web 上，以及需要跨越主动退出的内容（草稿、上次打开的文档），用 [`prefs`](storage.md#键值存储-prefs) 自己存，在 `Background` 和 `Terminating` 时写盘。

## 测试

```moonbit
@testing.run(t => {
  let view = t.mount(Shell::new)
  t.set_lifecycle(Background)
  t.set_lifecycle(Active)
  // 退到后台、被系统结束、再从头启动，之后用返回的 Tester
  let t = t.restart()
  let view = t.mount(Shell::new)
})
```

`Tester::save_state` 返回交给系统的文字，`Tester::new(saved_state=...)` 用它启动，适合测试旧版本留下的内容。

在设备上：Android 打开开发者选项里的“不保留活动”只会重建界面，进程还在，看不出效果；应用退到后台后执行 `adb shell am kill <包名>`，再从最近任务打开。iOS 退到后台后在 Xcode 里停止运行，再点图标打开。鸿蒙退到后台后用 `hdc shell` 结束进程，再从最近任务打开。

## 已有工程迁移

`mb build` 会更新框架自己的宿主文件。应用自己维护的文件要改下面几处，没有改时应用照常运行，只是收不到链接、不能恢复状态，日志里有一行说明。生命周期不用改。

**Android**：不用改。自己复制了 `GPUIActivity.java` 的工程，把它和 `libmoonbow.so` 一起更新。子类覆写 `onSaveInstanceState`、`onStart`、`onStop`、`onNewIntent` 时要调用 `super`。

**iOS**：`ios/Runner/AppDelegate.swift` 的 `SceneDelegate`：

```swift
func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
           options connectionOptions: UIScene.ConnectionOptions) {
    let engine = GPUIEngine.shared
    // 换掉原来的 engine.plugins.open(connectionOptions.urlContexts)，要在 makeViewController 之前
    engine.connect(session, connectionOptions)
    // 其余不变
}

func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
    GPUIEngine.shared.open(contexts)
}

func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
    GPUIEngine.shared.open(userActivity)
}

func stateRestorationActivity(for scene: UIScene) -> NSUserActivity? {
    GPUIEngine.shared.stateRestorationActivity
}
```

应用自己也要保存场景状态时，往返回的 `NSUserActivity` 的 `userInfo` 里加。

**鸿蒙**：`ohos/entry/src/main/ets/entryability/EntryAbility.ets`：

```ts
import { GPUIAbility } from '../gpui/GPUIAbility'

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    GPUIPlugins.attach(this.context)
    GPUIAbility.create(this.context, want)
  }

  onNewWant(want: Want): void {
    if (!GPUIPlugins.newWant(want)) GPUIAbility.newWant(want)
  }

  onSaveState(reason: AbilityConstant.StateType, params: Record<string, Object>): AbilityConstant.OnSaveResult {
    return GPUIAbility.saveState(params)
  }
```

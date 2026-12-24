# 异步任务

多步的异步流程（请求、解析、再请求、更新界面）可以写成一个 `async fn`，不用一层层嵌套回调。任务都在主线程上执行，等待时不占线程，界面照常响应。原生和网页都能用；`http` 包只有原生平台有，网页上用 `wait_callback` 包装自己的请求函数。

## 启动任务

在视图里用 `Context::spawn`，任务跟着这个实体，实体释放后自动取消：

```moonbit nocheck
///|
fn Articles::load(self : Articles, cx : @ui.Context[Articles]) -> Unit {
  let client = self.client
  cx.spawn((this, app) => {
    let index = client.fetch(@http.Request::new("https://example.com/index"))
    let ids = parse_index(index.body)
    let titles = app.wait_all(ids.map(id => () => load_title(client, id)))
    this.update(app, (page, cx) => {
      page.titles = titles
      cx.notify()
    })
  })
  |> ignore
}
```

- `this` 是本实体的弱句柄。`this.update` 在实体的更新里执行回调，实体已经释放时什么也不做；要返回值时先用 `this.upgrade()` 取回实体。
- 和界面无关的任务用 `App::spawn`，任务体的参数只有 `app`。
- 两者都可以传 `window~`，窗口关闭后任务也取消。只传实体时，关窗口不会取消任务，除非你在 `Window::on_closed` 里释放实体。
- 调用别的 `async fn` 直接写函数调用，不需要 `await`；出错照常 `raise`、`catch`。
- 在 `new_entity` 的回调里启动任务时，编译器还不知道实体的类型，给参数标上：`app.new_entity((cx : @ui.Context[Page]) => ...)`。

任务体不会在 `spawn` 里执行，而是在主循环的下一轮、画下一帧之前开始，所以在实体的更新里启动是安全的。之后每次恢复都在主线程的一次 `App::update` 里，改状态、`notify` 的效果和普通回调一样。

## 能等的操作

| 操作 | 说明 |
|---|---|
| `app.sleep(ms)` | 定时，按 `App::now` 的时钟。为 0 时让出一轮主循环 |
| `app.run_background(job)` | 在后台线程执行 `@background.Job`，返回完成的任务，再取结果，例如 `@image.take` |
| `pool.run(name, input)` | 在后台执行自己的 MoonBit 代码，失败时抛出 `@worker.WorkerError`，见[后台执行 MoonBit 代码](worker.md) |
| `client.fetch(request)` | HTTP 请求，失败时抛出 `@http.HttpError`；非 2xx 也是响应，不是错误 |
| `task.wait()` | 等另一个任务，返回它的结果 |
| `app.wait_callback(start)` | 任意回调式接口，见下一节 |
| `app.with_timeout(ms, body)` | 到时限取消 `body`，抛出 `TaskError::Timeout` |
| `app.wait_all(bodies)` | 同时执行，按原来的顺序返回全部结果；一个出错就取消其余的并抛出 |
| `app.wait_any(bodies)` | 同时执行，取最先结束的（结果或错误），取消其余的 |

后三个会等被取消的部分清理完才返回。`wait_all` 的各项结果类型相同；类型不同时分别 `spawn` 再依次 `wait`。

这些操作只能在 `App::spawn`、`Context::spawn` 启动的任务里用。不要在任务里用 `moonbitlang/core/async`（`@async.sleep`、`@async.protect_from_cancel`、`@async.with_task_group` 等）：它们属于另一套事件循环，在这里调用会中止进程。

## 和回调混用

原来的回调接口（`App::after`、`App::spawn_background`、`Client::send` 等）照常使用，两种写法可以混在一起。在普通回调里启动任务直接调用 `spawn`；在任务里等一个回调式接口用 `wait_callback`：

```moonbit nocheck
///|
async fn pick_contact(app : @ui.App, contacts : Contacts) -> Contact {
  app
  .wait_callback(done => {
    let request = contacts.pick(result => done(result))
    () => request.cancel()
  })
  .unwrap_or_error()
}
```

`start` 立即调用，返回取消函数。`done` 只有第一次有效，在主线程的任何时候调用都可以，包括在 `start` 里直接调用。取消函数只在结果还没到、任务被取消时调用一次，这时可能正处在别的实体的更新里，不要在里面更新实体。

## 取消

`Task::cancel` 取消任务：

- 正在等的定时器、后台任务、请求立即中止，任务在当前的等待处结束。`with_timeout`、`wait_all`、`wait_any` 里面的部分一起取消。
- 已经登记的 `defer`、`errdefer` 会执行，时机是当前最外层更新结束时；不在更新里调用 `cancel` 时，返回之前就执行完了。
- 取消不是错误，`catch` 接不住，不会触发错误处理函数。
- 还没开始的任务不再开始；已经结束的取消不了；重复取消没有副作用。`Task::status` 在取消之后立即是 `Canceled`。
- 两次等待之间的代码不会被打断。任务取消自己时，执行到下一个等待处才结束。
- 等待一个被取消的任务，得到 `TaskError::Canceled`。等待方被取消不影响被等的任务。

自动取消的情况：任务所属的实体释放、`window~` 指定的窗口关闭、应用退出（`App::request_quit` 通过，或者最后一个窗口按正常流程关闭）。应用退出之后启动的任务直接是取消状态，不会执行。

任务取消之后，`defer` 里的等待也会立即结束，编译器对此有 `cancellable_defer` 警告。清理时需要等待的，在 `defer` 里用 `app.spawn` 另起一个任务。

丢掉 `Task` 句柄不会取消任务。要重新加载时，把句柄存在状态里，启动新任务之前先取消旧的。

## 错误

- 有任务在 `wait`，错误就在等待处抛出。
- 没有任务在等，错误交给 `App::set_task_error_handler` 设置的函数，参数是错误和启动任务的位置；默认打印出来，不中止进程。每个错误只报一次。之后再 `wait` 仍然会抛出同一个错误。
- `wait_all` 只抛出最先的那个错误，同时发生的其他错误也交给处理函数；`defer` 里抛出的错误，任务已经取消时同样如此。
- 任务等待自己，或者几个任务互相等待，抛出 `TaskError::Deadlock`。

启动任务和等待它之间隔了别的等待时，任务可能先出错，那时还没有人在等，会报一次。要同时进行几件事，用 `wait_all`。

## 常见错误

**恢复之后，之前读到的状态可能已经变了。** 等待期间用户可能切换了页面、改了输入。恢复后重新读状态，用请求时的参数判断结果还要不要：

```moonbit nocheck
this.update(app, (page, cx) => {
  if page.query == query {
    page.results = results
    cx.notify()
  }
})
```

**实体和窗口可能已经不在。** 任务所属的实体释放后任务不会再恢复，但 `defer` 会执行，这时实体已经释放：清理里用 `this.update`，不要保存 `Entity` 再调用它的 `update`、`read`，那会中止进程。任务用到的其他实体同样用弱句柄。用到窗口时传 `window~`。

**重计算仍然卡界面。** 任务在主线程上执行，两次等待之间的代码会占住主线程，`with_timeout` 也打断不了。能放到后台的用[工作端](worker.md)，C 任务用 `run_background`；只能在主线程算的，分成小段，中间 `app.sleep(0.0)` 让出一轮。等待已经完成的操作不会让出。

**不能在 `update` 的回调里等待。** `Entity::update` 的回调是普通函数，编译器会拒绝。先等到结果，再进入 `update`。

**`App::wait_background` 会阻塞主线程**，只给离屏渲染和测试用，任务里等后台任务用 `run_background`。

一次就绪很多任务时，每轮主循环最多用 4 毫秒恢复它们，剩下的留到下一轮，中间能处理输入、画帧。

## 测试

`@testing.run` 用假时钟和确定性的后台执行器，任务里的 `sleep` 和超时都由测试推进：

```moonbit nocheck
///|
test "搜索超时后提示" {
  @testing.run(t => {
    t.mount(Search::new) |> ignore
    t.pump(ms=5000.0)
    t.expect_one(@testing.by_text("网络太慢"))
  })
}
```

- `pump(ms~)` 推进时钟并执行可以继续的任务，`run_until_parked` 在时钟不动的情况下把能做的做完，`pump_and_settle` 一直推进到没有定时器和动画。
- 网络用 `@http.Client::mock`。
- 测试结束时还有没结束的任务，或者有没人接的错误，测试失败，并指出任务在哪里启动。预期会出错时用 `Tester::take_task_errors` 取走。

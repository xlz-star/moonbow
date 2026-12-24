# 后台执行 MoonBit 代码

MoonBit 代码默认都在主线程上执行，解析大 JSON、搜索、排序这类重活会卡住界面。`worker` 包把它们放到工作端里执行：手机上是应用进程里的线程，桌面上是独立的进程，浏览器里是 Web Worker，写法都一样。

工作端有自己的一份运行时和全局变量，和界面之间只传字节。

## 用法

在一个函数里登记处理函数，按名字区分，输入和输出都是 `Bytes`：

```moonbit nocheck
///|
fn register(registry : @worker.Registry) -> Unit {
  // 每个工作端各调用一次，这里的状态只属于这个工作端
  let index : Map[String, Array[Int]] = Map([])
  registry.handle("index.add", (input, _) => {
    add_to_index(index, input)
    b""
  })
  registry.handle("index.query", (input, request) => {
    let hits = []
    for id in index.get(@utf8.decode(input)).unwrap_or([]) {
      if request.is_canceled() {
        break
      }
      hits.push(id)
    }
    encode_ids(hits)
  })
}
```

`main` 的**第一句**把它交给 `serve`，返回 `true` 时直接结束：

```moonbit nocheck
///|
fn main {
  if @worker.serve(register) {
    return
  }
  let app = @ui.App::new()
  ...
}
```

每个平台的入口包都要这样写。工作端会从头执行一遍 `main`，执行到 `serve` 就开始等请求，不再往下走。

界面代码建一个 `Pool`，按名字调用：

```moonbit nocheck
let pool = @worker.Pool::new(app)

// 回调写法：结果在主线程的一次更新里交付
let call = pool.call("index.query", @utf8.encode(word), (result, app) => {
  match result {
    Ok(output) => ...
    Err(error) => println("\{error}")
  }
})
call.cancel()

// async 写法，用在 App::spawn、Context::spawn 的任务里
cx.spawn((this, app) => {
  let output = pool.run("index.query", @utf8.encode(word))
  this.update(app, (page, cx) => {
    page.hits = decode_ids(output)
    cx.notify()
  })
})
|> ignore
```

- 回调不会在 `call` 返回之前调用，每次调用只有一个结果。
- 视图里用回调写法时捕获 `cx.weak_entity()`，不要捕获实体；`cx.spawn` 的任务在实体释放时自动取消，请求也跟着取消。
- 工作端在第一次用到时才启动，`close` 之前一直留着。只在一个页面里用的，在 `Context::on_release` 里 `close`。

### 状态、顺序和数量

- 一个 `Pool` 默认只有一个工作端，请求按调用顺序一个接一个执行，处理函数可以保留状态，不用加锁。
- `Pool::new(app, size=3)` 有三个工作端，请求交给空闲的那个，都忙时排队。它们的状态互不相通，适合没有状态的计算。许多很小的任务合成一个请求再发，否则时间都花在来回上。
- 几份状态要各自排队时，建几个 `Pool`。
- 状态放在 `register` 里创建的闭包变量里，不要放在全局变量里：手机上关掉的工作端，它的线程会留给以后新建的用，全局变量还是上次的值。

### 进度和取消

处理函数里用 `request.progress(data)` 回报中间结果，调用方用 `on_progress` 接收，按顺序送到，都在最终结果之前。

`Call::cancel` 之后两个回调都不再调用：

- 还没开始的不会执行。
- 正在执行的，处理函数从 `request.is_canceled()` 得知，结果丢掉。长时间的计算要隔一段查一次；不查的话，这个工作端要算完才能接下一个请求。

### 错误和崩溃

| `WorkerError` | 原因 |
|---|---|
| `Failed` | 处理函数抛出错误，带上它的说明 |
| `UnknownHandler` | 名字没有登记 |
| `Crashed` | 数组越界、`abort`、解开空值等，工作端没有了 |
| `Unavailable` | 启动不了，多半是 `main` 没有先调用 `serve` |
| `Unsupported` | 这个平台或这次构建没有工作端，不会改在主线程上执行 |
| `Closed` | `Pool` 已经关闭 |

崩溃时，这个工作端手里的请求都以 `Crashed` 结束，下一个请求启动新的，原来的状态要重新建立。靠状态工作的处理函数，用 `Pool::new` 的 `on_crash` 参数得知：

```moonbit nocheck
let pool = @worker.Pool::new(app, on_crash=(_, _) => rebuild_index())
```

各平台能隔离的崩溃不同：

| | MoonBit 代码中止 | C 代码里的段错误、栈溢出 |
|---|---|---|
| 桌面 | 只影响工作端 | 只影响工作端 |
| 浏览器 | 只影响工作端 | 只影响工作端 |
| 手机 | 只影响工作端，它占的内存收不回来 | 整个应用退出 |

## 传回大量结果

不要把 JSON 原样传回来，那样主线程还得再解析一遍。在工作端里解析，用 `TableWriter` 写成紧凑的表，主线程用 `Table` 直接按行列读：打开时只看开头几个字节，读到哪一格才解出哪一格的文字，配合虚拟列表只解出画面上那几行。

```moonbit nocheck
// 工作端
registry.handle("orders.parse", (input, _) => {
  guard @json.parse(@utf8.decode(input)) is Array(items) else {
    fail("应该是一个数组")
  }
  let table = @worker.TableWriter::new([Text, Int])
  for item in items {
    guard item is Object({ "name": String(name), "count": Number(count, ..), .. }) else {
      continue
    }
    table.text(name)
    table.int(count.to_int64())
  }
  table.finish()
})

// 主线程，在 uniform_list 的回调里
let table = @worker.Table::open(output)
table.text(row, 0)
```

数据还要继续用的（搜索、筛选、看详情），留在工作端的状态里，之后按需要的那部分再请求。完整的例子是组件库展示页的“后台计算”一页，代码在 `examples/kit_gallery/worker_demo.mbt`。

## 限制

- 处理函数里不能用 `ui`、`kit` 和各平台的接口：这些对象都在主线程的那份运行时里。需要的数据编码成输入传进去。
- 不能把闭包、实体、弱引用带进工作端，它们只在创建它的那份运行时里有效。
- 不要在处理函数里用 `moonbitlang/core/async`。它的事件循环在 C 代码里只有一份，手机上会和别的线程冲突。
- 手机上，插件和依赖包的 C 代码只有一份，它们的静态变量是各线程共用的。构建脚本只处理 MoonBit 生成的代码，查不出这种冲突。在处理函数里调用 C 代码之前，确认它可以在多个线程里同时用。
- 所有包的全局变量在每个工作端里都会初始化一次，初始化时不要有副作用，例如写文件、注册回调。
- 手机切到后台时，线程和应用一起被系统暂停。

## 各平台的做法

### iOS、Android、鸿蒙：线程

MoonBit 的引用计数不是原子操作，两个线程不能碰同一个对象。构建脚本在编译之前改写 moonc 生成的 C 代码（`scripts/lib/worker-cc.cjs`），把会改变的全局变量变成线程局部变量。每个工作线程调用一次应用的 `main`，就有了自己的一套全局变量，之后创建的对象都只有它自己能碰到。代码、字符串和只读的表仍然只有一份。线程之间传 `Bytes` 时，没有别人引用的对象直接移交，不复制。

没有新的可执行代码，也不在运行时加载代码，只用到编译器的线程局部变量，不涉及 App Store 对动态代码的限制。

改写只在应用调用了 `serve` 时进行。moonc 或者 MoonBit 运行时换了写法、出现没见过的全局状态时，构建报错，不会产出有数据竞争的程序；没有用 `worker` 的应用不受影响。

关掉的工作端，线程不退出，留给之后新建的用：MoonBit 没有释放全局变量的办法。所以线程数等于同时用过的工作端数的最大值，反复新建、关闭不会增长。

不经过 Moonbow 构建脚本编译的手机应用没有这一步，请求以 `Unsupported` 结束。

### 桌面：进程

工作端是同一个可执行文件的另一个进程，带着 `--moonbow-worker` 参数启动。请求从标准输入进去，结果从标准输出出来。处理函数的 `println` 转到标准错误，由主进程打印。主进程退出或者崩溃时，工作进程立即结束，不管有没有算完。

### 浏览器：Web Worker

在 Web Worker 里再实例化一份编译好的 wasm，不重复下载和编译。相关脚本是 `workers.js` 和 `worker.js`，和 `moonbow.js` 放在一起。

正在执行的请求，处理函数默认看不到取消：wasm 执行期间收不到消息，要靠共享内存通知，而浏览器只对跨源隔离的页面开放共享内存。需要的话，让服务器给页面和脚本加上这两个响应头：

```
Cross-Origin-Opener-Policy: same-origin
Cross-Origin-Embedder-Policy: require-corp
```

不加时取消仍然有效，只是工作端要算完才能接下一个请求。本机预览时用 `MOONBOW_WEB_ISOLATED=1 scripts/web.sh serve` 加上它们。

字节进出 wasm 要逐个搬，大块数据分到几帧里搬，每帧用大约 4 毫秒。10 MiB 来回一次约 0.3 秒，期间单帧最长 12 毫秒。

## 代价

下面的数字在 M 系列 Mac 上测得，线程那一列用手机的编译方式在 Mac 上运行，手机上没有测过。

| | 手机（线程） | 桌面（进程） | 浏览器（Web Worker） |
|---|---|---|---|
| 安装包 | 代码只有一份，体积几乎不变 | 不变 | 多两个小脚本 |
| 每多一个工作端占的内存 | 组件库展示页约 50 KB，加上处理函数自己用的 | 约 1.4 MB，加上处理函数自己用的 | 多一份 wasm 实例 |
| 第一次调用 | 约 0.1 毫秒 | 2～3 毫秒 | 要启动 Web Worker |
| 之后来回一次 | 约 0.1 毫秒 | 约 0.2 毫秒 | 没有单独测 |

- 两个工作端满负载时，主线程画一帧的时间和空闲时一样。
- 全局变量改成线程局部之后，没有测出界面变慢。
- 构建时多扫描一遍生成的 C 代码，组件库展示页那样大的应用（130 MB 的 C）多一两秒。
- 工作端里的状态一直占着内存，不用了就 `close` 或者在处理函数里清空。

## 测试

界面测试用 `Tester::serve_workers` 换上替身，处理函数在 `pump` 时执行，不启动线程和进程，结果可以重现：

```moonbit nocheck
///|
test "搜索时显示进度条，完成后显示结果" {
  @testing.run(t => {
    t.serve_workers(register, latency=100.0)
    t.mount(Search::new) |> ignore
    t.tap(@testing.by_id("search"))
    t.pump(ms=50.0)
    t.expect_one(@testing.by_text("正在搜索"))
    t.pump(ms=50.0)
    t.expect_one(@testing.by_text("3 条结果"))
  })
}
```

`t.crash_workers()` 让工作端崩溃，检查应用能不能恢复。处理函数是普通函数，它自己的逻辑直接写单元测试。

框架自己用 `scripts/test/worker-threads.sh` 在桌面上按手机的做法编译，再用 ThreadSanitizer 跑同一份测试。升级 MoonBit 之后要跑一次。

## 和其他做法的分工

| 要做的事 | 用什么 |
|---|---|
| 自己的 MoonBit 重计算 | `@worker` |
| 等网络、定时、多步流程 | [`App::spawn`](async.md)，不占主线程 |
| 图片解码等框架自带的 C 任务 | `App::spawn_background` |
| 启动别的程序 | `@process.spawn` |

`@worker.spawn` 已经去掉。用它把计算放进子进程的，改成登记处理函数再用 `Pool` 调用；用它启动别的程序的，改用 `@process.spawn` 和 `App::listen`。

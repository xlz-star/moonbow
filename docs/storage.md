# 本地存储

`paths` 和 `prefs` 从框架 0.11.0 起提供。应用要在设备上保存东西时，按下表选：

| 要存什么 | 用什么 | 限制 |
|---|---|---|
| 主题、开关、上次打开的页面这类设置 | [`xlz-star/moonbow/prefs`](#键值存储-prefs) | 整份读进内存，适合几百个键、总共几百 KB 以内。不加密 |
| 密码、令牌、密钥 | 插件 `xlz-star/moonbow_secure_storage`，见[插件](plugins.md#11-内置传输包和独立插件) | 单个值最多 1024 字节 |
| 很多条记录，要查询、排序、事务 | [SQLite](#sqlite) | 要自己加依赖，在主线程上执行，浏览器里没有 |
| 图片、下载的文件、导出的文档 | 直接写文件，位置用 [`xlz-star/moonbow/paths`](#应用目录-paths) 取 | 浏览器里没有 |

## 应用目录 paths

```moonbit
@paths.set_app_id("com.example.notes") // 桌面端需要，见下文
let database = @paths.data_dir() + "/notes.db"
```

| 函数 | 放什么 | iOS | Android | 鸿蒙 |
|---|---|---|---|---|
| `data_dir()` | 用户不直接打开、要一直保留的文件 | `Library/Application Support` | `getFilesDir()` | `filesDir` |
| `cache_dir()` | 删掉后能重新得到的文件，系统可能清理 | `Library/Caches` | `getCacheDir()` | `cacheDir` |
| `documents_dir()` | 用户自己创建的内容 | `Documents` | `getFilesDir()/documents` | `filesDir/documents` |
| `temp_dir()` | 只在这次运行中使用 | `tmp` | `getCacheDir()/tmp` | `tempDir` |

桌面端在系统目录下再加一层应用标识（下表的 `<id>`）：

| 函数 | macOS | Windows | Linux |
|---|---|---|---|
| `data_dir()` | `~/Library/Application Support/<id>` | `%APPDATA%/<id>` | `$XDG_DATA_HOME/<id>`，默认 `~/.local/share/<id>` |
| `cache_dir()` | `~/Library/Caches/<id>` | `%LOCALAPPDATA%/<id>` | `$XDG_CACHE_HOME/<id>`，默认 `~/.cache/<id>` |
| `documents_dir()` | `~/Documents/<id>` | “文档”文件夹`/<id>` | `user-dirs.dirs` 里的文档目录`/<id>`，默认 `~/Documents/<id>` |
| `temp_dir()` | `$TMPDIR/<id>` | `%TEMP%/<id>` | `$TMPDIR/<id>-<用户编号>`，默认在 `/tmp` 下 |

- 目录不存在时会创建，桌面端新建的目录只有当前用户能访问。返回的路径不以 `/` 结尾，Windows 上也用 `/` 分隔。
- 在 `main` 里、界面启动之前就能调用，之后任何时候也能调用。只能在主线程上调用。
- macOS 沙盒应用拿到的是自己容器里的目录。不在沙盒里时，第一次访问“文档”会弹出系统的授权提示。
- 取不到时抛出 `PathError`，不会返回空字符串：`Unsupported`（浏览器）、`MissingAppId`、`InvalidAppId`、`Unavailable`（系统没有给出目录）、`CreateFailed`（建不出来，带路径和原因）。
- 鸿蒙的目录由 ArkTS 宿主在启动 MoonBit 之前传入。宿主文件是旧版本时报 `Unavailable` 并提示更新，`mb build` 和 `mb run` 会自动更新它们。

### 应用标识

桌面系统不替应用分目录，所以要有一个不会和别的应用重复的标识，依次使用：

1. 代码里的 `@paths.set_app_id("com.example.notes")`，要在第一次取目录或打开 `prefs` 之前调用；
2. 构建时的常量 `MOONBOW_APP_ID`，例如 `mb run --define MOONBOW_APP_ID=com.example.notes.dev`，适合让开发版和正式版的数据分开；
3. macOS `.app` 包的 Bundle ID。

都没有时抛出 `MissingAppId`。建议在代码里写上：`mb run` 直接运行的程序没有 Bundle ID，和打包后的应用会用不同的目录。标识只能用字母、数字、点、连字符和下划线，以字母或数字开头，不以点结尾，最多 100 个字符。发布后不要再改，否则找不到以前的数据。

## 键值存储 prefs

```moonbit
fn main {
  let app = @ui.App::new()
  @paths.set_app_id("com.example.notes")
  let prefs = @prefs.open(app) catch {
    error => {
      println("设置打不开，这次不保存：\{error}")
      @prefs.memory()
    }
  }
  let dark = prefs.get_bool("dark").unwrap_or(false)
  prefs.set_bool("dark", !dark)
  prefs.set_int("opened_at", 1766486400000L)
  prefs.set_string_list("recent", ["a.md", "b.md"])
}
```

- 类型有字符串、布尔、64 位整数、双精度浮点和字符串数组。类型不符或没有这个键时返回 `None`。整数和浮点数是两种类型，`set_int` 存的值要用 `get_int` 读。
- `remove`、`clear`、`contains`、`keys` 用来删除、清空、判断和枚举。
- `open(app, name="account")` 打开另一个命名空间，互不影响。名字只能用小写字母、数字、点、连字符和下划线，以字母或数字开头，其他的抛出 `InvalidName`。同一个名字打开几次得到的是同一份数据。
- 内容存在 `data_dir()/prefs.<name>.json`。**不加密**，拿到设备或备份的人能直接读到，敏感数据用 `moonbow_secure_storage`。

### 什么时候落盘

改动立即在内存里生效。同一次更新（例如一次点击的处理函数）里的多次改动合成一份，更新结束时交给后台线程写；后台线程还没写的旧内容直接被新的替换。所以转入后台时不用做什么，应用正常退出时框架会等最后一次写完。

写在界面事件之外的大量改动，例如启动时的数据迁移，放进一次 `app.update(() => { ... })`，否则每次改动都要生成一份快照。

确实要等写完再继续时用 `flush`：

```moonbit
prefs.flush(result => {
  match result {
    Ok(_) => restart()
    Err(error) => println("没有保存成功：\{error}")
  }
})
```

写盘先写临时文件，刷到磁盘后再改名。断电、崩溃或被强制结束时，文件要么是旧内容要么是新内容，最近一次更新可能丢失。写失败时（磁盘满、目录只读）调用 `on_write_error` 登记的回调，默认打印到标准输出。改动留在内存里，下次修改、`flush` 或正常退出时重试。

### 内容损坏

文件被别的程序改坏时，`open` 把它改名为 `prefs.<name>.json.corrupt`，从空的开始。`prefs.corrupted_backup()` 返回备份的位置，没有损坏时是 `None`。只保留最近一份备份。

文件存在但读不出来（例如没有权限）时 `open` 抛出 `Io`，不会当成空的，免得之后的写入覆盖它。

### 多个进程同时写

每个进程在打开时读一次，之后写的是自己内存里的整份内容。**最后写的进程为准，而且是整份覆盖**：进程 A 打开之后，进程 B 改了别的键，A 再写入时 B 的改动会丢。写入本身不会互相弄坏文件。桌面应用允许多开，或者[工作端](worker.md)也要存设置时，让每一个用自己的命名空间。

### 浏览器

存在 `localStorage` 的 `moonbow.prefs.<name>`，交出改动时同步写完。同一个域名下的几个应用共用 `localStorage`，要用不同的命名空间。几个标签页同时写时和多进程的规则一样。浏览器禁用存储时 `open` 抛出 `Io`，超出配额时走 `on_write_error`。

### 测试

`@prefs.memory()` 不读写磁盘，每次调用互相独立，`flush` 同步回调。

## SQLite

框架不自带 SQLite。用 mooncakes 上的 [`moonbitstack/moonsqlite`](https://mooncakes.io/docs/moonbitstack/moonsqlite)：它带着 SQLite 3.45.1 的源码，随应用一起编译，不依赖系统里的 libsqlite3，各平台是同一个版本。

### 接入

在应用根目录运行：

```sh
moon add moonbitstack/moonsqlite@0.5.0
moon add moonbitstack/moondb@0.5.0
```

`moonsqlite` 是驱动，`moondb` 提供值、行和事务的类型。在用到它们的 `moon.pkg` 里导入：

```
import {
  "xlz-star/moonbow/paths",
  "xlz-star/moonbow/ui",
  "moonbitstack/moondb",
  "moonbitstack/moonsqlite" @sqlite,
}
```

不需要写链接参数，也没有插件清单，不影响 `moonbow.plugins.lock`。

```moonbit
fn open_notes() -> @sqlite.SqliteDriver raise {
  let db = @sqlite.SqliteDriver::open(@paths.data_dir() + "/notes.db")
  db.exec_script(
    "PRAGMA journal_mode=WAL; CREATE TABLE IF NOT EXISTS notes(id INTEGER PRIMARY KEY, title TEXT NOT NULL)",
  )
  db
}

fn add_notes(
  db : @sqlite.SqliteDriver,
  titles : ArrayView[String],
) -> Unit raise @moondb.DbError {
  // 中途出错时整个事务回滚
  @moondb.Txn::new(db).run(txn => {
    for title in titles {
      txn.driver().execute("INSERT INTO notes(title) VALUES (?)", [Text(title)])
      |> ignore
    }
  })
}
```

数据库放在 `data_dir()`，不要放进系统可能清理的 `cache_dir()`。开启 WAL 后旁边的 `-wal` 和 `-shm` 属于同一个数据库，移动或删除时一起处理。

### 不要卡住界面

`moonsqlite` 的接口是同步的，在主线程上执行，查询期间界面不响应。查询要有索引和 `LIMIT`，一次读不完的分批读，两批之间用 `App::after` 让界面处理事件、画完一帧：

```moonbit
const PAGE : Int32 = 200

/// 从 `after` 之后读一页，交给 `on_page`。
fn load_notes(
  app : @ui.App,
  db : @sqlite.SqliteDriver,
  after : Int64,
  on_page : (Array[@moondb.Row]) -> Unit,
) -> Unit raise @moondb.DbError {
  let rows = db.query(
    "SELECT id, title FROM notes WHERE id > ? ORDER BY id LIMIT \{PAGE}",
    [Int64(after)],
  )
  on_page(rows)
  if rows.length() == PAGE {
    let last = rows[PAGE - 1].int64(0)
    app.after(0.0, app => {
      load_notes(app, db, last, on_page) catch {
        error => println("读取笔记失败：\{error}")
      }
    })
    |> ignore
  }
}
```

- 按主键接着往后读，不要用 `OFFSET`：它每次都要从头数，越往后越慢。
- 大量写入也这样分批，每批几百行放进一个事务。一行一个事务时，每行都要等磁盘写完。
- 列表只显示一部分时，只查当前要显示的，配合虚拟列表使用。
- 导出、重建索引这类分不开的重活，放进[工作端](worker.md)，在那里单独打开一个数据库连接。

不要在 Moonbow 应用里启动 `moonbitlang/async` 的事件循环：不要把 `main` 写成 `async fn main`，也不要用 `moondb` 的异步接口（`open_async`、`AsyncDriver`、`blocking` 包）。它的事件循环会占住主线程，和窗口系统的事件循环不能同时运行。`moonsqlite` 的依赖里有 `moonbitlang/async`，只给浏览器后端用，原生端用上面的同步接口不会启动它。

### 平台

| 平台 | 结果（moonsqlite 0.5.0，2026-12） |
|---|---|
| macOS | 建库、建表、写入、查询、事务回滚都运行过 |
| iOS | 模拟器和真机 SDK 都能编译链接，没有在设备上运行。需要框架 0.11.0 或更新的版本：以前的构建脚本没有给 `moonbitlang/async` 补上 iOS SDK 缺少的 `sys/vnode.h`，会编译失败 |
| Android、鸿蒙 | arm64 能编译链接，没有在设备上运行 |
| Windows、Linux | 只用 Zig 的 C 编译器（x86_64）编译过它的 C 源码，没有编译和运行过整个应用 |
| 浏览器 | 不支持，`moonsqlite` 没有 wasm-gc 后端 |

## iOS 隐私清单

App Store 要求应用在 `PrivacyInfo.xcprivacy` 里说明为什么使用某些系统接口。`mb create` 生成的 iOS 工程在 `ios/Runner/` 下带有这个文件，只写了 Moonbow 自己用到的“文件时间戳”一类；更早创建的工程从模板 [`templates/ios/Runner/PrivacyInfo.xcprivacy`](../templates/ios/Runner/PrivacyInfo.xcprivacy) 复制一份。和本地存储有关的有两类：

| 类别 | 谁用到 | 填写的理由 |
|---|---|---|
| `NSPrivacyAccessedAPICategoryFileTimestamp` | MoonBit 运行时、字体加载、`paths`、`prefs` 和 SQLite 的 `stat`、`fstat`、`lstat`、`getattrlist` | `C617.1`：读取应用自己容器里的文件信息。模板已写 |
| `NSPrivacyAccessedAPICategoryDiskSpace` | SQLite 的 `statfs`、`fstatfs` | `E174.1`，见下文。用了 SQLite 要自己加 |

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>NSPrivacyTracking</key>
  <false/>
  <key>NSPrivacyTrackingDomains</key>
  <array/>
  <key>NSPrivacyCollectedDataTypes</key>
  <array/>
  <key>NSPrivacyAccessedAPITypes</key>
  <array>
    <dict>
      <key>NSPrivacyAccessedAPIType</key>
      <string>NSPrivacyAccessedAPICategoryFileTimestamp</string>
      <key>NSPrivacyAccessedAPITypeReasons</key>
      <array>
        <string>C617.1</string>
      </array>
    </dict>
    <!-- 只有用了 SQLite 才需要 -->
    <dict>
      <key>NSPrivacyAccessedAPIType</key>
      <string>NSPrivacyAccessedAPICategoryDiskSpace</string>
      <key>NSPrivacyAccessedAPITypeReasons</key>
      <array>
        <string>E174.1</string>
      </array>
    </dict>
  </array>
</dict>
</plist>
```

- SQLite 调用 `statfs` 是为了识别文件系统、选择加锁方式，不是查剩余空间，苹果列出的理由里没有完全对应的一条。SQLCipher（基于 SQLite）的官方清单[填的是 `E174.1`](https://github.com/sqlcipher/sqlcipher/issues/501)，这里照用。
- 这里只列出和存储有关的。应用自己的代码、其他依赖用到的接口，以及收集的数据，也要写进同一个文件，类别和理由见[苹果的说明](https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api)。

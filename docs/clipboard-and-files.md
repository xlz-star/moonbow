# 剪贴板、文件对话框和拖到别的应用

三组接口都在 `@ui` 里，平台不支持时返回明确的结果，不会悄悄什么也不做。

| | macOS | Windows | Linux X11 | Linux Wayland | 浏览器 | iOS | Android、鸿蒙 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 写文字 | 支持 | 支持 | 支持 | 支持 | 支持 | 支持 | 支持 |
| 写 HTML、图片 | 支持 | 支持 | 支持 | 支持 | 支持（异步） | 支持 | 不支持 |
| 写文件 | 支持 | 支持 | 支持 | 支持 | 不支持 | 不支持 | 不支持 |
| 写元数据 | 支持 | 支持 | 支持 | 支持 | Chromium | 支持 | 不支持 |
| 文件对话框 | 支持 | 支持 | 支持 | 支持 | 不支持 | 不支持 | 不支持 |
| 拖到别的应用 | 支持 | 支持 | 支持 | 支持 | 不支持 | 不支持 | 不支持 |

## 剪贴板

只写文字用 `app.write_clipboard(text)`。同一份内容要带几种格式时一次写进去，粘贴的一方挑自己认识的：

```mbt nocheck
app.write_clipboard_item(
  @ui.ClipboardItem::new(
    text="粗体",                                     // 只认纯文字的应用用它
    html="<b>粗体</b>",                              // 片段，不用写 <html>、<body>
    image=Png(bytes),                                // 或 Rgba(width~, height~, pixels~)，非预乘
    files=["/Users/me/a.png"],                       // 绝对路径
    metadata={ "com.example.editor.nodes": data },   // 只有自己的应用认识的数据
  ),
  on_done=(result, app) => ...,
)
```

元数据的格式名用反写的域名，只能有字母、数字、`.`、`-`、`_`。粘贴时先看元数据，没有再退回 HTML、文字。

`on_done` 在当前更新结束后调用，浏览器要等用户授权，会晚一些：

| 结果 | 含义 |
| --- | --- |
| `Written` | 全部写进去了 |
| `Partial(格式)` | 写进去了，平台不支持的这几种没有写 |
| `Unsupported(格式)` | 一种都不支持，剪贴板没有动 |
| `Failed(原因)` | 图片数据不对、系统拒绝，或者没有授权 |

`app.can_write_clipboard(Image)` 事先问某种格式能不能写，用来决定要不要显示“复制图片”。

读取：

```mbt nocheck
app.clipboard_formats()                                   // 有哪些格式，不读内容、不触发授权提示
app.read_clipboard()                                      // 文字
app.read_clipboard_html()
app.read_clipboard_image()                                // 统一成 PNG
app.read_clipboard_files()                                // 路径
app.read_clipboard_metadata("com.example.editor.nodes")
```

别的应用放的、框架不认识的格式也会出现在 `clipboard_formats` 里（`Custom(系统里的格式名)`），用同一个名字读得到内容。
别处来的 HTML 不可信，不要直接执行里面的脚本。

### 退出之后

macOS、Windows 当场把内容交给系统，应用退出后仍在。

X11 的剪贴板内容留在复制它的进程里。最后一个窗口关闭时，框架请剪贴板管理器取走一份（freedesktop 的
`SAVE_TARGETS` 约定），最多等一秒；没有剪贴板管理器（不带桌面环境的窗口管理器）时，应用退出后内容就没了。被强制结束时
也一样。Wayland 由合成器决定，GNOME、KDE 会保留。

X11 上单种格式超过一个请求的上限（通常 16 MB）时，接收方取不到。

### 浏览器

写入用异步剪贴板接口，要在用户操作（点击、按键）里调用。网页不能随时读系统剪贴板：读到的是最近一次粘贴带来的内容，或者
这个页面自己写进去的。别的网页写的元数据，只有用户允许过读剪贴板时才读得到。粘贴的文件是 `blob:` 地址，写法同拖进页面的
文件。

### 接入别的宿主

只登记 `App::set_clipboard` 的宿主只能写文字，其余格式报告 `Unsupported`。实现了多格式的宿主再调用
`App::set_clipboard_backend`，要放在 `set_clipboard` 之后。

## 文件对话框

```mbt nocheck
window.prompt_files(
  OpenFolders,            // OpenFile、OpenFiles、OpenFolder、OpenFolders、SaveFile(默认文件名)
  (selection, window, app) => {
    match selection {
      Selected(paths) => ...
      Cancelled => ()
      Unavailable => ...  // 没有可用的系统对话框
    }
  },
  title="打开项目",
  filters=[
    @ui.FileFilter::new("图片", ["png", "jpg"]),
    @ui.FileFilter::new("所有文件", []),
  ],
  directory="/Users/me/projects",
)
```

`prompt_files` 立即返回，对话框附着在窗口上，开着时窗口照常重画，定时器和后台任务照常交付。选完后在主线程的一次更新里调用一次
回调，不会在 `prompt_files` 返回之前调用。返回的 `FilePrompt` 可以 `cancel()`。

对话框开着时窗口关掉了，对话框跟着关闭，回调收到 `Cancelled`。Linux 上系统没有提供关闭的办法，对话框留在屏幕上由用户关掉，
选了什么都不再报告。

- 第一种文件类型是默认的，扩展名不带点；空数组表示所有文件。选文件夹时忽略。
- 保存时默认目录可以写在 `SaveFile` 的完整路径里，也可以另给 `directory`，后者优先。
- `app.choose_files(...)` 参数相同，但会**阻塞主线程**到用户选完，期间所有窗口都不重画。
- Linux 依次用桌面门户（`org.freedesktop.portal.FileChooser`）和 `zenity`，都没有时是 `Unavailable`。

## 拖到别的应用

在应用内拖放（`Div::on_drag`）上加 `drag_out`，拖出窗口时给出要拖走的内容：

```mbt nocheck
div()
  .id("row")
  .on_drag(row_drag, row, (row, _, _, app) => preview(row, app))
  .drag_out(
    row_drag,
    (row, _, _) => Some(@ui.DragOut::new(files=[row.path])),
    on_event=(event, window, app) => ...,
  )
```

指针越过窗口边缘时转成系统拖放，窗口里的预览收起，换成 `DragOut` 的 `preview`（没有给时 macOS 用文件图标，其他平台只有光标）。
拖回来时应用内的拖动恢复：`on_drag_move`、`drag_over`、`on_drop` 照常工作，载荷还是原来的值，放下由 `on_drop` 处理。

窗口最大化、全屏，或者被别的窗口盖住一部分时，指针到不了自己的窗口边缘。这种情况用 `immediately=true`：一开始拖动就交给系统，
代价是窗口里不画 `on_drag` 的预览视图。

`DragOut` 可以带 `text`、`html`、`image`、`files`、`metadata`，含义同 `ClipboardItem`；`image` 是给画图、文档类应用的像素，想在
文件管理器里得到图片文件要用 `files` 或 `promises`。默认只允许复制，`allow_move=true` 时接收方可以移走文件。

### 放下时才生成文件

```mbt nocheck
@ui.DragOut::new(promises=[
  @ui.FilePromise::new("报表.csv", () => export_csv()),   // () -> Bytes raise
])
```

放下之后接收方来取时才在主线程调用，每个文件最多一次。期间界面停住，要花很久的导出应该先在后台生成好文件，再用 `files` 拖出。

函数出错时目标位置不留下文件，监听者收到 `FileFailed(name~, message~)`，不影响其他文件。写到目标位置失败（磁盘满、没有权限）也
这样报告。

Linux 没有对应的系统机制，内容先写进 `/tmp` 下的临时目录，再把路径交给接收方，应用退出时清理。

### 结果

| 事件 | 含义 |
| --- | --- |
| `Copied`、`Moved` | 接收方复制、移动了内容 |
| `Cancelled` | 按了 Escape、接收方不要，或者开始拖动的窗口关闭了 |
| `Returned` | 放回了自己的窗口，已经按应用内拖放处理 |
| `Unsupported` | 平台不支持，或者系统没有接受；应用内的拖动照常继续 |
| `FileFailed` | 有文件没有生成，可能在上面的事件之前或之后 |

除 `FileFailed` 外一次拖动只有一个。`app.can_drag_out()` 事先问平台支不支持。

Windows 的系统拖放会占住主线程，框架在里面每 10 毫秒左右处理一轮事件和重画，窗口照常更新。

## 测试

`testing` 里这三样都是假的，由测试扮演系统：

```mbt nocheck
// 剪贴板
t.set_clipboard_item(@ui.ClipboardItem::new(text="a", html="<i>a</i>"))
t.clipboard_item().html
t.set_clipboard_support(format => format is Text)   // 只能写文字的平台
t.set_clipboard_error(Some("没有权限"))

// 异步文件对话框：一直开着，等测试回答
t.file_prompts()[0].answer(Selected(["/tmp/a"]))

// 拖到别的应用
let gesture = t.start_gesture({ x: 20.0, y: 20.0 })
gesture.move_to({ x: 30.0, y: 30.0 })
gesture.move_to({ x: -5.0, y: 30.0 })               // 越过窗口边缘
let drag = t.drag_out().unwrap()
drag.request.item.files                             // 交给系统的内容
drag.move_over(t, { x: 80.0, y: 20.0 })             // 拖回窗口里
drag.leave()
drag.take_file(0)                                   // 接收方来取承诺的文件
drag.drop(Copied)                                   // 松手
```

画廊的“剪贴板与文件”页把这些接口都用了一遍，用来在真实系统上核对。

## 实现

共用的一层在 `platform/desktop_io.mbt`，原生代码在 `platform/macos_transfer.c`、`platform/windows_io.h.inc`、
`platform/linux_io.h.inc`（X11 和 Wayland 的拖放分别在 `linux_x11_drag.h.inc`、`linux_wayland_io.h.inc`），浏览器在
`web/clipboard.mbt` 和 `web/runtime/moonbow.js`，iOS 在 `ios/clipboard.mbt`。

- Windows 的图片同时写 `PNG` 和 `CF_DIBV5`，HTML 写成 `HTML Format`；元数据前面有 8 字节的头（`MBOW` 加长度），因为系统报告的
  大小可能比写入的大。
- SDL 不提供向外拖放。X11 上框架自己实现 XDND 第 5 版的来源一方；Wayland 上在 SDL 的连接里另外绑定一次 `wl_seat`，取得开始拖放
  要用的事件编号，要求合成器支持 `wl_data_device_manager` 第 3 版。

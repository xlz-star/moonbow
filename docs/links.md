# 链接

用链接打开应用：自定义协议（`reader://book/3`）和自己网站的网址（`https://reader.example.com/book/3`）。推送、分享、第三方登录回跳都靠它。在 `moonbow.json` 里声明，构建时写进各平台，代码里只有一个回调。

## 快速开始

```json
{
  "version": "1.0.0+1",
  "links": {
    "schemes": ["com.example.reader"],
    "domains": ["reader.example.com"]
  }
}
```

```moonbit
///|
pub fn mount(window : @ui.Window, app : @ui.App) -> Unit {
  let shell = app.new_entity(Shell::new)
  app.on_open_link((url, app) => {
    shell.update(app, (shell, cx) => shell.open(url, cx))
  })
  window.set_root(shell)
}
```

- 启动应用的链接和运行中收到的都走 `App::on_open_link`。登记之前收到的先存着，登记之后按顺序交付；每次打开交付一次，连续两次打开同一个链接就调用两次。
- 启动应用的链接在画出第一帧之前交付，可以直接决定第一个页面。应用在后台时收到的，回到前台再交付。
- 整个应用只有一个处理函数，再次登记换掉旧的。
- 参数是系统给的完整地址，非 ASCII 字符通常已经按百分号编码。
- 链接可以由任何网页和应用发出。里面的内容当作不可信的输入，不要因为一个链接就付款、删除或登录。登录回跳要核对自己发出去的 `state`。

## 声明

| 字段 | 内容 |
|---|---|
| `schemes` | 协议名。小写，以字母开头，只能有字母、数字、`+`、`-`、`.`，2 到 64 个字符。谁都可以注册同名的协议，用反写的域名（`com.example.reader`）避免撞车。`https`、`mailto`、`tel` 这类系统协议不能用 |
| `domains` | 关联的域名。小写，不带 `https://`、端口和路径，不支持通配符，中文域名写成 Punycode |

有问题时构建前报错，指出是哪一条。去掉声明后，下次构建把写进去的内容清掉。没有声明过的工程不受影响。

| 平台 | 写在哪里 |
|---|---|
| Android | 生成的 `:moonbow` 模块的 Manifest，合并进应用的启动界面，不改应用的文件 |
| iOS | 工程的 `Info.plist` 和 entitlements，请一起提交。工程没有 entitlements 时建一份 `ios/Config/Moonbow.entitlements`，之后在 Xcode 里加的能力也写在它里面，照样保留 |
| 鸿蒙 | `entry/src/main/module.json5` 里主界面的 `skills`，请一起提交 |
| macOS | `scripts/app/macos.sh` 打包的 `.app` 的 `Info.plist`，只有协议 |
| Windows、Linux | 可执行文件旁边的 `moonbow_links/`，只有协议，见[下文](#windows-和-linux) |
| Web | 不用声明 |

写进工程文件的内容放在一对 `moonbow:links` 标记之间，每次构建整段更换，标记以外原样保留。已经手写的协议和域名不会重复写。要限定路径（只有 `/book/` 下的网址打开应用）时，不在 `domains` 里声明，在工程里手写。

直接在 Xcode 里构建时不会更新工程文件，声明和工程不一致会报错，先运行一次 `mb build ios`。

## 关联域名

域名要在网站上放一份文件，证明网站和应用是同一家。没有它，系统仍用浏览器打开网址。

| 平台 | 文件 | 其他要求 |
|---|---|---|
| iOS | `https://<域名>/.well-known/apple-app-site-association` | 开发者账号给 App ID 开通 Associated Domains，描述文件里要有它。个人免费账号没有 |
| Android | `https://<域名>/.well-known/assetlinks.json`，写上签名证书的 SHA-256 | |
| 鸿蒙 | `https://<域名>/.well-known/applinking.json`，写上 APP ID | 在 AppGallery Connect 开通 App Linking 并发布域名 |

格式见 [Apple](https://developer.apple.com/documentation/xcode/supporting-associated-domains)、[Android](https://developer.android.com/training/app-links/verify-applinks) 和[华为](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/app-linking-startupapp)的文档。macOS、Windows、Linux 不支持关联域名：macOS 需要开发者账号的描述文件，`mb` 打的 `.app` 是 ad-hoc 签名；另外两个系统没有这个机制。

## 桌面

### macOS

应用要打成 `.app`（`scripts/app/macos.sh`），直接运行可执行文件收不到链接。第一次启动或移动位置之后，系统自动登记协议。放在 `/tmp` 里的应用系统不认，测试时换个目录。

### Windows 和 Linux

`mb build desktop` 在可执行文件旁边生成 `moonbow_links/`，分发时和可执行文件放在一起：

| 文件 | 用途 |
|---|---|
| `links.json` | 应用启动时读它，知道哪些参数是链接。没有它时行为和以前一样 |
| `register.cmd`、`unregister.cmd` | Windows：为当前用户登记、去掉协议，写在注册表 `HKCU\Software\Classes\<协议>` |
| `register.sh`、`unregister.sh` | Linux：把 `.desktop` 装进 `~/.local/share/applications`，用 `xdg-mime` 设为默认 |
| `<协议>.desktop` | Linux：给安装包用的模板，把 `@EXEC@` 换成可执行文件的路径 |

安装程序运行 `register`，或者按同样的内容自己写。移动可执行文件之后要重新登记。开发时用 `mb run` 启动过一次后，运行 `_build/` 里那份 `register` 就能测试。`mb run --watch` 不生成这个目录。

应用已经在运行时，系统会再启动一次可执行文件，它把链接交给正在运行的那个，然后退出，窗口随之到前台。没有带链接的启动不受影响，仍然是新的一份；同时开着几份时，链接交给最早启动的。

Linux 的 Wayland 会话里，能不能到前台由桌面环境决定，GNOME 可能只提示“已就绪”。

## Web

打开页面的地址就是第一个链接，之后用户前进、后退、改地址里 `#` 后面的部分，都会再交给 `on_open_link`。应用用 `App::set_location` 改写地址栏：

```moonbit
app.set_location("#/book/3") |> ignore               // 加一条历史，能用后退键回来
app.set_location("#/book/3?page=2", replace=true) |> ignore // 换掉当前这条
```

自己改写的地址不会再交回来。`App::location()` 是地址栏现在的地址。别的平台上 `set_location` 返回 `false`、`location` 返回 `None`，共享代码可以直接调用。

用 `#` 后面的部分表示页面，任何静态服务器都能直接打开和刷新。要用 `/book/3` 这样的路径，服务器得把它们都指到 `index.html`，并在 `index.html` 的 `<head>` 里加上 `<base href="/">`。

## 插件

原来的插件回调照常工作：iOS 的 `GPUIPluginRegistrar.onOpenURL`、Android 的 `addOnNewIntentListener`、鸿蒙的 `onNewWant` 先收到链接，返回 `true` 表示已处理，不再交给 `on_open_link`。iOS 的 `onOpenURL` 现在也会收到 Universal Links。Android 启动应用的 `Intent` 没有经过插件回调，`on_open_link` 总会收到。

## 测试

```moonbit
@testing.run(t => {
  t.open_link("reader://book/3") // 还没登记，和冷启动一样
  t.mount(Shell::new) |> ignore
  t.open_link("reader://book/4") // 运行中收到
})
```

在设备上：

```sh
xcrun simctl openurl booted 'com.example.reader://book/3'
adb shell am start -a android.intent.action.VIEW -d 'com.example.reader://book/3'
hdc shell aa start -U 'com.example.reader://book/3'
open 'com.example.reader://book/3'      # macOS
xdg-open 'com.example.reader://book/3'  # Linux
```

## 已有工程迁移

Android 不用改，启动界面的 `android:launchMode` 要是 `singleTask`（模板的默认值）。iOS 的 `SceneDelegate` 和鸿蒙的 `EntryAbility` 要转发链接，代码见[生命周期和状态恢复](lifecycle.md#已有工程迁移)。声明了链接而没有转发时，构建会报错并给出要加的代码。

鸿蒙工程的 `module.json5` 和 iOS 的 `Info.plist` 在第一次构建时会改动，请一起提交。

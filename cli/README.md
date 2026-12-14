# Moonbow CLI

Moonbow（月虹）是用 MoonBit 语言编写的 GPUI 风格跨平台 UI 框架。这个原生命令行工具负责创建项目、检查环境、列出设备、运行和打包应用。

[框架与教程](https://github.com/xlz-star/moonbow) · [Mooncakes 框架包](https://mooncakes.io/docs/xlz-star/moonbow)

## 安装和运行

安装新版 MoonBit 工具链、Node.js 和平台的 C 编译器。将 `~/.moon/bin` 加入 `PATH`。CLI 使用 Moon 的原生后端和 `moon tree --package --json`。

```sh
moon install xlz-star/moonbow-cli/cmd/moonbow
moonbow doctor
moonbow create hello
cd hello
moonbow run
```

如果 `mb` 没有被其他工具使用，可以单独安装短命令。两个入口提供相同的子命令。

```sh
moon install xlz-star/moonbow-cli/cmd/mb
mb run
```

也可以在源码仓库根目录执行 `sh cli/install.sh`，它会保留已有的 `mb`。更新 CLI 时重新安装所用入口。

## 编辑应用

`app/` 包含共享的计数器界面和测试，桌面入口在 `main/`，移动端入口在 `cmd/android/`、`cmd/ios/` 和 `cmd/ohos/`。项目名用英文字母开头，后面可用字母、数字、连字符和下划线。创建命令不会覆盖非空目录。

在应用根目录运行以下命令。

| 命令 | 用途 |
|---|---|
| `moonbow doctor -d android` | 检查指定平台。省略 `-d` 时，缺少可选移动 SDK 不会导致桌面检查失败 |
| `moonbow devices` | 列出本机桌面、已启动的 iOS 模拟器和已连接的移动设备 |
| `moonbow run` | 启动本机桌面调试程序，加 `--release` 启用发布构建 |
| `moonbow run -d ios` | 在已启动的 iOS 模拟器中运行 |
| `moonbow run -d android --device-id emulator-5554` | 选择 adb 设备，默认读取设备 ABI |
| `moonbow run -d ohos` | 在鸿蒙设备中安装并启动已签名应用 |
| `moonbow check` | 在本机检查 MoonBit 代码 |
| `moonbow test` | 运行应用的 native 测试 |
| `moonbow clean` | 清理应用的 `_build/`，保留 `.moonbow/` 下的 Android 调试密钥 |
| `moonbow upgrade` | 通过 `moon add --upgrade` 更新应用的框架依赖 |

## 打包

| 命令 | 产物 |
|---|---|
| `moonbow build` | 当前桌面平台的 Release 可执行文件，路径由 `moon build` 输出 |
| `moonbow build apk` | `_build/android/<ABI>/android.apk`，原生库按 Release 构建，APK 使用调试签名 |
| `moonbow build ios` | `_build/ios/iphonesimulator/ios.app`，用于 ARM64 模拟器 |
| `moonbow build ipa` | `_build/ios/iphoneos/ios-unsigned.ipa` 或签名后的 `ios.ipa` |
| `moonbow build hap` | `_build/ohos/<ABI>/ohos/ohos-unsigned.hap` 或签名后的 `ohos-signed.hap` |

桌面只支持构建当前系统的程序。Android 和鸿蒙构建在 macOS 或 Linux 上执行，默认打包 `arm64-v8a`，可传 `--abi x86_64`。iOS 构建依赖 macOS 和 Xcode。移动端可用 `--device-id` 指定 `devices` 输出的设备标识，使用 `BUNDLE_ID` 覆盖默认的 `dev.moonbow.<项目名>`。

真机 IPA 需要同时设置 `IOS_SIGN_IDENTITY` 和指向描述文件的 `IOS_PROVISIONING_PROFILE`。未签名 IPA 不能直接安装。鸿蒙安装需要将 `OHOS_SIGNING_CONFIG` 指向私有签名配置文件，并确保 `BUNDLE_ID` 与 Profile 匹配。签名材料请放在项目以外。

具体 SDK、系统版本和签名要求见[框架快速开始](https://github.com/xlz-star/moonbow#快速开始)。

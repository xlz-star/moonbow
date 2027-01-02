# 发布桌面应用

`mb build` 把桌面应用和它需要的文件放在一起，复制到别的电脑上就能运行。这一页说明产物里有什么、怎样改名字和图标、怎样签名，以及怎样用 GitHub Actions 同时构建三个系统的版本。

只能构建当前系统的版本，CPU 架构也和构建的电脑相同。Flutter 也要在目标系统上构建。

## 产物

| 系统 | 位置 | 内容 |
|---|---|---|
| macOS | `_build/macos/<模式>/<名字>.app` | 应用资源、图标、协议都在包里 |
| Windows | `_build/windows/<模式>/<应用名>/` | `<应用名>.exe`、`SDL3.dll`，以及声明了才有的 `moonbow_assets\`、`moonbow_links\` |
| Linux | `_build/linux/<模式>/<应用名>/` | `<应用名>`、`lib/libSDL3.so.0`，以及声明了才有的 `moonbow_assets/`、`moonbow_links/` |

表中的 `_build` 是默认输出目录。`moonbow.json` 的 `build.output_dir`、变体里的 `build.output_dir` 或 `mb build --output-dir <目录>` 可以换输出根目录，例如 `mb build --output-dir dist` 产出 `dist/macos/<模式>/<名字>.app`；中间文件仍在 `_build/` 下，规则见 [CLI 手册的输出目录与构建总结](../cli/README.md#输出目录与构建总结)。应用名字、图标和协议照常由 `bundle` 脚本处理。构建结束时 `mb build` 打印统一的总结，列出 `.app` 或应用目录、大小、版本和目标。

- Windows 和 Linux 要分发整个目录，里面的文件不能拆开。
- `<应用名>` 是 `moon.mod` 里模块名的最后一段，`<名字>` 是下面的 `desktop.name`。
- release 产物去掉了符号。带符号的原始程序还在 `_build/native/` 里，查崩溃时用得上。
- Windows 的 release 和 profile 版双击时不出现控制台窗口，`println` 的内容也就看不到。要看输出就用 `mb build --debug`。
- 依赖 Moonbow 但不开窗口的命令行程序，在 Windows 上保留控制台，也不带 `SDL3.dll`。

### 能在哪些系统上运行

- **macOS**：默认 11.0 及以上。要提高下限，设环境变量 `MACOSX_DEPLOYMENT_TARGET=13.0` 再运行 `mb build`。直接用 `moon build` 编译的程序只能在不低于本机版本的系统上运行。
- **Windows**：C 运行库已经链接进程序，不用另装 VC++ 运行库。
- **Linux**：glibc 不能比构建的电脑旧，所以要支持旧发行版，就在旧发行版上构建。对方的电脑还要有 Fontconfig 和显卡的 Vulkan 驱动，常见桌面发行版都自带。

## 名字、标识和图标

写在 `moonbow.json` 的 `desktop` 里，都可以省略：

```json
{
  "version": "1.2.0+7",
  "desktop": {
    "name": "我的笔记",
    "id": "com.example.notes",
    "icon": "icon.png"
  }
}
```

| 字段 | 用在哪里 | 不写时 |
|---|---|---|
| `name` | macOS 的应用名和 `.app` 文件名；Windows 任务管理器和文件属性里的名字 | 应用名 |
| `id` | macOS 的 Bundle ID，只用字母、数字、连字符和点 | `com.example.<应用名>`，构建时有警告 |
| `icon` | macOS 的应用图标，Windows 的程序、窗口和托盘默认图标。正方形 PNG，边长至少 256，建议 1024 | 系统的默认图标 |

- `mb create --org com.example` 会替新应用写好 `id`。
- 发布后不要再改 `id`：没有另外设置[应用标识](storage.md#应用标识)的 macOS 应用用它决定数据放在哪里。
- 版本号取自 `version`，写进 macOS 的 `Info.plist` 和 Windows 的文件属性。
- Linux 的图标由安装包里的 `.desktop` 文件指定，`mb build` 不生成。

## 签名

### macOS

产物是 ad-hoc 签名，在本机能直接打开。别人从网上下载后，系统会拦住它。公开分发需要 Apple 开发者账号，用 Developer ID 重新签名，再提交公证：

```sh
app="_build/macos/release/我的笔记.app"
codesign --force --options runtime --timestamp --sign "Developer ID Application: 你的名字 (TEAMID)" "$app"
ditto -c -k --keepParent "$app" notes.zip
xcrun notarytool submit notes.zip --keychain-profile notary --wait
xcrun stapler staple "$app"
ditto -c -k --keepParent "$app" notes.zip      # 公证信息写进了 .app，重新压缩再分发
```

`notary` 是先用 `xcrun notarytool store-credentials notary` 存好的登录信息。

### Windows

没有签名的程序，别人第一次运行时 SmartScreen 会提示风险。有代码签名证书时，对 `<应用名>.exe` 运行 `signtool sign /fd SHA256 /tr <时间戳服务器> /td SHA256`。

`mb build` 不做安装包。Windows 可以用 Inno Setup 或 MSIX，Linux 可以用 AppImage、Flatpak 或发行版自己的格式，把产物目录整个放进去。

Windows 应用如果导入了带 `moonbow-plugin.json` 的插件（`windows.plugin`/`windows.sources`），`mb build` 会先用当前 MSVC 环境把生成的 `GeneratedWindowsPlugins.c` 和插件 C 源编译成目标文件，再经 `_LINK_` 链接进 exe；include 路径包含框架 `include/`、`_build/moonbow/windows/` 和插件源码目录。没有 Windows 插件的应用不受影响（`@channel` 保持 `unavailable`）。见[插件](plugins.md#54-windows)。

## 用 GitHub Actions 构建三个系统

存成应用仓库的 `.github/workflows/desktop.yml`。推送 `v` 开头的标签，或者在 Actions 页面手动运行，三个系统各构建一份，在运行结果的 Artifacts 里下载。

```yaml
name: desktop
on:
  push:
    tags: ["v*"]
  workflow_dispatch:

permissions:
  contents: read

env:
  SDL_VERSION: 3.4.22

jobs:
  build:
    strategy:
      fail-fast: false
      matrix:
        include:
          - { name: macos, os: macos-latest }
          - { name: windows, os: windows-latest }
          - { name: linux, os: ubuntu-26.04 }
    runs-on: ${{ matrix.os }}
    steps:
      - uses: actions/checkout@v7

      - name: 安装 MoonBit
        if: runner.os != 'Windows'
        run: |
          curl -fsSL https://cli.moonbitlang.com/install/unix.sh | bash
          echo "$HOME/.moon/bin" >> "$GITHUB_PATH"

      - name: 安装 MoonBit（Windows）
        if: runner.os == 'Windows'
        shell: pwsh
        run: |
          irm https://cli.moonbitlang.com/install/powershell.ps1 | iex
          "$env:USERPROFILE\.moon\bin" >> $env:GITHUB_PATH

      - name: 安装 Linux 依赖
        if: runner.os == 'Linux'
        run: |
          sudo apt-get update
          sudo apt-get install -y libsdl3-dev libfontconfig-dev

      - name: 构建
        if: runner.os != 'Windows'
        run: |
          moon update
          moon install xlz-star/moonbow-cli/cmd/mb
          mb build

      - name: 构建（Windows）
        if: runner.os == 'Windows'
        shell: cmd
        run: |
          for /f "usebackq delims=" %%i in (`"%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe" -latest -property installationPath`) do call "%%i\VC\Auxiliary\Build\vcvars64.bat" || exit /b 1
          curl -L --fail -o "%RUNNER_TEMP%\sdl.zip" https://github.com/libsdl-org/SDL/releases/download/release-%SDL_VERSION%/SDL3-devel-%SDL_VERSION%-VC.zip || exit /b 1
          %SystemRoot%\System32\tar.exe -xf "%RUNNER_TEMP%\sdl.zip" -C "%RUNNER_TEMP%" || exit /b 1
          set "SDL3_DIR=%RUNNER_TEMP%\SDL3-%SDL_VERSION%"
          moon update || exit /b 1
          moon install xlz-star/moonbow-cli/cmd/mb || exit /b 1
          mb build || exit /b 1
          %SystemRoot%\System32\tar.exe -a -cf app-windows.zip -C _build\windows\release .

      # 直接上传目录会丢掉可执行权限，先自己压缩
      - name: 压缩 macOS 应用
        if: runner.os == 'macOS'
        run: ditto -c -k --keepParent _build/macos/release/*.app app-macos.zip

      - name: 压缩 Linux 应用
        if: runner.os == 'Linux'
        run: tar czf app-linux.tar.gz -C _build/linux/release .

      - uses: actions/upload-artifact@v7
        with:
          name: ${{ matrix.name }}
          path: app-*
          if-no-files-found: error
```

- `macos-latest` 是 Apple 芯片，构建出的应用不能在 Intel Mac 上运行。要支持 Intel，在 `matrix` 里再加一行 `{ name: macos-intel, os: macos-26-intel }`。
- Ubuntu 26.04 的软件源才有 SDL 3.4。要在更旧的 Ubuntu 上构建，得先从源码编译 SDL3。
- 签名用的证书和密码放在仓库的 Secrets 里，不要写进配置文件。

这份配置检查过语法，其中 Windows 的编译和压缩命令在一台 Windows 电脑上运行过，还没有在 GitHub 上完整跑过。

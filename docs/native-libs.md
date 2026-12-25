# 接入 C 库

应用要用自己编译的 C、Go、Rust 库时看这一页：怎样声明接口，怎样把各平台的静态库链接进应用。只用系统自带的库时，写[插件清单](plugins.md#4-清单格式)的 `libs`、`frameworks` 就够了。

## 目录

下面以一个叫 `greet` 的库为例。库按平台、按目标各编译一份，放在应用目录里任意位置：

```
my-app/
├── greet/
│   ├── moon.pkg
│   ├── greet.mbt             声明 C 接口
│   └── moonbow-plugin.json   各平台链接哪个库
├── native/
│   ├── macos/libgreet.a
│   ├── linux/libgreet.a
│   ├── windows/greet.lib
│   ├── android/arm64-v8a/libgreet.a
│   ├── android/x86_64/libgreet.a
│   ├── ios/iphoneos/libgreet.a
│   ├── ios/iphonesimulator/libgreet.a
│   └── ohos/arm64-v8a/libgreet.a
├── app/
└── main/
```

## 声明要链接的库

在声明 C 接口的那个包里放一份 `moonbow-plugin.json`。`static_libs` 列出静态库，路径从这个包的目录算：

```json
{
  "macos": { "static_libs": ["../native/macos/libgreet.a"], "frameworks": ["Security"] },
  "linux": { "static_libs": ["../native/linux/libgreet.a"], "libs": ["resolv"] },
  "windows": { "static_libs": ["../native/windows/greet.lib"] },
  "android": { "static_libs": ["../native/android/{target}/libgreet.a"] },
  "ios": { "static_libs": ["../native/ios/{target}/libgreet.a"] },
  "ohos": { "static_libs": ["../native/ohos/{target}/libgreet.a"] }
}
```

- `{target}` 换成正在编译的目标：Android 和鸿蒙是 `arm64-v8a`、`x86_64`，iOS 是 `iphoneos`（真机）、`iphonesimulator`（模拟器）。
- 库依赖的系统库写在同一平台的 `libs`、`frameworks` 里。Windows 没有这两个字段，在 C 里写 `#pragma comment(lib, "advapi32")`。
- 只写用到的平台。文件必须在这个包所属的模块目录里，后缀是 `.a` 或 `.lib`。
- 应用自己的包不用写 `moonbow` 版本范围，发布到 mooncakes 的插件要写。

入口包（`main`、`cmd/*`）直接或间接导入这个包，`mb run`、`mb build`、`mb test` 就会带上对应的库。第一次加入后运行 `mb plugins`，把更新过的 `moonbow.plugins.lock` 一起提交，否则 release 构建会停下来要求确认。

重新编译库之后照常构建即可：mb 发现库的大小或修改时间变了，就重新链接。

## 声明 C 接口

```c
// 返回完整长度，不含结尾的 0；out 不够大时不写。
int32_t greet_text(const char *name, char *out, int32_t cap);
```

```moonbit
///|
#borrow(name, out)
extern "C" fn greet_text(
  name : Bytes,
  out : FixedArray[Byte],
  capacity : Int32,
) -> Int32 = "greet_text"

///|
pub fn text(name : String) -> String {
  let buf = @buffer.Buffer()
  buf.write_string_utf8(name)
  buf.write_byte(0)
  let name = buf.to_bytes()
  let mut out : FixedArray[Byte] = FixedArray::make(256, 0)
  let mut length = greet_text(name, out, out.length())
  if length >= out.length() {
    out = FixedArray::make(length + 1, 0)
    length = greet_text(name, out, out.length())
  }
  @utf8.decode_lossy(Bytes::from_array(out[:length])[:])
}
```

- **传入文字**：MoonBit 的 `String` 是 UTF-16，不能直接当 `char *`。先编码成 UTF-8，末尾补一个 0，用 `Bytes` 传。
- **取回文字**：由 MoonBit 准备缓冲区，C 写进去并返回长度。C 函数直接返回 `char *` 时，MoonBit 没有对应的类型接收。
- **`#borrow`**：C 只在调用期间使用这些参数时加上，运行时不会提前或重复释放。C 要留着以后用的数据，先复制一份。
- **线程**：C 的工作线程不能直接调用 MoonBit。用 `background` 包的消息流把结果送回主线程，头文件是 `<moonbow/background.h>`。

## 编译各平台的库

| 平台 | 编译器和参数 |
|---|---|
| Android | `$NDK/toolchains/llvm/prebuilt/<本机>/bin/aarch64-linux-android29-clang -fPIC`，打包用同目录的 `llvm-ar`；x86_64 换成 `x86_64-linux-android29-clang` |
| iOS 真机 | `xcrun --sdk iphoneos clang -target arm64-apple-ios16.0 -isysroot "$(xcrun --sdk iphoneos --show-sdk-path)"` |
| iOS 模拟器 | `xcrun --sdk iphonesimulator clang -target arm64-apple-ios16.0-simulator -isysroot "$(xcrun --sdk iphonesimulator --show-sdk-path)"` |
| 鸿蒙 | `$DEVECO_SDK_HOME/default/openharmony/native/llvm/bin/clang --target=aarch64-linux-ohos --sysroot=$DEVECO_SDK_HOME/default/openharmony/native/sysroot -fPIC` |
| Windows | 在 Visual Studio 的开发者命令行里用 `cl /c`、`lib /out:greet.lib` |

Android 和鸿蒙最后链接成 `.so`，漏了 `-fPIC` 会在链接时报错。编译 Go（`-buildmode=c-archive`）或 Rust（`staticlib`）时，把上面的编译器和参数设给 `CC`、`CGO_CFLAGS`、`CGO_LDFLAGS` 或对应的 linker。

## 动态库

`static_libs` 不收动态库。需要用动态库时，自己把文件放进安装包，运行时再加载：

- **Android**：放在 `android/app/src/main/jniLibs/<ABI>/`，用 `System.loadLibrary` 或 `dlopen` 加载。
- **鸿蒙**：放在 `ohos/entry/libs/<ABI>/`，打包后 mb 会核对它们都在包里。
- **桌面**：和可执行文件放在一起，用 `dlopen` 或 `LoadLibrary` 按路径加载。`mb build` 不会带上它们，要自己复制进[产物](desktop-release.md#产物)；放进 macOS 的 `.app` 之后要重新签名。

## 不用 mb 时

直接用 `moon build` 时没有 `static_libs`，要在入口包的 `moon.pkg` 里写链接参数：

```moonbit
options(
  link: { "native": { "cc-link-flags": "native/macos/libgreet.a -framework Security" } },
)
```

- 值是一个字符串，写成数组会报 `invalid link`。
- 路径从运行 `moon` 的目录算，在应用根目录运行。
- 同一份参数用于所有桌面系统，只适合单个平台。
- moon 不检查库的内容。重新编译库之后，先 `touch` 入口包的 `moon.pkg`，否则链接的还是旧库。

## 已验证的范围

同一个 C 静态库：

- macOS、Android（arm64-v8a）、iOS 模拟器、鸿蒙（arm64-v8a）：用 mb 打出 release 产物，确认库已经链接进去；macOS 上还确认了库变化后自动重新链接。没有在手机上运行过。
- Linux（WSL 2 上的 Arch）、Windows 11（MSVC）：用同样的链接参数编译命令行程序，运行结果正确。没有打过完整的应用。

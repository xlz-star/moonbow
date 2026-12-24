name = "xlz-star/moonbow"

version = "0.10.0"

readme = "README.md"

repository = "https://github.com/xlz-star/moonbow"

license = "Apache-2.0"

keywords = [
  "moonbow",
  "gpui",
  "gui",
  "ui",
  "gpu",
  "wgpu",
  "macos",
  "windows",
  "linux",
  "ios",
  "android",
  "harmonyos",
]

description = "Moonbow is a GPUI-style, GPU-accelerated UI framework written in MoonBit for macOS, Windows, Linux, iOS, Android, HarmonyOS NEXT and the web."

preferred_target = "native"

import {
  "xlz-star/editing@0.1.0",
  "justjavac/dialog@0.1.4",
  "Milky2018/windowing@0.1.2",
  "Milky2018/wgpu_mbt@0.16.2",
  "Milky2018/moon_swash@0.2.0",
  "Milky2018/moon_zeno@0.1.6",
  "Milky2018/moon_skrifa@0.2.0",
  "Milky2018/moon_accesskit@0.4.4",
  "Milky2018/svg@0.6.0",
  "moonbitstack/moonimage@0.2.1",
  "moonbitlang/x@0.5.9",
  "moonbit-community/clipboard@0.1.14",
  "moonbit-community/unicode-segmentation@0.8.1",
  "moonbit-community/unicode-data@0.8.1",
  "moonbit-community/yaml@0.0.10",
  "moonbitstack/moonmd@0.2.1",
  "moonbitstack/moonhttp@0.16.1",
  "moonbit-community/piediff@0.1.2",
  "bobzhang/codemirror-lang@0.1.1",
}

// 平台后端和原生库链接参数由 build.js 选择。

options(
  "--moonbit-unstable-prebuild": "build.js",
)

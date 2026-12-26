# 键位表和文本编辑：多键序列、来源优先级、松键、键盘布局、中文按词移动、滚动条淡入淡出

## 1. 多键序列绑定

写法和 GPUI 一样，一个绑定里用空白隔开几个按键：

```moonbit
app.bind_keys([
  KeyBinding::new("cmd-k cmd-s", open_keymap, context="Workspace"),
  KeyBinding::new("g g", scroll_to_top, context="Editor"),
])
```

`KeyBinding` 的 `keystroke` 是序列的第一个按键，`follow_up` 是后面的按键，`keystrokes()` 返回全部，
`is_sequence()` 判断是不是序列。单键绑定的 `keystroke` 就是它的按键，`follow_up` 为空，原有代码不用改。
没有单独的按键解析入口时可以用 `Keystroke::parse_sequence("cmd-k cmd-s")`（写错中止）。

### 按键怎么走

每次 `Window::dispatch_key_down` 先把“已挂起的按键 + 这次按键”拿去匹配（语义对照 GPUI 的
`Keymap::bindings_for_input` 和 `Window::dispatch_key_event`）：

| 情况 | 结果 |
|---|---|
| 还有更长的、生效的绑定以它为前缀 | 进入（或继续）**挂起**；这次按键被吃掉，`on_key_down` 和文本输入框都看不到它 |
| 整体匹配到绑定 | 按优先级分发动作，挂起清空 |
| 都不是 | 序列走不通：挂起的按键**按原样重放**，当前按键照常处理 |

重放的顺序和 GPUI 的 `replay_pending_input` 一致：先试这些按键自己整体能匹配的最长绑定的动作，没人处理就
当普通按键交给焦点路径上的 `on_key_down` 监听者，再没人处理且是可打印字符（没有 Ctrl、Cmd）就插入获得焦点的
文本输入框。Tab、Escape 这类默认行为不重放。所以在输入框里绑 `j k`，按 `j` 后按 `a`，输入框得到 `ja`，字符顺序不变。

走不通后剩下的按键重新匹配：`a b` 和 `c d` 两个序列，按 `a c d`，`a` 被重放，`c d` 触发第二个。

### 超时

挂起的序列等了 1 秒还没有后续按键，就把挂起的按键重放出来（自己整体能匹配的最长绑定先触发，字符打进输入框，其余当普通
按键）；序列每前进一步重新计时。时间用 `App::set_pending_input_timeout(ms)` 改，`App::pending_input_timeout()` 读取。
哪些挂起会计时由 `App::set_pending_input_timeout_policy` 决定（`PendingInputTimeout`）：

- `Always`（默认）：每次挂起都计时，GPUI 早期的行为；
- `WhenNeeded`：GPUI 现在的行为，只在挂起的序列自己也是完整绑定（`g` 和 `g g` 同时绑定，超时触发短绑定）、或者
  挂起的最后一个按键能打出字符且有文本输入框等着（超时后字符进输入框）时才计时，一旦需要，序列前进时也需要。
  `cmd-k` 这种没有文字含义、也没有单独绑定的前缀一直等下一个键，和 VS Code 的和弦键一样。

按下不匹配的键时立即按上面的规则重放。焦点变化（`Window::focus` / `blur`）会丢弃挂起的序列，不重放，也不会在超时后重放。

两个绑定冲突时，后登记的优先：先登记 `ctrl-k ctrl-s`、后登记 `ctrl-k`，按 `ctrl-k` 立即触发后者，不挂起；
顺序反过来则挂起。

### 查询挂起状态

```moonbit
window.pending_keystrokes()      // Array[Keystroke]，没有挂起时为空
window.has_pending_keystrokes()
window.possible_next_bindings()  // 接着按哪些键会触发绑定，优先的在前（GPUI 的 possible_next_bindings_for_input）
window.clear_pending_keystrokes()
window.observe_pending_input((window, app) => ...)  // 开始、前进、走完、走不通、超时、放弃时调用，返回 Subscription
```

挂起状态变化时窗口会 `refresh()`，状态栏视图在 `observe_pending_input` 的回调里读 `pending_keystrokes()` 并
`cx.notify()` 即可显示“(cmd-k) 等待下一个按键……”。

### 宿主（平台层）要做的

不需要新接口。超时用 `App::after` 的定时器实现，宿主已经按 `App::next_timer_at` 设置唤醒时间、在循环里
调用 `App::poll_background`（`platform/run.mbt`、`platform/sdl.mbt`）。测试里用假时钟：`app.set_clock` 之后推进时间并
`app.poll_background()`（`Tester::pump` 已经这样做）。

## 2. 绑定来源优先级和 Unbind

### 来源

每个绑定带来源 `KeyBindingSource`（对应 GPUI 的 `KeyBindingMetaIndex`）：

| 来源 | 用途 |
|---|---|
| `Framework` | 框架自带键位：输入框的方向键、复制粘贴等（`App::new` 登记），最弱 |
| `Base` | 基础键位：应用提供的键位方案（Vim、Emacs 预设） |
| `User` | 应用代码或用户配置，最强，`KeyBinding::new` 的默认来源 |

`KeyBinding::new(keys, action, context?, source?)` 或 `binding.with_source(source)` 指定来源；
`app.bind_keys(bindings, source=Base)` 把整批绑定按这个来源登记。

同一个键有几个绑定时的优先级：**深度 → 来源 → 登记顺序**。

1. 深度：和以前一样，焦点路径上上下文谓词生效的最深层数，没有上下文的绑定算在最深处；
2. 同一深度里来源强的盖过弱的，**不论登记顺序**（用户的绑定先于组件库登记也照样赢）；
3. 来源相同时后登记的优先。

深度仍然先于来源：框架自带的、更靠近焦点的上下文绑定，盖过用户在外层上下文的绑定。

### 取消绑定

两种，都按按键序列和上下文谓词定位：

- `no_action()`（GPUI 的 `NoAction`）：盖住同一个键上排在它后面的、来源不比它强的绑定。基础键位里的
  `NoAction` 禁不掉用户自己的绑定，用户的 `NoAction` 能禁掉框架自带的。用 `NoAction` 做结构性屏蔽（挡住外层的
  同名键）时保持默认的 `User` 来源；
- `unbind(action)`（GPUI 的 `Unbind`）：`KeyBinding::new("x", unbind(save))` 只取消 `save` 在这个键上的绑定，
  同一个键上别的动作照常。`Unbind` 要比被取消的绑定优先才有效（登记在它后面，或来源更强），和多键序列一起用
  时按整个序列取消，前缀的其他序列不受影响。取消了某个序列的全部后续之后，前缀不再挂起。

```moonbit
app.bind_keys(vim_keys, source=Base)
app.bind_keys([
  KeyBinding::new("g g", unbind(scroll_to_top)),      // 用户取消基础键位里的 g g
  KeyBinding::new("cmd-k cmd-s", no_action()),        // 用户禁掉这个序列
])
```

### 反查

`Window::binding_for_action`、`binding_for_action_in`、`App::binding_for_action_in_context`、`App::bindings_for_action`
都按上面的规则：只报告按这个键序列真会触发它的绑定，被别的绑定、`NoAction`、`Unbind` 盖住的不报告；多个绑定里来源强的、
后登记的排在前面。序列绑定返回完整的 `KeyBinding`，`keystrokes()` 取全部按键。

`kit` 里 `Kbd::from_binding`、`PopupMenu` 的快捷键提示目前只取绑定的第一个按键（`keystroke`），序列绑定显示
不全，需要的话用 `keystrokes()` 取全部。kit 自己的键位保持默认的 `User` 来源：弹出框内容用 `no_action()` 挡住外层
对话框的回车，这是结构性的屏蔽，不能被来源更强的应用绑定穿透，所以不能标成 `Framework`。

## 3. 按下、重复和松开

| 方法 | 阶段 |
|---|---|
| `Div::capture_key_down`、`Div::capture_key_up` | 捕获：从外向内，先于冒泡 |
| `Div::on_key_down`、`Div::on_key_up` | 冒泡：从内向外 |

都在焦点路径上分发，`window.stop_propagation()` 停止。按下先匹配按键绑定，被绑定处理掉的不再交给 `capture_key_down`、
`on_key_down`；松开没有绑定，不管按下被谁处理了都会分发。

```moonbit
div()
  .track_focus(handle)
  .on_key_down((event, _, app) => {
    if event.keystroke.key == "space" && !event.is_held { start_talking(app) }
  })
  .on_key_up((event, _, app) => {
    if event.keystroke.key == "space" { stop_talking(app) }
  })
```

- 按住不放时系统反复送按下，`is_held` 为真；松开只有一次。iOS 不送重复的按下。
- 松开和按下成对：没有送到过按下的键，松开也不送。`KeyUpEvent` 的键名、字符和按下时相同，修饰键是松开时的状态。
- 松开交给松开那一刻的焦点路径。按住期间焦点移到别的元素上，由新的焦点元素收到；要保证收得到，监听者放在外层。
- 窗口失去键盘焦点时系统不再送松开，框架在窗口变成非活动之前替所有按着的键补发。漏掉松开又重新按下时，先补上次的松开。
- 单独按下、松开修饰键没有事件，用 `Window::modifiers` 查询。

**输入法**：组字期间的按键由输入法处理，不产生按下，也就没有松开。组字之前就按着的键，松开照常送到。软键盘的按键按下之后
马上松开。

宿主收到系统的松开时调用 `Window::dispatch_key_up`，多送无害；没有松开的按键用 `Window::dispatch_soft_key`；知道系统不会再送
时调用 `Window::release_keys`（浏览器在 macOS 上按着 Cmd 时不送其他键的松开）。

## 4. 键盘布局和物理键位

`Keystroke::key` 是当前布局下的字符，绑定按它匹配：法语键盘上 `cmd-a` 是标着 A 的键，不是美式 A 的位置。要按 Shift 才打得出
的符号按打出来的字符匹配：德语键盘上 `cmd-/` 就是 Cmd+Shift+7。

打不出拉丁字母的布局（俄语、希腊语、希伯来语……）上，带 Ctrl、Alt 或 Cmd 的字母键没有绑定按实际字符对得上时，再按它在美式键盘上
的位置匹配一次：`cmd-я` 触发 `cmd-z`。直接写了 `cmd-я` 的绑定优先。没按修饰键是在打字，不换。

和位置有关、不管字符是什么的绑定（游戏的 WASD、数字行上面的键）把键位写在方括号里，和 VS Code 的写法相同：

```moonbit
KeyBinding::new("cmd-[Backquote]", toggle_terminal)
KeyBinding::new("[KeyW]", forward, context="Game")
```

键位名是网页的 `KeyboardEvent.code`（`KeyZ`、`Digit1`、`BracketLeft`、`NumpadEnter`），写错时中止。监听者从
`event.keystroke.code` 读到这次按的键位，软键盘为 `None`。菜单和提示里显示它在美式键盘上的键名。

```moonbit
app.keyboard_layout()                                  // KeyboardLayout? { id, name }
app.observe_keyboard_layout((layout, app) => ...)      // 用户切换布局时调用
```

| 平台 | `id` |
|---|---|
| macOS | `com.apple.keylayout.German`；用着输入法时是它底下的布局 |
| Windows | `00000407` |
| Linux X11 | `de`、`de(nodeadkeys)` |
| Linux Wayland | 和 `name` 相同（`German`） |
| 浏览器、iOS、Android、鸿蒙 | 平台不提供，返回 `None` |

浏览器里 Firefox、Safari 不提供布局的字符表，按着 Shift 或 Alt 时符号键的 `key` 按美式键盘取；`key_char` 始终是实际打出的字符。

## 5. 中文按词移动

UAX #29 把每个汉字切成一段，Option（Ctrl）+ 方向键会一个字一个字地走。现在文本输入框的词边界
（`TextInput` 的按词移动 / 扩选、按词删除、双击选词）里，连续的汉字按词典重新切成词：

```
我们今天去北京大学   →   我们 | 今天 | 去 | 北京大学
今天天气很好，我们去北京大学。   →   今天 | 天气 | 很 | 好 | ， | 我们 | 去 | 北京大学 | 。
我们用Moonbit开发界面   →   我们 | 用 | Moonbit | 开发 | 界面
```

Option-右方向键依次停在词尾，Option-左方向键停在词头，双击选中点击处所在的整个词，Option-退格删到词头。
非汉字（拉丁字母、数字、标点、空白、假名）的切分不变，仍是 UAX #29；标点把连续的汉字隔成几段，各段分别切词；
中英混排时英文单词和汉字词互不吞并。

### 算法和词典

代码在 `ui/cjk_words.mbt`，算法和 jieba 的精确模式一致，但没有隐马尔可夫的未登录词识别：

1. 词典里的词在连续汉字里连成有向无环图（每个位置往后能接哪些词，单字永远可以）；
2. 从右往左动态规划，选总概率最大的切法（词的概率 = 词频 / 总词频，取对数相加），概率相同取更长的词；
   词典里没有的单字按词频 1 算。

mooncakes 注册表里的 `colmugx/jieba`（Apache-2.0，内嵌 jieba 词典）不适合直接依赖：内嵌词典和隐马尔可夫参数合计
约 7.5 MB，超过体积预算，而且要给框架加一个运行时依赖；`ppyq882/moonnlp` 是 wasm-gc 优先的通用 NLP 库，同样偏重。
所以框架自带一份精简词表 `ui/cjk_dict_data.mbt`：

- **来源**：jieba v0.42.1 的 `jieba/dict.txt`（https://github.com/fxsjy/jieba）；
- **许可**：jieba 是 MIT 许可（Copyright (c) 2013 Sun Junyi），可以再分发，要求保留版权声明和许可声明，
  已完整放在数据文件开头；
- **筛选**：只留全是汉字、不超过 8 个字、词频不低于 20 的词，共 79684 个，概率分母仍用原词典 60101967 的词频总和；
- **体积**：数据文件 694 KB（1 MB 以内），第一次遇到连续两个以上汉字时才解析（调试构建约 28 ms，之后常驻内存）。

重新生成（改阈值、换词典版本）：

```
deno run --allow-read --allow-write scripts/gen_cjk_dict.ts <jieba 的 dict.txt> ui/cjk_dict_data.mbt
```

输出和 `moon fmt` 之后的文件逐字节一致。

### 局限

- 词典外的词（人名、新词）会按单字或更短的已知词切开；
- 只处理基本区、扩展 A、兼容区的汉字和 々、〇，基本平面以外的汉字、日文假名、韩文保持 UAX #29；
- 词边界每次按词操作时对整段文本重新计算（UAX #29 本来也是这样），1.1 万字的中文文本一次约 10 ms（调试构建）。

## 6. 滚动条淡入淡出

覆盖式滚动条（`Div::overflow_y_scroll` / `overflow_x_scroll` 和 `List` 画的滑块）改成 macOS 风格：

| 状态 | 表现 |
|---|---|
| 平时 | 不显示（不画滑块，也不请求帧） |
| 内容滚动（滚轮、触摸、拖动滑块、`scroll_to`、键盘……任何改偏移的途径） | 120 ms 淡入 |
| 停止滚动 | 保持完全显示 1 秒，然后 250 ms 淡出 |
| 鼠标停在滚动条区域（容器右边缘 / 底边缘 16 像素宽的一条）里，或者正在拖动滑块 | 一直显示；离开、松开后再停留 1 秒 |
| 淡出到一半又滚动 | 从当前的不透明度接着淡入 |
| 系统“减少动态效果”（`App::reduce_motion`） | 不渐变：滚动时直接完全显示，停止 1 秒后直接消失 |

纵向和横向滑块共用一个不透明度。第一次绘制只记下偏移，不算滚动；内容放得下时没有滑块，也不请求帧。
隐藏着的滑块仍然可以按住拖动（悬停会先让它显示出来）。

滑块的颜色跟着继承到的文字颜色走：文字是深色时用半透明的黑，是浅色时用半透明的白，拖动时更浓。深色界面在根元素上设了
浅色的 `text_color` 就够了，局部换了底色的滚动容器把 `text_color` 设在自己或外层元素上。

### 常显模式

`App::set_scrollbar_visibility(Always)` 让滑块一直完全显示，不渐变、不请求帧（macOS 系统设置里“显示滚动条：总是”，
默认 `WhenScrolling`）。平台层可以按系统设置调用；界面测试用它避免“滚动之后还有淡出动画挂着”被
`Tester` 的“测试结束时还有没完成的工作”挡住——`Tester::new` 已经设成 `Always`，要测淡入淡出的用例自己切回 `WhenScrolling`。

### 帧请求

不透明度是时间的函数，绘制时才更新状态：淡入、淡出期间每帧请求重绘（`Window::request_animation_frame`），
完全显示的停留期间只请求一次 1 秒到点的那一帧（`Window::request_frame_at`），悬停或拖动期间不请求任何帧，
淡出结束后不再请求任何帧——空闲时窗口不会被滚动条唤醒（`Window::next_frame_at()` 为 `None`）。
宿主不需要新接口，按 `next_frame_at` 唤醒即可。

### 对已有代码的影响

画面里的滑块不再常驻，离屏截图和依赖“滑块一直在场景里”的断言需要先滚动、再推进假时钟（`app.set_clock`）等淡入完成。
本次已经更新了 `layout_test.mbt`、`scroll_x_test.mbt`、`list_test.mbt` 里三个断言滑块的用例，滑块的位置和显隐时间线
在 `scrollbar_fade_test.mbt`。

// Moonbow 的浏览器运行时：加载 wasm，把页面事件（鼠标、键盘、输入法、触摸、剪贴板、
// 拖放、系统偏好）交给 MoonBit 一侧的 `@web.run`，把一帧的绘制命令交给 WebGPU 或
// Canvas2D 渲染器，并维护隐藏的输入框和读屏用的 DOM 语义镜像。
//
// 用法见 docs/host-web.md：
//
//   import { start } from "./moonbow.js";
//   await start({ wasm: "app.wasm", canvas: "#moonbow" });
//
// MoonBit 一侧没有 JS 的概念，所有跨边界的数据都是数字和字符串；大块的二进制数据按
// 每个 UTF-16 码元 16 位打成字符串（见 internal/jsbridge）。

import { SystemGlyphs } from "./glyphs.js";
import { httpImports } from "./http.js";
import { websocketImports } from "./websocket.js";
import { Workers } from "./workers.js";

// 渲染命令里的图元种类，和 web/render.mbt 的 KIND_* 一致。
export const KIND = {
  QUAD: 0,
  SHADOW: 1,
  SPRITE: 2,
  PATH_SPRITE: 3,
  POLY_SPRITE: 4,
  IMAGE: 5,
  BACKDROP: 6,
  BACKDROP_SHAPE: 7,
  GRADIENT_QUAD: 8,
  GRADIENT_SPRITE: 9,
  PATH: 10,
};

// 图层和背景模糊，和 web/render.mbt 的 EFFECT_* 一致。
export const EFFECT = { BEGIN_LAYER: 0, END_LAYER: 1, BACKDROP: 2 };

/** 隐藏输入框的默认名字；读屏镜像会把它换成正在编辑的文本框的名字。 */
export const INPUT_LABEL = "Moonbow text input";

// 事件种类，和 web/host.mbt 的 EV_* 一致。
const EV = {
  FRAME: 0,
  RESIZE: 1,
  MOUSE_MOVE: 2,
  MOUSE_DOWN: 3,
  MOUSE_UP: 4,
  MOUSE_LEAVE: 5,
  WHEEL: 6,
  KEY: 7,
  IME_PREEDIT: 8,
  IME_COMMIT: 9,
  IME_DELETE: 10,
  FOCUS: 11,
  SCHEME: 12,
  MOTION: 13,
  LANGUAGES: 14,
  POINTER: 15,
  TAP: 16,
  LONG_PRESS: 17,
  TOUCH_SCROLL: 18,
  DROP: 19,
  A11Y_ACTION: 20,
  A11Y_ACTIVE: 21,
  IMAGE_DONE: 22,
  TOUCH_END: 23,
  TEXT_SCALE: 24,
  RENDERER_LOST: 25,
  RENDERER_READY: 26,
  RENDERER_CONFIRMED: 27,
  CLIPBOARD_DONE: 28,
  TRANSPARENCY: 29,
  LIFECYCLE: 40,
  LINK: 41,
};

// `EV.KEY` 的修饰键位之外的位，见 host.mbt
const KEY_REPEAT = 16;
const KEY_UP = 32;
/** 按下之后马上松开：软键盘、浏览器代发的按键没有松开 */
const KEY_TAP = 64;

// 读屏镜像启用后由 a11y.js 提供（节点编号是 64 位整数，不能直接用 JSON.parse）
let parseTree = JSON.parse;

const CURSORS = ["default", "pointer", "text", "col-resize", "row-resize"];
// 软键盘布局（`inputmode`），编号和 web/host.mbt 的 `input_mode` 一致
const INPUT_MODES = ["", "numeric", "email", "url", "decimal"];
const KEYBOARD_PASSWORD = 5;
// 键盘上方至少剩这么高才把画布收短让框架重排，否则整体上移露出光标
const MIN_FITTED_HEIGHT = 200;
// 视口变化或打字后的这段时间里，画布跟着光标走
const FOLLOW_CARET_MS = 500;

// ---- 字符串打包 ----

/** `jsbridge.pack_bytes` 的逆过程：每个码元两个字节，低字节在前。 */
export function unpackBytes(text, length) {
  const units = new Uint16Array(Math.ceil(length / 2));
  const n = Math.min(units.length, text.length);
  for (let i = 0; i < n; i++) units[i] = text.charCodeAt(i);
  return new Uint8Array(units.buffer, 0, length);
}

/** `jsbridge.pack_floats` 的逆过程：每个浮点数两个码元，低 16 位在前。 */
export function unpackFloats(text, count) {
  const units = new Uint16Array(count * 2);
  const n = Math.min(units.length, text.length);
  for (let i = 0; i < n; i++) units[i] = text.charCodeAt(i);
  return new Float32Array(units.buffer);
}

/** 把字节打成 `jsbridge.unpack_bytes` 能读的字符串。 */
export function packBytes(bytes) {
  const length = bytes.length;
  const units = new Uint16Array((length + 1) >> 1);
  new Uint8Array(units.buffer).set(bytes);
  let out = "";
  const chunk = 8192;
  for (let i = 0; i < units.length; i += chunk) {
    out += String.fromCharCode.apply(null, units.subarray(i, i + chunk));
  }
  return out;
}

// ---- 键盘 ----

const NAMED_KEYS = {
  Enter: "enter",
  Tab: "tab",
  Backspace: "backspace",
  Escape: "escape",
  Delete: "delete",
  ArrowLeft: "left",
  ArrowRight: "right",
  ArrowUp: "up",
  ArrowDown: "down",
  Home: "home",
  End: "end",
  PageUp: "pageup",
  PageDown: "pagedown",
  " ": "space",
};

// 美式键盘上不带 Shift 的字符，按物理键位（`KeyboardEvent.code`）查。
const CODE_KEYS = {
  Minus: "-",
  Equal: "=",
  BracketLeft: "[",
  BracketRight: "]",
  Backslash: "\\",
  Semicolon: ";",
  Quote: "'",
  Comma: ",",
  Period: ".",
  Slash: "/",
  Backquote: "`",
  Space: "space",
};

/** 框架的按键名：不带修饰键产生的字符（`shift-1` 的按键是 `1`）。 */
export function keyName(e, layout) {
  const named = NAMED_KEYS[e.key];
  if (named) return named;
  if (/^F([1-9]|1[0-9]|2[0-4])$/.test(e.key)) return e.key.toLowerCase();
  const code = e.code || "";
  // 单个字符（含非美式键盘产生的字符）；Dead、Process、Unidentified 等不是
  const typed = [...e.key].length === 1 ? e.key.toLowerCase() : null;
  if (typed && /^[a-z]$/.test(typed)) return typed;
  // 数字行按位置取：法语键盘不按 Shift 时打出的是符号
  if (/^Digit[0-9]$/.test(code)) return code.slice(5);
  // 不受 Shift、Alt 影响的字符：没按它们时就是打出来的，按着时查布局（只有 Chromium 提供）
  const plain = e.shiftKey || e.altKey ? layout?.get(code) : typed;
  if (plain && plain > " " && plain < "\x7f") return plain;
  // 打不出拉丁字母的布局（俄语、希腊语），或者不知道布局：按美式键盘上的位置
  if (/^Key[A-Z]$/.test(code)) return code.slice(3).toLowerCase();
  if ((e.shiftKey || e.altKey) && CODE_KEYS[code]) return CODE_KEYS[code];
  return typed;
}

// ---- 剪贴板和文件 ----

/** 浏览器给网页自定义的剪贴板格式留的写法。 */
const WEB_FORMAT = "web application/";

function webFormat(name) {
  return WEB_FORMAT + name;
}

/** 浏览器里没有文件路径：给每个文件一个 blob 地址，文件名放在 # 后面。 */
function fileAddress(file) {
  return `${URL.createObjectURL(file)}#${encodeURIComponent(file.name)}`;
}

/** 图片文件的 PNG 字节，其他格式先转成 PNG。 */
async function pngBytes(file) {
  let blob = file;
  if (file.type !== "image/png") {
    const bitmap = await createImageBitmap(file);
    const canvas = new OffscreenCanvas(bitmap.width, bitmap.height);
    canvas.getContext("2d").drawImage(bitmap, 0, 0);
    bitmap.close();
    blob = await canvas.convertToBlob({ type: "image/png" });
  }
  return new Uint8Array(await blob.arrayBuffer());
}

// ---- 渲染器 ----

/** 选定渲染后端。`create` 在同一块画布上再建一个同样的渲染器，出错后重建用。 */
async function chooseRenderer(canvas, options, log) {
  const wanted = options.renderer;
  if (wanted !== "canvas2d") {
    try {
      const { createGpuRenderer } = await import("./gpu.js");
      const source = await (await fetch(options.shaders)).text();
      const create = () => createGpuRenderer(canvas, source);
      return { kind: 1, name: "webgpu", renderer: await create(), create };
    } catch (error) {
      log(`WebGPU 不可用，改用 Canvas2D：${error.message ?? error}`);
      if (wanted === "webgpu") throw error;
    }
  }
  const { createCanvasRenderer } = await import("./canvas.js");
  const create = () => createCanvasRenderer(canvas);
  return { kind: 2, name: "canvas2d", renderer: create(), create };
}

// ---- 启动 ----

/**
 * 启动应用。
 *
 * @param {object} options
 * @param {string} [options.wasm="app.wasm"] wasm 文件地址
 * @param {string|HTMLCanvasElement} [options.canvas="#moonbow"] 画布
 * @param {"auto"|"webgpu"|"canvas2d"} [options.renderer="auto"] 渲染后端；也可以用地址里的
 *   `?renderer=canvas2d` 指定
 * @param {string[]|string} [options.fonts="fonts/fonts.json"] 字体文件地址的列表，或一个列出
 *   字体文件名的 JSON 清单；第一个是默认字体，族名带 Mono 的是等宽字体
 * @param {string|false} [options.assets="moonbow_assets/manifest.json"] 应用资源清单的地址。启动 wasm
 *   之前取回清单里的全部文件，MoonBit 一侧才能同步读取；清单不存在（404）按没有资源处理，任何
 *   一个文件取不到都会报错并停止启动。`false` 时不加载
 * @param {string} [options.shaders="shaders.wgsl"] WGSL 着色器地址（`scripts/web.sh` 从
 *   gpu/shaders.mbt 提取）
 * @param {boolean|"auto"} [options.accessibility="auto"] 读屏镜像：`auto` 时页面里放一个
 *   屏幕阅读器能找到的“启用无障碍”按钮，激活后才生成；也可以用地址里的 `?a11y=1`
 * @returns {Promise<Host>}
 */
export async function start(options = {}) {
  const params = new URLSearchParams(globalThis.location?.search ?? "");
  const opts = {
    wasm: "app.wasm",
    canvas: "#moonbow",
    renderer: params.get("renderer") ?? "auto",
    fonts: "fonts/fonts.json",
    assets: "moonbow_assets/manifest.json",
    shaders: "shaders.wgsl",
    accessibility: params.get("a11y") === "1" ? true : "auto",
    log: (message) => console.warn(`Moonbow: ${message}`),
    ...options,
  };
  const canvas =
    typeof opts.canvas === "string" ? document.querySelector(opts.canvas) : opts.canvas;
  if (!canvas) throw new Error(`找不到画布 ${opts.canvas}`);
  const host = new Host(canvas, opts);
  await host.boot();
  return host;
}

export class Host {
  constructor(canvas, options) {
    this.canvas = canvas;
    this.options = options;
    this.entry = null;
    // 出错之后、重建好之前是 null
    this.renderer = null;
    this.createRenderer = null;
    // 重建之后还没确认画出第一帧的渲染器
    this.unconfirmed = null;
    this.rendererKind = 0;
    this.rendererName = "none";
    this.fonts = [];
    // 应用资源：清单原文，以及清单里的位置到内容
    this.assetManifest = "";
    this.assets = new Map();
    this.cssWidth = 0;
    this.cssHeight = 0;
    this.dpr = 1;
    // 应用改写地址栏以后，相对地址仍按打开页面时的位置算
    this.baseUrl = document.baseURI;
    // 页面正在关闭，不会再回来
    this.leaving = false;
    this.framePending = false;
    this.wakeTimer = null;
    this.clipboard = "";
    // 最近一次写入或粘贴的内容，各种格式
    this.contents = null;
    // navigator.platform 虽然标注为过时，但所有浏览器都还在提供，而且 CDP 的 UA 覆盖
    // 可以改它；userAgentData 只在 Chromium 里有。
    this.apple = /mac|iphone|ipad|ipod/i.test(
      navigator.platform || navigator.userAgentData?.platform || "",
    );
    this.touchPrimary = matchMedia("(pointer: coarse)").matches;
    this.imeEnabled = false;
    this.composing = false;
    // 键盘弹出时画布原来的内联高度，见 `fitKeyboard`
    this.unfitted = null;
    // 正在输入的光标（画布坐标）、画布为露出它上移了多少、跟随到什么时候
    this.caret = null;
    this.shift = 0;
    this.followCaretUntil = 0;
    this.background = "";
    // 触屏上软键盘被收起了（轻点空白、键盘上的“完成”）。之后只有轻点能把它弹回来：
    // iOS 上光标位置变化、读屏镜像更新引起的 `focus()` 也会弹键盘
    this.keyboardDismissed = false;
    // 组字中途失焦，见 `installTextarea`
    this.blurredComposing = false;
    this.a11yMirror = null;
    this.glyphs = new SystemGlyphs();
    // 编译好的 wasm，工作端用它再实例化一份
    this.module = null;
    this.workers = new Workers(
      () => this.module,
      () => ({ apple: this.apple, languages: this.languages() }),
      () => this.requestFrame(),
    );
    this.stats = { frames: 0, lastFrameMs: 0, totalFrameMs: 0, maxFrameMs: 0 };
  }

  log(message) {
    this.options.log(message);
  }

  async boot() {
    const { canvas, options } = this;
    canvas.tabIndex = 0;
    canvas.style.touchAction = "none";
    canvas.style.outline = "none";
    canvas.setAttribute("role", "application");
    canvas.setAttribute("aria-label", document.title || "Moonbow");
    const assets = options.assets === false ? null : this.loadAssets(options.assets);
    [this.fonts] = await Promise.all([this.loadFonts(options.fonts), assets]);
    const chosen = await chooseRenderer(canvas, options, (m) => this.log(m));
    this.renderer = chosen.renderer;
    this.createRenderer = chosen.create;
    this.rendererKind = chosen.kind;
    this.rendererName = chosen.name;
    canvas.dataset.renderer = chosen.name;
    this.measure();
    this.installInput();
    this.installSystem();
    const imports = this.imports();
    const response = fetch(options.wasm);
    const compile = { builtins: ["js-string"], importedStringConstants: "_" };
    let instance;
    let module;
    try {
      ({ instance, module } = await WebAssembly.instantiateStreaming(response, imports, compile));
    } catch (error) {
      if (!(error instanceof TypeError)) throw error;
      // 服务器没给 wasm 的 MIME 类型，或 Safari 26.2 的流式接口不认 builtins（WebKit 308136）：
      // 退回到整份读取
      const bytes = await (await fetch(options.wasm)).arrayBuffer();
      ({ instance, module } = await WebAssembly.instantiate(bytes, imports, compile));
    }
    this.instance = instance;
    this.module = module;
    instance.exports._start();
    if (options.accessibility === true) this.enableAccessibility();
    else if (options.accessibility === "auto") this.installA11yPlaceholder();
  }

  async loadFonts(source) {
    let urls = source;
    let base = "";
    if (typeof source === "string") {
      base = source.slice(0, source.lastIndexOf("/") + 1);
      const response = await fetch(source);
      if (!response.ok) return [];
      urls = (await response.json()).map((name) => base + name);
    }
    const fonts = await Promise.all(
      urls.map(async (url) => {
        const response = await fetch(url);
        if (!response.ok) throw new Error(`字体 ${url} 加载失败：${response.status}`);
        return new Uint8Array(await response.arrayBuffer());
      }),
    );
    return fonts;
  }

  async loadAssets(url) {
    const response = await fetch(url);
    if (response.status === 404) return;
    if (!response.ok) throw new Error(`应用资源清单 ${url} 加载失败：${response.status}`);
    const text = await response.text();
    let files;
    try {
      files = JSON.parse(text).files;
    } catch (error) {
      throw new Error(`应用资源清单 ${url} 不是有效的 JSON：${error.message}`);
    }
    const base = url.slice(0, url.lastIndexOf("/") + 1);
    await Promise.all(
      Object.entries(files).map(async ([name, path]) => {
        let reason;
        try {
          const file = await fetch(base + path);
          if (file.ok) {
            this.assets.set(path, new Uint8Array(await file.arrayBuffer()));
            return;
          }
          reason = file.status;
        } catch (error) {
          reason = error.message;
        }
        throw new Error(`应用资源 ${name}（${base + path}）加载失败：${reason}`);
      }),
    );
    this.assetManifest = text;
  }

  // ---- 尺寸 ----

  measure() {
    const rect = this.canvas.getBoundingClientRect();
    this.cssWidth = Math.max(1, rect.width);
    this.cssHeight = Math.max(1, rect.height);
    this.dpr = window.devicePixelRatio || 1;
    const width = Math.max(1, Math.round(this.cssWidth * this.dpr));
    const height = Math.max(1, Math.round(this.cssHeight * this.dpr));
    if (this.canvas.width !== width) this.canvas.width = width;
    if (this.canvas.height !== height) this.canvas.height = height;
  }

  onResize() {
    this.measure();
    this.renderer?.resize(this.canvas.width, this.canvas.height);
    this.send(EV.RESIZE, this.cssWidth, this.cssHeight, this.dpr);
  }

  // ---- 与 MoonBit 通信 ----

  send(kind, a = 0, b = 0, c = 0, d = 0, e = 0, s = "", t = "") {
    if (!this.entry) return 0;
    try {
      return this.entry(kind, a, b, c, d, e, s, t);
    } catch (error) {
      console.error("Moonbow：事件处理出错", error);
      return 0;
    }
  }

  requestFrame() {
    if (this.framePending) return;
    this.framePending = true;
    requestAnimationFrame(() => {
      this.framePending = false;
      this.runFrame();
    });
  }

  runFrame() {
    const start = performance.now();
    this.send(EV.FRAME, start);
    const elapsed = performance.now() - start;
    const stats = this.stats;
    stats.frames += 1;
    stats.lastFrameMs = elapsed;
    stats.totalFrameMs += elapsed;
    stats.maxFrameMs = Math.max(stats.maxFrameMs, elapsed);
  }

  // ---- 渲染器出错后重建 ----

  /** 开始用 `renderer` 绘制，并留意它的设备有没有丢失。 */
  useRenderer(renderer) {
    this.renderer = renderer;
    renderer.lost?.then((message) => this.renderFailed(renderer, message));
  }

  /** 渲染器不能用了：释放它，由 MoonBit 一侧决定什么时候重建。 */
  renderFailed(renderer, message) {
    if (this.renderer !== renderer) return;
    this.renderer = null;
    renderer.release();
    this.log(`渲染器出错，准备重建：${message}`);
    this.send(EV.RENDERER_LOST, 0, 0, 0, 0, 0, message);
    this.requestFrame();
  }

  async rebuildRenderer() {
    try {
      const renderer = await this.createRenderer();
      this.unconfirmed = renderer;
      this.useRenderer(renderer);
      this.send(EV.RENDERER_READY);
    } catch (error) {
      this.send(EV.RENDERER_LOST, 0, 0, 0, 0, 0, String(error?.message ?? error));
    }
    this.requestFrame();
  }

  /** 重建后的第一帧画完了：等 GPU 执行完，设备还在才算恢复。 */
  async confirmRenderer(renderer) {
    this.unconfirmed = null;
    const alive = await renderer.finished().catch(() => false);
    if (alive && this.renderer === renderer) this.send(EV.RENDERER_CONFIRMED);
  }

  languages() {
    return (navigator.languages?.length ? navigator.languages : [navigator.language ?? "en"]).join(",");
  }

  /** 浏览器设置里的字体大小：根元素的字号相对默认的 16px。 */
  textScale() {
    return parseFloat(getComputedStyle(document.documentElement).fontSize) / 16;
  }

  imports() {
    const host = this;
    // 画一步。异常不能穿过 wasm，否则 MoonBit 一侧正在进行的更新收不了尾：出错后这一帧剩下的
    // 命令都丢掉，等 wasm 返回再报告
    let broken = null;
    const draw = (step) => {
      const renderer = host.renderer;
      if (!renderer || renderer === broken) return;
      try {
        step(renderer);
      } catch (error) {
        broken = renderer;
        queueMicrotask(() => host.renderFailed(renderer, String(error?.message ?? error)));
      }
    };
    return {
      // MoonBit 标准库的单调时钟（`@bench`）和 `println` 用到的导入
      __moonbit_time_unstable: {
        instant_now: () => performance.now(),
        instant_elapsed_as_secs_f64: (start) => (performance.now() - start) / 1000,
      },
      console: { log: (text) => console.log(text) },
      moonbow: {
        is_apple: () => (host.apple ? 1 : 0),
        host_info(what) {
          switch (what) {
            case 0:
              return host.cssWidth;
            case 1:
              return host.cssHeight;
            case 2:
              return host.dpr;
            case 3:
              return host.rendererKind;
            case 4:
              return (
                (matchMedia("(prefers-color-scheme: dark)").matches ? 1 : 0) |
                (matchMedia("(prefers-reduced-motion: reduce)").matches ? 2 : 0) |
                (host.apple ? 4 : 0) |
                (host.touchPrimary ? 8 : 0) |
                (matchMedia("(prefers-reduced-transparency: reduce)").matches ? 16 : 0)
              );
            case 5:
              return host.fonts.length;
            case 6:
              return host.textScale();
            default:
              return 0;
          }
        },
        languages: () => host.languages(),
        font_length: (index) => host.fonts[index].length,
        text_measure: (text, weight, italic, lang) => host.glyphs.measure(text, weight, italic !== 0, lang),
        text_raster: (text, weight, italic, size, lang) => {
          const glyph = host.glyphs.raster(text, weight, italic !== 0, size, lang);
          if (!glyph) return "";
          const { width, height, left, top, color, pixels } = glyph;
          return String.fromCharCode(width, height, left + 0x8000, top + 0x8000, color ? 1 : 0) + packBytes(pixels);
        },
        font_data: (index) => packBytes(host.fonts[index]),
        asset_manifest: () => host.assetManifest,
        asset_length: (path) => host.assets.get(path)?.length ?? -1,
        asset_data: (path) => packBytes(host.assets.get(path)),
        now: () => performance.now(),
        register: (entry) => {
          host.entry = entry;
          host.useRenderer(host.renderer);
          host.onResize();
        },
        request_frame: () => host.requestFrame(),
        request_wake: (ms) => {
          clearTimeout(host.wakeTimer);
          host.wakeTimer = setTimeout(() => {
            host.wakeTimer = null;
            host.requestFrame();
          }, ms);
        },
        lifecycle: () => host.lifecycle(),
        location: () => location.href,
        set_location: (url, replace) => {
          try {
            history[replace ? "replaceState" : "pushState"](null, "", url);
            return 1;
          } catch (error) {
            // 别的网站的地址，或短时间里改得太频繁
            host.log(`无法改写地址栏 ${url}：${error.message ?? error}`);
            return 0;
          }
        },
        set_cursor: (cursor) => {
          host.canvas.style.cursor = CURSORS[cursor] ?? "default";
        },
        set_title: (title) => {
          document.title = title;
          host.canvas.setAttribute("aria-label", title);
        },
        open_url: (url) => {
          window.open(url, "_blank", "noopener");
        },
        rebuild_renderer: () => queueMicrotask(() => host.rebuildRenderer()),

        // prefs 包（prefs/store_web.mbt）。浏览器禁用存储时访问 localStorage 就会抛出异常
        storage_get: (key) => {
          try {
            const text = localStorage.getItem(key);
            return text === null ? "0" : `1${text}`;
          } catch (error) {
            return `2${error}`;
          }
        },
        storage_set: (key, value) => {
          try {
            localStorage.setItem(key, value);
            return "";
          } catch (error) {
            return String(error);
          }
        },
        storage_move: (from, to) => {
          try {
            localStorage.setItem(to, localStorage.getItem(from) ?? "");
            localStorage.removeItem(from);
            return "";
          } catch (error) {
            return String(error);
          }
        },

        gfx_begin: (w, h, r, g, b, a) => {
          host.publishBackground(r, g, b);
          draw((renderer) => renderer.beginFrame(w, h, [r, g, b, a]));
        },
        gfx_atlas_page: (color, page, width, rows, packed) =>
          draw((renderer) =>
            renderer.atlasPage(color !== 0, page, width, rows, unpackBytes(packed, width * rows * (color ? 4 : 1))),
          ),
        gfx_image_level: (id, width, height, levels, level, packed) =>
          draw((renderer) =>
            renderer.imageLevel(id, width, height, levels, level, unpackBytes(packed, width * height * 4)),
          ),
        gfx_image_remove: (id) => draw((renderer) => renderer.imageRemove(id)),
        gfx_instances: (kind, count, packed) => {
          const strides = [52, 40, 36, 48, 36, 32, 64, 36, 64, 64, 32];
          draw((renderer) => renderer.instances(kind, count, unpackFloats(packed, count * strides[kind])));
        },
        gfx_path: (...args) => draw((renderer) => renderer.path(...args)),
        gfx_blur: (width, height, layers, count, packed) => {
          const plan = unpackFloats(packed, count * 5);
          const passes = [];
          for (let i = 0; i < count; i++) {
            passes.push({
              source: plan[i * 5],
              target: plan[i * 5 + 1],
              width: plan[i * 5 + 2],
              height: plan[i * 5 + 3],
              load: plan[i * 5 + 4] !== 0,
            });
          }
          draw((renderer) => renderer.blur(width, height, layers, passes));
        },
        gfx_draw: (kind, arg, start, count) => draw((renderer) => renderer.draw(kind, arg, start, count)),
        gfx_effect: (kind, start, count, from, to, opacity) =>
          draw((renderer) => renderer.effect(kind, start, count, from, to, opacity)),
        gfx_end: () =>
          draw((renderer) => {
            renderer.endFrame();
            if (renderer === host.unconfirmed) host.confirmRenderer(renderer);
          }),

        ime_state: (enabled, reset, x, y, w, h, keyboard) =>
          host.setIme(enabled !== 0, reset !== 0, x, y, w, h, keyboard),
        clipboard_write: (text) => host.writeClipboard(text),
        clipboard_read: () => host.clipboard,
        clipboard_can_write: (kind, name) => (host.canWriteClipboard(kind, name) ? 1 : 0),
        clipboard_put: (kind, name, data, length) => host.putClipboard(kind, name, data, length),
        clipboard_commit: (token) => host.commitClipboard(token),
        clipboard_formats: () => host.clipboardFormats(),
        clipboard_html: () => host.contents?.html ?? "",
        clipboard_files: () => (host.contents?.files ?? []).join("\n"),
        clipboard_image_length: () => host.contents?.image?.length ?? 0,
        clipboard_image: () => packBytes(host.contents.image),
        clipboard_custom_length: (name) => host.contents?.custom?.get(name)?.length ?? -1,
        clipboard_custom: (name) => packBytes(host.contents.custom.get(name)),
        a11y_update: (json) => host.a11yMirror?.update(parseTree(json)),
        a11y_announce: (text, assertive) => host.a11yMirror?.announce(text, assertive !== 0),

        image_decode_data: (job, packed, length) =>
          host.decodeImage(job, new Blob([unpackBytes(packed, length)])),
        image_decode_url: (job, url) =>
          host.decodeImage(job, fetch(new URL(url, host.baseUrl)).then((r) => (r.ok ? r.blob() : Promise.reject(new Error(`${url}：${r.status}`))))),

        ...httpImports(host),
        ...websocketImports(host),
        ...host.workers.imports(),
      },
    };
  }

  // ---- 图片解码 ----

  /** 用浏览器的解码器解出非预乘的 RGBA8，再交还给 MoonBit。 */
  async decodeImage(job, source) {
    try {
      const blob = await source;
      const bitmap = await createImageBitmap(blob, { premultiplyAlpha: "none", colorSpaceConversion: "none" });
      const { width, height } = bitmap;
      const canvas = new OffscreenCanvas(width, height);
      const ctx = canvas.getContext("2d", { willReadFrequently: true });
      ctx.drawImage(bitmap, 0, 0);
      bitmap.close();
      const pixels = new Uint8Array(ctx.getImageData(0, 0, width, height).data.buffer);
      this.send(EV.IMAGE_DONE, job, width, height, 0, 0, packBytes(pixels), "");
    } catch (error) {
      this.send(EV.IMAGE_DONE, job, 0, 0, 0, 0, "", String(error?.message ?? error) || "图片解码失败");
    }
    this.requestFrame();
  }

  // ---- 输入法和键盘 ----

  ensureTextarea() {
    return this.textarea ?? this.createInput(false);
  }

  /**
   * 换上隐藏输入框。一般用 `<textarea>`；触屏上的密码框用 `<input type="password">`，移动端
   * 浏览器只对它出不带中文候选栏的密码键盘。页面里始终只有一个。
   */
  createInput(password) {
    const previous = this.textarea;
    const area = document.createElement(password ? "input" : "textarea");
    if (password) area.type = "password";
    area.setAttribute("autocomplete", "off");
    area.setAttribute("autocapitalize", "off");
    area.setAttribute("autocorrect", "off");
    area.setAttribute("spellcheck", "false");
    area.setAttribute("aria-label", INPUT_LABEL);
    area.tabIndex = -1;
    Object.assign(area.style, {
      position: "fixed",
      left: "0px",
      top: "0px",
      width: "1px",
      height: "1px",
      padding: "0",
      margin: "0",
      border: "0",
      outline: "none",
      resize: "none",
      overflow: "hidden",
      whiteSpace: "pre",
      opacity: "0",
      caretColor: "transparent",
      background: "transparent",
      color: "transparent",
      fontSize: "16px",
      zIndex: "-1",
    });
    area.dataset.moonbow = "input";
    this.canvas.parentNode.insertBefore(area, this.canvas.nextSibling);
    this.installTextarea(area);
    this.textarea = area;
    if (previous) {
      this.composing = false;
      // 焦点先挪过去再摘掉旧的，软键盘不收起
      if (document.activeElement === previous) area.focus({ preventScroll: true });
      previous.remove();
      this.a11yMirror?.describeInput();
    }
    return area;
  }

  installTextarea(area) {
    area.addEventListener("keydown", (e) => this.onKeyDown(e));
    area.addEventListener("keyup", (e) => this.onKeyUp(e));
    area.addEventListener("focus", () => {
      this.keyboardDismissed = false;
    });
    area.addEventListener("blur", () => {
      this.keyboardDismissed = this.touchPrimary;
      // WebKit 在组字中途失焦时，确认组字会把焦点又拉回输入框，软键盘跟着弹回来。
      // 只在触屏上处理：桌面上焦点留在输入框里没有害处
      this.blurredComposing = this.composing && this.touchPrimary;
    });
    for (const type of ["keydown", "beforeinput", "compositionend"]) {
      area.addEventListener(type, () => {
        this.followCaretUntil = performance.now() + FOLLOW_CARET_MS;
      });
    }
    // 组字内容在输入框里的位置：前面 `start` 个、后面 `tail` 个单元是已有的文字
    // （有读屏镜像时才有，见 A11yMirror.syncInput）
    let start = 0;
    let tail = 0;
    area.addEventListener("compositionstart", () => {
      this.composing = true;
      start = area.selectionStart;
      tail = area.value.length - area.selectionEnd;
    });
    area.addEventListener("compositionend", (e) => {
      this.composing = false;
      const text = e.data ?? "";
      this.send(EV.IME_PREEDIT, -1, 0, 0, 0, 0, "");
      if (text) this.send(EV.IME_COMMIT, 0, 0, 0, 0, 0, text);
      this.resetInput();
      if (this.blurredComposing) {
        this.blurredComposing = false;
        if (document.activeElement === area) this.canvas.focus({ preventScroll: true });
      }
    });
    area.addEventListener("beforeinput", (e) => {
      if (e.isComposing) return;
      const type = e.inputType;
      if (type === "deleteContentBackward" || type === "deleteContentForward") {
        // 软键盘的退格和删除不产生 keydown
        e.preventDefault();
        const key = type === "deleteContentBackward" ? "backspace" : "delete";
        this.send(EV.KEY, 0, 0, 0, 0, KEY_TAP, key, "");
      } else if (type === "insertLineBreak" || type === "insertParagraph") {
        e.preventDefault();
        this.send(EV.KEY, 0, 0, 0, 0, KEY_TAP, "enter", "");
      } else if (type.startsWith("insert") && type !== "insertFromPaste" && e.data) {
        e.preventDefault();
        this.send(EV.IME_COMMIT, 0, 0, 0, 0, 0, e.data);
      }
    });
    area.addEventListener("input", () => {
      // 组字时去掉已有的文字就是预编辑文字，选区就是预编辑区里的光标。
      // compositionupdate 触发时输入框还没更新，读不到光标，所以在 input 里发。
      if (this.composing) {
        const text = area.value.slice(start, area.value.length - tail);
        this.send(EV.IME_PREEDIT, area.selectionStart - start, area.selectionEnd - start, 0, 0, 0, text);
      } else {
        // 系统的密码自动填充直接改值，不经过带文字的 `beforeinput`：整个换掉框里的内容
        // （密码输入框只在触屏上用，那里它平时是空的）
        if (area.type === "password" && area.value) {
          this.send(EV.KEY, 0, 0, 0, 0, this.primaryBit | KEY_TAP, "a", "");
          this.send(EV.IME_COMMIT, 0, 0, 0, 0, 0, area.value);
        }
        this.resetInput();
      }
    });
  }

  /** 输入框里新输入的文字已经交给框架，恢复原状：没有读屏镜像时清空，有时换成编辑后的内容。 */
  resetInput() {
    if (this.a11yMirror?.mirrorsText) {
      // 等框架处理完这一帧，免得先换回旧内容、读屏多读一遍
      requestAnimationFrame(() => this.a11yMirror.syncInput());
    } else {
      this.textarea.value = "";
    }
  }

  /** 由 `ime_state` 驱动：聚焦隐藏的输入框并把它摆在光标处，候选框跟着走。 */
  setIme(enabled, reset, x, y, w, h, keyboard) {
    let area = this.ensureTextarea();
    const password = enabled && keyboard === KEYBOARD_PASSWORD && this.touchPrimary;
    if (password !== (area.type === "password")) area = this.createInput(password);
    if (enabled) {
      // 换了一次编辑，之前收起键盘的事不再算数
      if (!this.imeEnabled) this.keyboardDismissed = false;
      const dismissed = this.keyboardDismissed;
      this.caret = { x, y, height: h };
      this.fitKeyboard();
      this.placeInput();
      area.style.width = `${Math.max(2, w)}px`;
      area.style.height = `${Math.max(2, h)}px`;
      // 小于 16px 时 iOS Safari 聚焦会自动放大页面，画布又拦着捏合，缩不回去
      area.style.fontSize = `${Math.max(16, h * 0.8)}px`;
      area.style.lineHeight = `${Math.max(2, h)}px`;
      // 要在 focus() 之前设好，软键盘按聚焦时的值弹出
      const mode = INPUT_MODES[keyboard];
      if (mode) area.setAttribute("inputmode", mode);
      else area.removeAttribute("inputmode");
      if (reset) {
        area.blur();
        // 这里失焦之后马上要聚焦回去，不算收键盘
        this.blurredComposing = false;
        area.value = "";
        this.composing = false;
        this.a11yMirror?.syncInput();
      }
      if (!dismissed && document.activeElement !== area) area.focus({ preventScroll: true });
    } else if (this.imeEnabled) {
      if (document.activeElement === area) this.canvas.focus({ preventScroll: true });
      area.value = "";
      this.composing = false;
    }
    if (!enabled) this.caret = null;
    this.imeEnabled = enabled;
  }

  /**
   * 修饰键位：1 Ctrl、2 Alt、4 Shift、8 Meta（Cmd）。苹果系统上的浏览器用 Cmd 做快捷键，
   * 其他系统用 Ctrl，和对应的桌面应用一致（见 `host.command_is_platform`），所以这里
   * 原样转发，不做映射。
   */
  modifierBits(e) {
    return (e.ctrlKey ? 1 : 0) | (e.altKey ? 2 : 0) | (e.shiftKey ? 4 : 0) | (e.metaKey ? 8 : 0);
  }

  /** 快捷键的主修饰键位：苹果系统是 Cmd，其余是 Ctrl。 */
  get primaryBit() {
    return this.apple ? 8 : 1;
  }

  /** 把按键交给框架，返回框架有没有处理。 */
  onKeyDown(e) {
    if (e.isComposing || e.keyCode === 229) return false;
    const mods = this.modifierBits(e);
    const name = keyName(e, this.layout);
    if (!name) {
      // 单独按下修饰键：只更新修饰键状态
      this.send(EV.KEY, 0, 0, 0, 0, mods, "", "");
      return false;
    }
    // 粘贴要等浏览器的 paste 事件给出剪贴板内容，再合成按键
    if (mods & this.primaryBit && !(mods & 2) && name === "v") return false;
    const char = [...e.key].length === 1 ? e.key : "";
    const handled = this.send(EV.KEY, 0, 0, 0, 0, mods | (e.repeat ? KEY_REPEAT : 0), name, `${char}\n${e.code}`);
    // 回车和删除在输入框上还有 `beforeinput` 的兜底（给不发 keydown 的软键盘），这里交过
    // 一次就要拦住默认动作，否则框架没接管的按键会收到两次
    if (handled || name === "enter" || name === "backspace" || name === "delete") e.preventDefault();
    return Boolean(handled);
  }

  /** 松开总是交给框架，没有送到过按下的（组字用掉的）由框架忽略。 */
  onKeyUp(e) {
    const mods = this.modifierBits(e);
    const name = keyName(e, this.layout);
    if (name) {
      this.send(EV.KEY, 0, 0, 0, 0, mods | KEY_UP, name, `\n${e.code}`);
    } else {
      // macOS 上按着 Cmd 时浏览器不送其他键的松开：Cmd 松开时一起补上
      this.send(EV.KEY, 0, 0, 0, 0, mods | (e.key === "Meta" ? KEY_UP : 0), "", "");
    }
  }

  /** 当前键盘布局下各键位的字符，只有 Chromium 提供。没有变化事件，窗口回到前台时再读。 */
  readLayout() {
    navigator.keyboard?.getLayoutMap?.().then(
      (map) => {
        this.layout = map;
      },
      () => {
        // 嵌在别的网站的框架里时不允许读
      },
    );
  }

  // ---- 剪贴板 ----

  /** 种类和 `clipboard.mbt` 一致：0 文字、1 HTML、2 PNG、3 文件、4 自定义。 */
  canWriteClipboard(kind, name) {
    if (kind === 0) return true;
    if (typeof ClipboardItem === "undefined" || !navigator.clipboard?.write) return false;
    if (kind === 1 || kind === 2) return true;
    // 自定义格式只有支持 `web ` 前缀的浏览器能写
    return kind === 4 && ClipboardItem.supports?.(webFormat(name)) === true;
  }

  putClipboard(kind, name, data, length) {
    this.outgoing ??= { types: {}, custom: new Map() };
    const item = this.outgoing;
    if (kind === 0) {
      item.text = data;
      item.types["text/plain"] = new Blob([data], { type: "text/plain" });
    } else if (kind === 1) {
      item.html = data;
      item.types["text/html"] = new Blob([data], { type: "text/html" });
    } else if (kind === 2) {
      item.image = unpackBytes(data, length);
      item.types["image/png"] = new Blob([item.image], { type: "image/png" });
    } else {
      const bytes = unpackBytes(data, length);
      item.custom.set(name, bytes);
      item.types[webFormat(name)] = new Blob([bytes], { type: webFormat(name) });
    }
  }

  /** 把 `putClipboard` 攒下的内容一起写进系统剪贴板，结果用 `CLIPBOARD_DONE` 送回。 */
  commitClipboard(token) {
    const item = this.outgoing;
    this.outgoing = null;
    const done = (error) => {
      if (!error) {
        this.clipboard = item.text ?? "";
        this.contents = item;
      }
      this.send(EV.CLIPBOARD_DONE, token, 0, 0, 0, 0, error);
    };
    const failed = (error) => done(String(error?.message || error));
    if (typeof ClipboardItem !== "undefined" && navigator.clipboard?.write) {
      try {
        navigator.clipboard.write([new ClipboardItem(item.types)]).then(() => done(""), failed);
      } catch (error) {
        failed(error);
      }
    } else if (navigator.clipboard?.writeText) {
      navigator.clipboard.writeText(item.text).then(() => done(""), failed);
    } else {
      this.writeClipboard(item.text);
      done("");
    }
  }

  clipboardFormats() {
    const item = this.contents;
    const names = [];
    if (item?.text) names.push("text");
    if (item?.html !== undefined) names.push("html");
    if (item?.image) names.push("image");
    if (item?.files?.length) names.push("files");
    for (const name of item?.custom?.keys() ?? []) names.push(`custom:${name}`);
    return names.join("\n");
  }

  /** 粘贴事件带来的内容。图片和自定义格式要异步读，读完再 `finish`。 */
  receivePaste(data, finish) {
    const text = data?.getData("text/plain") ?? "";
    const types = [...(data?.types ?? [])];
    const item = { text, custom: new Map() };
    if (types.includes("text/html")) item.html = data.getData("text/html");
    const files = [...(data?.files ?? [])];
    const image = files.find((file) => file.type.startsWith("image/"));
    // 网页里复制的图片是唯一的一个文件；其余是在文件管理器里复制的
    if (files.length > 1 || (files.length === 1 && !image)) item.files = files.map(fileAddress);
    const waits = [];
    if (image) waits.push(pngBytes(image).then((bytes) => (item.image = bytes)));
    const own = this.contents;
    if (own?.custom?.size && (own.text ?? "") === text && (own.html ?? "") === (item.html ?? "")) {
      // 就是这个页面写进去的，不用再问浏览器要
      item.custom = own.custom;
    } else if (this.readGranted) {
      waits.push(this.readCustom(item));
    }
    const ready = () => {
      this.clipboard = text;
      this.contents = item;
      finish();
    };
    if (waits.length) Promise.allSettled(waits).then(ready);
    else ready();
  }

  /** 用户有没有允许过这个页面读剪贴板。没有时不去读自定义格式：会弹出询问，粘贴本来不需要。 */
  watchClipboardPermission() {
    if (!navigator.clipboard?.read) return;
    navigator.permissions?.query({ name: "clipboard-read" }).then(
      (status) => {
        this.readGranted = status.state === "granted";
        status.addEventListener("change", () => {
          this.readGranted = status.state === "granted";
        });
      },
      () => {
        // Firefox 没有这项权限
      },
    );
  }

  async readCustom(item) {
    for (const entry of await navigator.clipboard.read()) {
      for (const type of entry.types) {
        if (!type.startsWith(WEB_FORMAT)) continue;
        const blob = await entry.getType(type);
        item.custom.set(type.slice(WEB_FORMAT.length), new Uint8Array(await blob.arrayBuffer()));
      }
    }
  }

  writeClipboard(text) {
    this.clipboard = text;
    this.contents = { text, custom: new Map() };
    const fallback = () => {
      const area = this.ensureTextarea();
      const previous = document.activeElement;
      area.value = text;
      area.select();
      try {
        document.execCommand("copy");
      } catch {
        // 没有剪贴板权限时只保留页内的副本
      }
      area.value = "";
      this.a11yMirror?.syncInput();
      if (previous && previous !== area) previous.focus({ preventScroll: true });
    };
    if (navigator.clipboard?.writeText) navigator.clipboard.writeText(text).catch(fallback);
    else fallback();
  }

  // ---- 页面事件 ----

  position(e) {
    const rect = this.canvas.getBoundingClientRect();
    return [e.clientX - rect.left, e.clientY - rect.top];
  }

  /**
   * 应用的底色写到根元素的 `--moonbow-background`，页面自己决定用不用（模板拿它做背景，
   * 让安全区外露出的部分和应用同色）。
   */
  publishBackground(r, g, b) {
    const color = `rgb(${Math.round(r * 255)}, ${Math.round(g * 255)}, ${Math.round(b * 255)})`;
    if (color === this.background) return;
    this.background = color;
    document.documentElement.style.setProperty("--moonbow-background", color);
  }

  installInput() {
    const canvas = this.canvas;
    canvas.addEventListener("keydown", (e) => this.onKeyDown(e));
    canvas.addEventListener("keyup", (e) => this.onKeyUp(e));
    canvas.addEventListener("contextmenu", (e) => e.preventDefault());
    // iOS 轻点后有时还会补发 mousedown（pointerdown 已经 preventDefault 也一样），它的默认
    // 动作把焦点移回画布，收起刚弹出的键盘
    canvas.addEventListener("mousedown", (e) => e.preventDefault());
    canvas.addEventListener("focus", () => this.send(EV.FOCUS, 1));
    canvas.addEventListener("blur", (e) => {
      if (!this.owns(e.relatedTarget)) this.send(EV.FOCUS, 0);
    });
    window.addEventListener("blur", () => this.send(EV.FOCUS, 0));
    window.addEventListener("focus", () => {
      this.readLayout();
      this.send(EV.FOCUS, 1);
    });
    this.readLayout();
    this.watchClipboardPermission();
    canvas.addEventListener(
      "wheel",
      (e) => {
        e.preventDefault();
        const [x, y] = this.position(e);
        const scale = e.deltaMode === 1 ? 20 : e.deltaMode === 2 ? this.cssHeight : 1;
        // 浏览器的正值是内容向上滚；框架的正值是内容向下移
        const precise = e.deltaMode === 0 ? 16 : 0;
        this.send(EV.WHEEL, x, y, -e.deltaX * scale, -e.deltaY * scale, this.modifierBits(e) | precise);
      },
      { passive: false },
    );
    this.touch = new TouchTracker(this);
    canvas.addEventListener("pointerdown", (e) => {
      if (e.pointerType !== "mouse") return this.touch.down(e);
      canvas.focus({ preventScroll: true });
      canvas.setPointerCapture(e.pointerId);
      const [x, y] = this.position(e);
      this.send(EV.MOUSE_DOWN, x, y, this.modifierBits(e), e.button);
      e.preventDefault();
    });
    canvas.addEventListener("pointermove", (e) => {
      if (e.pointerType !== "mouse") return this.touch.move(e);
      const [x, y] = this.position(e);
      this.send(EV.MOUSE_MOVE, x, y, this.modifierBits(e));
    });
    const up = (e) => {
      if (e.pointerType !== "mouse") return this.touch.up(e);
      const [x, y] = this.position(e);
      this.send(EV.MOUSE_UP, x, y, this.modifierBits(e), e.button);
      if (canvas.hasPointerCapture(e.pointerId)) canvas.releasePointerCapture(e.pointerId);
    };
    canvas.addEventListener("pointerup", up);
    canvas.addEventListener("pointercancel", (e) => {
      if (e.pointerType !== "mouse") return this.touch.cancel(e);
      up(e);
    });
    canvas.addEventListener("pointerleave", (e) => {
      if (e.pointerType === "mouse" && !canvas.hasPointerCapture(e.pointerId)) {
        this.send(EV.MOUSE_LEAVE);
      }
    });
    // 剪贴板：粘贴要在 paste 事件里同步拿到内容，再合成一次 Ctrl+V 按键
    document.addEventListener("paste", (e) => {
      if (!this.ownsFocus()) return;
      e.preventDefault();
      this.receivePaste(e.clipboardData, () => {
        this.send(EV.KEY, 0, 0, 0, 0, this.primaryBit | KEY_TAP, "v", "");
      });
    });
    document.addEventListener("copy", (e) => {
      if (!this.ownsFocus()) return;
      // 应用的复制动作已经通过 writeClipboard 写入；这里只拦住浏览器默认的复制
      if (this.clipboard) {
        e.clipboardData.setData("text/plain", this.clipboard);
        e.preventDefault();
      }
    });
    // 拖放文件
    const files = (e) => [...(e.dataTransfer?.items ?? [])].filter((item) => item.kind === "file");
    canvas.addEventListener("dragenter", (e) => {
      e.preventDefault();
      const [x, y] = this.position(e);
      this.send(EV.DROP, 0, x, y, files(e).length);
    });
    canvas.addEventListener("dragover", (e) => {
      e.preventDefault();
      const [x, y] = this.position(e);
      this.send(EV.DROP, 1, x, y);
    });
    canvas.addEventListener("dragleave", () => this.send(EV.DROP, 3, 0, 0));
    canvas.addEventListener("drop", (e) => {
      e.preventDefault();
      const [x, y] = this.position(e);
      // 浏览器里没有文件路径：给每个文件一个 blob 地址，文件名放在 # 后面
      const paths = [...(e.dataTransfer?.files ?? [])].map(fileAddress);
      this.send(EV.DROP, 2, x, y, 0, 0, paths.join("\n"));
    });
    new ResizeObserver(() => this.onResize()).observe(canvas);
    // 窗口缩放或换屏幕改变设备像素比
    const watchDpr = () => {
      const query = matchMedia(`(resolution: ${window.devicePixelRatio}dppx)`);
      query.addEventListener(
        "change",
        () => {
          this.onResize();
          watchDpr();
        },
        { once: true },
      );
    };
    watchDpr();
  }

  /** `target` 是不是应用自己的焦点元素：画布、隐藏输入框、读屏镜像。 */
  owns(target) {
    if (!target) return false;
    return target === this.canvas || target === this.textarea || Boolean(this.a11yMirror?.root.contains(target));
  }

  ownsFocus() {
    return this.owns(document.activeElement);
  }

  installSystem() {
    const watch = (query, callback) => matchMedia(query).addEventListener("change", callback);
    watch("(prefers-color-scheme: dark)", (e) => this.send(EV.SCHEME, e.matches ? 1 : 0));
    watch("(prefers-reduced-motion: reduce)", (e) => this.send(EV.MOTION, e.matches ? 1 : 0));
    watch("(prefers-reduced-transparency: reduce)", (e) => this.send(EV.TRANSPARENCY, e.matches ? 1 : 0));
    window.addEventListener("languagechange", () =>
      this.send(EV.LANGUAGES, 0, 0, 0, 0, 0, (navigator.languages ?? [navigator.language]).join(",")),
    );
    // 浏览器设置里的字体大小没有变化事件：放一个宽 1rem 的隐藏元素，根元素的字号变了它跟着变
    const probe = document.createElement("div");
    probe.setAttribute("aria-hidden", "true");
    Object.assign(probe.style, {
      position: "fixed",
      left: "-10000px",
      top: "0",
      width: "1rem",
      height: "0",
      visibility: "hidden",
    });
    document.body.appendChild(probe);
    new ResizeObserver(() => this.send(EV.TEXT_SCALE, this.textScale())).observe(probe);
    document.addEventListener("visibilitychange", () => {
      this.syncLifecycle();
      if (document.visibilityState === "visible") this.requestFrame();
    });
    window.addEventListener("focus", () => this.syncLifecycle());
    window.addEventListener("blur", () => this.syncLifecycle());
    // 放进往返缓存的页面还能回来，别的情况到此结束
    window.addEventListener("pagehide", (e) => {
      this.leaving = !e.persisted;
      this.syncLifecycle();
    });
    window.addEventListener("pageshow", () => {
      this.leaving = false;
      this.syncLifecycle();
    });
    // 用户前进、后退，或者自己改了地址里 # 后面的部分
    window.addEventListener("popstate", () => this.send(EV.LINK, 0, 0, 0, 0, 0, location.href));
    // 移动端浏览器弹软键盘时只缩小 visualViewport，不改布局视口
    const viewportChanged = () => {
      this.followCaretUntil = performance.now() + FOLLOW_CARET_MS;
      this.fitKeyboard();
    };
    window.visualViewport?.addEventListener("resize", viewportChanged);
    window.visualViewport?.addEventListener("scroll", viewportChanged);
  }

  /** 应用的状态，和 `@ui.Lifecycle` 的顺序一致：0 在前台、1 没有焦点、2 看不见、3 正在关闭。 */
  lifecycle() {
    if (this.leaving) return 3;
    if (document.visibilityState === "hidden") return 2;
    return document.hasFocus() ? 0 : 1;
  }

  syncLifecycle() {
    this.send(EV.LIFECYCLE, this.lifecycle());
  }

  // ---- 软键盘 ----

  /** 软键盘是否占着页面底部（乘上缩放比例，捏合放大不算）。 */
  keyboardOpen() {
    const viewport = window.visualViewport;
    return Boolean(viewport) && window.innerHeight - viewport.height * viewport.scale > 100;
  }

  /**
   * 手指原地抬起（轻点、长按结束）时弹出或收起软键盘。移动端浏览器只认用户手势里的
   * `focus()`，所以由 `pointerup` 直接调用：框架在这里画一帧，回答该弹还是该收。
   */
  syncKeyboard() {
    const before = document.activeElement;
    const verdict = this.send(EV.TOUCH_END);
    const area = this.textarea;
    if (verdict === 1) {
      // 早就是当前元素、键盘却没出来（自动聚焦、键盘被系统收起后）：再 focus() 不起作用
      if (before === area && !this.keyboardOpen()) area.blur();
      area.focus({ preventScroll: true });
      // 点在输入框上（可能换了一个框、换了光标位置）：画布上移时跟过去
      this.followCaretUntil = performance.now() + FOLLOW_CARET_MS;
      this.fitKeyboard();
    } else if (verdict === 2 && document.activeElement === area) {
      this.canvas.focus({ preventScroll: true });
    }
  }

  /** 隐藏输入框摆在光标处，候选框和系统的选择菜单跟着它走。 */
  placeInput() {
    const rect = this.canvas.getBoundingClientRect();
    this.textarea.style.left = `${rect.left + this.caret.x}px`;
    this.textarea.style.top = `${rect.top + this.caret.y}px`;
  }

  /**
   * 让正在输入的框不被键盘盖住。键盘上方还排得下界面时把画布收到这个高度，框架据此把框滚进
   * 可见区；排不下时（手机横屏只剩几十像素）不改布局，像浏览器对原生输入框那样把画布整体
   * 上移到露出光标。
   */
  fitKeyboard() {
    const style = this.canvas.style;
    if (this.unfitted !== null) {
      style.height = this.unfitted;
      this.unfitted = null;
    }
    let shift = 0;
    if (document.activeElement === this.textarea && this.keyboardOpen()) {
      const viewport = window.visualViewport;
      const rect = this.canvas.getBoundingClientRect();
      // 画布不上移时的顶边
      const top = rect.top + this.shift;
      const visible = viewport.offsetTop + viewport.height - top;
      if (visible < rect.height) {
        if (visible >= MIN_FITTED_HEIGHT) {
          this.unfitted = style.height;
          style.height = `${visible}px`;
        } else if (this.caret) {
          const center = top + this.caret.y + this.caret.height / 2;
          const wanted =
            performance.now() < this.followCaretUntil
              ? center - viewport.offsetTop - viewport.height / 2
              : this.shift;
          shift = Math.max(0, Math.min(rect.height - visible, wanted));
        }
      }
    }
    if (shift === this.shift) return;
    this.shift = shift;
    style.transform = shift ? `translateY(${-shift}px)` : "";
    if (this.caret) this.placeInput();
    this.a11yMirror?.placeRoot();
  }

  // ---- 无障碍 ----

  /** 页面里放一个读屏能找到的按钮；激活后才生成语义镜像（构建语义树有开销）。 */
  installA11yPlaceholder() {
    const button = document.createElement("button");
    button.textContent = "启用无障碍支持 Enable accessibility";
    button.setAttribute("aria-label", "启用无障碍支持 Enable accessibility");
    button.dataset.moonbow = "a11y-placeholder";
    Object.assign(button.style, {
      position: "fixed",
      left: "-10000px",
      top: "0",
      width: "1px",
      height: "1px",
      overflow: "hidden",
    });
    button.addEventListener("focus", () => {
      // 键盘用户 Tab 到这里时露出按钮，提示可以启用
      Object.assign(button.style, { left: "8px", top: "8px", width: "auto", height: "auto", zIndex: "10", padding: "6px 10px" });
    });
    button.addEventListener("blur", () => {
      Object.assign(button.style, { left: "-10000px", width: "1px", height: "1px" });
    });
    button.addEventListener("click", () => {
      button.remove();
      this.enableAccessibility();
    });
    document.body.insertBefore(button, document.body.firstChild);
    this.a11yPlaceholder = button;
  }

  async enableAccessibility() {
    if (this.a11yMirror) return;
    const { A11yMirror, parseTree: parse } = await import("./a11y.js");
    parseTree = parse;
    this.a11yMirror = new A11yMirror(this);
    this.send(EV.A11Y_ACTIVE, 1);
    this.requestFrame();
  }

  /** 读屏对镜像元素的操作，以 AccessKit 的 ActionRequest JSON 交给框架。 */
  a11yAction(requestJson) {
    return this.send(EV.A11Y_ACTION, 0, 0, 0, 0, 0, requestJson) !== 0;
  }
}

// ---- 触摸 ----

/**
 * 触点追踪：每个触点先交给框架（多指手势、单指平移由框架识别），框架没有接管时
 * 宿主自己识别单指的轻点、长按和滚动（含惯性），语义和 docs/touch-and-platform-views.md 一致。
 */
class TouchTracker {
  constructor(host) {
    this.host = host;
    this.touches = new Map();
    this.single = null;
    this.fling = null;
  }

  point(e) {
    return this.host.position(e);
  }

  down(e) {
    const host = this.host;
    // 正在输入时不把焦点抢回画布，否则手指一碰（滚动、点按钮）键盘就收起来
    if (document.activeElement !== host.textarea) host.canvas.focus({ preventScroll: true });
    host.canvas.setPointerCapture(e.pointerId);
    // 惯性还在推进时按下去，这一下只用来停住：抬起不算轻点，按住不算长按
    const halted = this.stopFling();
    const [x, y] = this.point(e);
    const claimed = host.send(EV.POINTER, 0, e.pointerId, x, y, e.timeStamp, "") !== 0;
    this.touches.set(e.pointerId, { x, y });
    if (this.touches.size === 1 && !claimed) {
      const single = { id: e.pointerId, startX: x, startY: y, lastX: x, lastY: y, moved: false, pressed: false, halted, samples: [[e.timeStamp, x, y]] };
      if (!halted) {
        single.timer = setTimeout(() => {
          if (this.single === single && !single.moved) {
            single.pressed = true;
            host.send(EV.LONG_PRESS, single.lastX, single.lastY);
          }
        }, 500);
      }
      this.single = single;
    } else {
      this.cancelSingle();
    }
    e.preventDefault();
  }

  move(e) {
    const touch = this.touches.get(e.pointerId);
    if (!touch) return;
    const host = this.host;
    const [x, y] = this.point(e);
    touch.x = x;
    touch.y = y;
    const claimed = host.send(EV.POINTER, 1, e.pointerId, x, y, e.timeStamp, "") !== 0;
    if (claimed) this.cancelSingle();
    const single = this.single;
    if (!single || single.id !== e.pointerId) return;
    const dx = x - single.lastX;
    const dy = y - single.lastY;
    single.samples.push([e.timeStamp, x, y]);
    if (single.samples.length > 8) single.samples.shift();
    if (!single.moved) {
      if (Math.hypot(x - single.startX, y - single.startY) < 10) return;
      single.moved = true;
      clearTimeout(single.timer);
      host.send(EV.TOUCH_SCROLL, x, y, x - single.startX, y - single.startY, 0);
    } else {
      host.send(EV.TOUCH_SCROLL, x, y, dx, dy, 1);
    }
    single.lastX = x;
    single.lastY = y;
  }

  up(e) {
    const host = this.host;
    const touch = this.touches.get(e.pointerId);
    if (!touch) return;
    const [x, y] = this.point(e);
    const claimed = host.send(EV.POINTER, 2, e.pointerId, x, y, e.timeStamp, "") !== 0;
    this.touches.delete(e.pointerId);
    if (host.canvas.hasPointerCapture(e.pointerId)) host.canvas.releasePointerCapture(e.pointerId);
    const single = this.single;
    if (!single || single.id !== e.pointerId) return;
    this.single = null;
    clearTimeout(single.timer);
    if (claimed) return;
    if (!single.moved) {
      if (single.halted) return;
      if (!single.pressed) host.send(EV.TAP, x, y);
      host.syncKeyboard();
      return;
    }
    this.startFling(single, x, y, e.timeStamp);
  }

  cancel(e) {
    const host = this.host;
    if (!this.touches.has(e.pointerId)) return;
    const [x, y] = this.point(e);
    host.send(EV.POINTER, 3, e.pointerId, x, y, e.timeStamp, "");
    this.touches.delete(e.pointerId);
    const single = this.single;
    if (single && single.id === e.pointerId) this.cancelSingle();
  }

  cancelSingle() {
    const single = this.single;
    if (!single) return;
    this.single = null;
    clearTimeout(single.timer);
    // 滚到一半被打断：第二根手指落下、手势接管或系统取消
    if (single.moved) this.host.send(EV.TOUCH_SCROLL, single.lastX, single.lastY, 0, 0, 2);
  }

  /** 松手时按最近 100 毫秒的速度继续滚一段，每帧衰减；画面不再跟着动就结束。 */
  startFling(single, x, y, time) {
    const host = this.host;
    const recent = single.samples.filter((s) => time - s[0] <= 100);
    let vx = 0;
    let vy = 0;
    if (recent.length >= 2) {
      const first = recent[0];
      const last = recent[recent.length - 1];
      const dt = Math.max(1, last[0] - first[0]);
      vx = ((last[1] - first[1]) / dt) * 1000;
      vy = ((last[2] - first[2]) / dt) * 1000;
    }
    if (Math.hypot(vx, vy) < 120 || matchMedia("(prefers-reduced-motion: reduce)").matches) {
      host.send(EV.TOUCH_SCROLL, x, y, 0, 0, 2);
      return;
    }
    const fling = { x, y, vx, vy, last: performance.now() };
    this.fling = fling;
    const step = (now) => {
      if (this.fling !== fling) return;
      const dt = Math.min(0.05, (now - fling.last) / 1000);
      // 首帧的时间戳可能早于起步时刻：没有位移可交付，不能当成滚不动
      if (dt <= 0) return requestAnimationFrame(step);
      fling.last = now;
      const decay = Math.exp(-3.5 * dt);
      fling.vx *= decay;
      fling.vy *= decay;
      // 到头了还推下去，画面不动，接下来的轻点却会被当成按停惯性
      if (
        Math.hypot(fling.vx, fling.vy) < 20 ||
        !host.send(EV.TOUCH_SCROLL, fling.x, fling.y, fling.vx * dt, fling.vy * dt, 1)
      ) {
        this.stopFling();
        return;
      }
      requestAnimationFrame(step);
    };
    requestAnimationFrame(step);
  }

  /** 结束惯性；返回原来是否还在推进。 */
  stopFling() {
    if (!this.fling) return false;
    const fling = this.fling;
    this.fling = null;
    this.host.send(EV.TOUCH_SCROLL, fling.x, fling.y, 0, 0, 2);
    return true;
  }
}

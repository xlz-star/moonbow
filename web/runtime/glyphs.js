// 随页面发布的字体没有的字素簇（中日韩文字、emoji 等）用浏览器的系统字体：在一张不挂到
// 页面上的画布里量前进宽度、光栅化。MoonBit 一侧缓存结果：每个字素簇（按字重、斜体、
// 语言）量一次，每个字号画一次。

const FAMILY = "system-ui, sans-serif";
// 量宽用的字号，结果换算成 em
const MEASURE_SIZE = 100;
// 希伯来、阿拉伯等从右到左的文字
const RIGHT_TO_LEFT = /[\u0590-\u08ff\ufb1d-\ufdff\ufe70-\ufefc]/;
// 彩色 emoji。苹果的彩色字形在小字号下比大字号宽（14px 时约 1.3em），照实际字号画会盖住
// 后面的字，所以按量宽时的字号画、再整体缩小。
const EMOJI = /\p{Emoji_Presentation}|\uFE0F/u;

export class SystemGlyphs {
  constructor() {
    this.canvas = document.createElement("canvas");
    this.context = this.canvas.getContext("2d", { willReadFrequently: true });
    this.stats = { measured: 0, measureMs: 0, rasterized: 0, rasterMs: 0, pixels: 0 };
  }

  font(weight, italic, size) {
    return `${italic ? "italic " : ""}${weight} ${size}px ${FAMILY}`;
  }

  // 画布默认从左到右排字，那样阿拉伯字母两侧的零宽连接符不起作用；从右到左时 "start"
  // 对齐到右边缘，所以固定左对齐。改画布尺寸会重置这些状态，每次用之前都要设。
  // 同一个汉字在简体、繁体、日文里的写法不同，系统字体按画布的 `lang` 挑。
  prepare(text, weight, italic, size, lang) {
    const context = this.context;
    if (this.canvas.lang !== lang) this.canvas.lang = lang;
    context.font = this.font(weight, italic, size);
    context.direction = RIGHT_TO_LEFT.test(text) ? "rtl" : "ltr";
    context.textAlign = "left";
  }

  measure(text, weight, italic, lang) {
    const start = performance.now();
    this.prepare(text, weight, italic, MEASURE_SIZE, lang);
    const advance = this.context.measureText(text).width / MEASURE_SIZE;
    this.stats.measured += 1;
    this.stats.measureMs += performance.now() - start;
    return advance;
  }

  /**
   * 按设备像素字号画出一个字素簇。返回 `{width, height, left, top, color, pixels}`：
   * `left` 是位图左边缘相对笔位置的偏移，`top` 是顶边到基线的距离；彩色字形的 `pixels`
   * 是 RGBA，其余是覆盖率。没有墨迹时返回 null。
   */
  raster(text, weight, italic, size, lang) {
    const start = performance.now();
    const context = this.context;
    const scale = EMOJI.test(text) ? size / MEASURE_SIZE : 1;
    const fontSize = scale === 1 ? size : MEASURE_SIZE;
    this.prepare(text, weight, italic, fontSize, lang);
    const metrics = context.measureText(text);
    const pad = 1;
    const inkLeft = Math.ceil(metrics.actualBoundingBoxLeft * scale) + pad;
    const top = Math.ceil(metrics.actualBoundingBoxAscent * scale) + pad;
    const width = inkLeft + Math.ceil(metrics.actualBoundingBoxRight * scale) + pad;
    const height = top + Math.ceil(metrics.actualBoundingBoxDescent * scale) + pad;
    if (!(width > 2 * pad && height > 2 * pad)) return null;
    // 改尺寸会清空画布并重置绘图状态
    this.canvas.width = width;
    this.canvas.height = height;
    this.prepare(text, weight, italic, fontSize, lang);
    context.textBaseline = "alphabetic";
    context.fillStyle = "#ff00ff";
    context.setTransform(scale, 0, 0, scale, inkLeft, top);
    context.fillText(text, 0, 0);
    const rgba = context.getImageData(0, 0, width, height).data;
    // 彩色字形（emoji）不受 fillStyle 影响：不透明的像素里出现别的颜色就按彩色处理
    let color = false;
    let ink = false;
    for (let i = 0; i < rgba.length; i += 4) {
      const alpha = rgba[i + 3];
      if (alpha === 0) continue;
      ink = true;
      if (alpha > 128 && (rgba[i] < 224 || rgba[i + 1] > 32 || rgba[i + 2] < 224)) {
        color = true;
        break;
      }
    }
    if (!ink) return null;
    let pixels;
    if (color) {
      pixels = new Uint8Array(rgba.buffer, rgba.byteOffset, rgba.length);
    } else {
      pixels = new Uint8Array(width * height);
      for (let i = 0; i < pixels.length; i++) pixels[i] = rgba[i * 4 + 3];
    }
    this.stats.rasterized += 1;
    this.stats.pixels += width * height;
    this.stats.rasterMs += performance.now() - start;
    return { width, height, left: -inkLeft, top, color, pixels };
  }
}

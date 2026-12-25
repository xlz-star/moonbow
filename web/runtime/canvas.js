// Canvas2D 渲染器：浏览器没有 WebGPU 时的回退。读的是和 WebGPU 渲染器同一份实例数据
// （WGSL 里各个 struct 的布局，见 gpu/shaders.mbt），逐个图元用 Canvas2D 画出来。
//
// 与着色器的差别（Canvas2D 画不出同样的像素）：
// - 连续圆角（超椭圆）按普通圆角画；
// - 渐变没有抖动；两个色标的 Oklab 线性渐变按 sRGB 插值，其余 Oklab 渐变把每段分成小段近似；
// - 阴影用 `filter: blur()`，边缘与着色器的高斯积分有细微差别；
// - 背景模糊用 `filter: blur()` 对已经画好的内容取样，颜色矩阵和液态玻璃不支持，
//   按普通模糊处理。
//
// Safari 的 Canvas2D 没有 `filter`（赋值被静默忽略），那里阴影改用画布自带的
// `shadowBlur`，背景模糊改成缩小后做三遍盒式模糊。

import { KIND, EFFECT } from "./moonbow.js";

const STRIDE = {
  [KIND.QUAD]: 52,
  [KIND.SHADOW]: 40,
  [KIND.SPRITE]: 36,
  [KIND.PATH_SPRITE]: 48,
  [KIND.POLY_SPRITE]: 36,
  [KIND.IMAGE]: 32,
  [KIND.BACKDROP_SHAPE]: 36,
  [KIND.GRADIENT_QUAD]: 64,
  [KIND.GRADIENT_SPRITE]: 64,
};

const MAX_TINTS = 16;

/** 最多记住这么多条解析好的路径。 */
const MAX_SHAPES = 256;

/** 转折超过 90 度的尖角削平，和其他渲染器用的 moon_zeno 一致。画布默认是 10。 */
const MITER_LIMIT = Math.SQRT2;

function makeCanvas(width, height) {
  if (typeof OffscreenCanvas !== "undefined") return new OffscreenCanvas(width, height);
  const canvas = document.createElement("canvas");
  canvas.width = width;
  canvas.height = height;
  return canvas;
}

function css(r, g, b, a) {
  return `rgba(${Math.round(r * 255)},${Math.round(g * 255)},${Math.round(b * 255)},${a})`;
}

/** 四个角半径取绝对值（连续圆角在这里按普通圆角画）。 */
function radii(d, o) {
  return [Math.abs(d[o]), Math.abs(d[o + 1]), Math.abs(d[o + 2]), Math.abs(d[o + 3])];
}

function zero(r) {
  return r[0] === 0 && r[1] === 0 && r[2] === 0 && r[3] === 0;
}

/** Oklab 换回 sRGB 编码值，同着色器的 `oklab_to_linear_srgb` 和 `linear_to_srgb`。 */
function oklabToSrgb([l, a, b, alpha]) {
  const l3 = (l + 0.3963377774 * a + 0.2158037573 * b) ** 3;
  const m3 = (l - 0.1055613458 * a - 0.0638541728 * b) ** 3;
  const s3 = (l - 0.0894841775 * a - 1.291485548 * b) ** 3;
  const encode = (v) => {
    const c = Math.min(1, Math.max(0, v));
    return c <= 0.0031308 ? c * 12.92 : 1.055 * c ** (1 / 2.4) - 0.055;
  };
  return [
    encode(4.0767416621 * l3 - 3.3077115913 * m3 + 0.2309699292 * s3),
    encode(-1.2684380046 * l3 + 2.6097574011 * m3 - 0.3413193965 * s3),
    encode(-0.0041960863 * l3 - 0.7034186147 * m3 + 1.707614701 * s3),
    alpha,
  ];
}

/** Oklab 渐变的每一段分成这么多小段，小段里按 sRGB 插值。 */
const OKLAB_STEPS = 16;

/** 用第 `index` 个槽里的渐变填充 `c` 的当前路径，槽的布局见 `GradientSlot`。 */
function fillSlotGradient(c, d, index, dx, dy) {
  const params = d.subarray(index * 64 + 24, index * 64 + 34);
  fillGradient(c, params, d.subarray((index + params[8]) * 64), dx, dy);
}

/**
 * 用渐变填充 `c` 的当前路径。`params` 是着色器 `GradientSlot` 的第 6 到 8 个 vec4，`colors` 从
 * 第一个色标开始；(`dx`, `dy`) 是画布原点在图元局部坐标里的位置。椭圆靠缩放圆形渐变画出来，
 * 路径已经按原来的变换定好，不受影响。
 */
function fillGradient(c, params, colors, dx, dy) {
  const [cx, cy, a, b, shape, space, opacity, turn, , count] = params;
  const x = cx - dx;
  const y = cy - dy;
  const stops = [];
  for (let k = 0; k < count; k++) {
    stops.push({ color: colors.subarray(k * 8, k * 8 + 4), at: colors[k * 8 + 4] });
  }
  const mix = (from, to, t) => from.color.map((v, i) => v + (to.color[i] - v) * t);
  const colorAt = (t) => {
    const i = stops.findIndex((stop) => t < stop.at);
    if (i === 0) return stops[0].color;
    if (i < 0) return stops[count - 1].color;
    return mix(stops[i - 1], stops[i], (t - stops[i - 1].at) / (stops[i].at - stops[i - 1].at));
  };
  const paint = ([r, g, bl, alpha]) => css(r, g, bl, alpha * opacity);
  const style = (color) => paint(space === 2 ? oklabToSrgb(color) : color);
  // Canvas 的色标位置只能在 0 到 1 之间：渐变线拉长到盖住所有色标。径向不能小于 0，扫描只有
  // 一圈，两头用那里的颜色截断
  const low = shape === 1 ? Math.min(0, stops[0].at) : 0;
  const high = shape === 3 ? 1 : Math.max(1, stops[count - 1].at);
  const addStops = (gradient) => {
    const inside = stops.filter((stop) => stop.at >= low && stop.at <= high);
    const all = [{ color: colorAt(low), at: low }, ...inside, { color: colorAt(high), at: high }];
    // 开头几个色标的位置正好是 low 时，`colorAt` 给的是硬边之后的颜色，换成之前的
    if (inside[0]?.at === low) all[0].color = inside[0].color;
    const put = (t, color) => gradient.addColorStop(Math.min(1, Math.max(0, (t - low) / (high - low))), style(color));
    all.forEach((stop, i) => {
      const previous = all[i - 1];
      if (space === 2 && previous && stop.at > previous.at) {
        for (let k = 1; k < OKLAB_STEPS; k++) {
          const t = k / OKLAB_STEPS;
          put(previous.at + (stop.at - previous.at) * t, mix(previous, stop, t));
        }
      }
      put(stop.at, stop.color);
    });
    return gradient;
  };
  c.save();
  if (shape === 1) {
    const scale = a * a + b * b;
    if (scale === 0) {
      c.fillStyle = style(colorAt(0.5));
    } else {
      const px = a / scale;
      const py = b / scale;
      c.fillStyle = addStops(
        c.createLinearGradient(x + (low - 0.5) * px, y + (low - 0.5) * py, x + (high - 0.5) * px, y + (high - 0.5) * py),
      );
    }
  } else if (shape === 3) {
    c.fillStyle = addStops(c.createConicGradient(turn * 2 * Math.PI - Math.PI / 2, x, y));
  } else if (a > 1e3 || b > 1e3) {
    // 半径几乎是 0：中心以外全是最后一个色标的颜色
    c.fillStyle = style(stops[count - 1].color);
  } else {
    c.translate(x, y);
    c.scale(1 / a, 1 / b);
    c.fillStyle = addStops(c.createRadialGradient(0, 0, 0, 0, 0, high));
  }
  c.fill();
  c.restore();
}

/** `copy` 的高斯模糊近似（没有 `filter` 时用）。返回的画布可能比 `copy` 小，按原尺寸画回即可。 */
function softBlur(copy, sigma) {
  let surface = copy;
  // 大半径先逐级减半，盒式模糊要处理的像素和半径都跟着变小
  while (sigma > 2 && surface.width > 1 && surface.height > 1) {
    const half = makeCanvas(Math.ceil(surface.width / 2), Math.ceil(surface.height / 2));
    half.getContext("2d").drawImage(surface, 0, 0, half.width, half.height);
    surface = half;
    sigma /= 2;
  }
  const c = surface.getContext("2d");
  const image = c.getImageData(0, 0, surface.width, surface.height);
  // 三遍宽 2r+1 的盒式模糊，方差合起来等于 sigma²
  boxBlur(image, Math.max(1, Math.round((Math.sqrt(4 * sigma * sigma + 1) - 1) / 2)));
  c.putImageData(image, 0, 0);
  return surface;
}

/** 原地做三遍盒式模糊，边缘像素向外延伸。按预乘颜色计算，透明处的边缘不发黑。 */
function boxBlur(image, radius) {
  const { data, width, height } = image;
  let from = new Float32Array(data.length);
  let to = new Float32Array(data.length);
  for (let i = 0; i < data.length; i += 4) {
    const alpha = data[i + 3] / 255;
    from[i] = data[i] * alpha;
    from[i + 1] = data[i + 1] * alpha;
    from[i + 2] = data[i + 2] * alpha;
    from[i + 3] = data[i + 3];
  }
  const norm = 1 / (2 * radius + 1);
  // 沿一个方向做一遍：`lines` 条线，每条 `length` 个像素，线间隔 `lineStep`，像素间隔 `step`
  const pass = (lines, length, lineStep, step) => {
    for (let line = 0; line < lines; line++) {
      for (let start = line * lineStep, end = start + 4; start < end; start++) {
        let sum = 0;
        for (let k = -radius; k <= radius; k++) sum += from[start + Math.min(length - 1, Math.max(0, k)) * step];
        for (let i = 0; i < length; i++) {
          to[start + i * step] = sum * norm;
          sum += from[start + Math.min(length - 1, i + radius + 1) * step] - from[start + Math.max(0, i - radius) * step];
        }
      }
    }
    [from, to] = [to, from];
  };
  for (let n = 0; n < 3; n++) {
    pass(height, width, width * 4, 4);
    pass(width, height, 4, width * 4);
  }
  for (let i = 0; i < data.length; i += 4) {
    const alpha = from[i + 3];
    const scale = alpha > 0 ? 255 / alpha : 0;
    data[i] = from[i] * scale;
    data[i + 1] = from[i + 1] * scale;
    data[i + 2] = from[i + 2] * scale;
    data[i + 3] = alpha;
  }
}

export function createCanvasRenderer(canvas) {
  const ctx = canvas.getContext("2d");
  if (!ctx) throw new Error("画布不能取得 2d 上下文");
  return new CanvasRenderer(canvas, ctx);
}

class CanvasRenderer {
  constructor(canvas, ctx) {
    this.canvas = canvas;
    this.root = ctx;
    this.ctx = ctx;
    this.inst = [];
    this.mono = [];
    this.color = [];
    this.images = new Map();
    /** 解析好的路径，按 SVG 原文找 */
    this.shapes = new Map();
    /** 这一帧的路径 */
    this.paths = [];
    this.layers = [];
    this.width = 0;
    this.height = 0;
    this.hasFilter = typeof ctx.filter === "string";
  }

  resize() {}

  // ---- 资源 ----

  atlasPage(color, page, width, rows, pixels) {
    const list = color ? this.color : this.mono;
    const image = new ImageData(width, rows);
    const out = image.data;
    if (color) {
      out.set(pixels);
    } else {
      // 单通道页是覆盖率：存成白色加 alpha，着色时用 source-in 换成目标颜色
      for (let i = 0, n = width * rows; i < n; i++) {
        const o = i * 4;
        out[o] = out[o + 1] = out[o + 2] = 255;
        out[o + 3] = pixels[i];
      }
    }
    const surface = makeCanvas(width, rows);
    surface.getContext("2d").putImageData(image, 0, 0);
    list[page] = { surface, width, rows, tints: new Map() };
  }

  /** 单通道页按颜色着色后的副本；同一页同一颜色只着色一次。 */
  tinted(page, r, g, b) {
    const key = `${r},${g},${b}`;
    let surface = page.tints.get(key);
    if (surface) return surface;
    if (page.tints.size >= MAX_TINTS) page.tints.clear();
    surface = makeCanvas(page.width, page.rows);
    const c = surface.getContext("2d");
    c.drawImage(page.surface, 0, 0);
    c.globalCompositeOperation = "source-in";
    c.fillStyle = css(r, g, b, 1);
    c.fillRect(0, 0, page.width, page.rows);
    page.tints.set(key, surface);
    return surface;
  }

  imageLevel(id, width, height, levels, level, pixels) {
    let entry = this.images.get(id);
    if (level === 0 || !entry) {
      entry = { levels: [], width, height };
      this.images.set(id, entry);
    }
    // 图片像素是预乘的，ImageData 要非预乘
    const data = new Uint8ClampedArray(pixels.length);
    for (let i = 0; i < pixels.length; i += 4) {
      const a = pixels[i + 3];
      if (a === 0 || a === 255) {
        data[i] = pixels[i];
        data[i + 1] = pixels[i + 1];
        data[i + 2] = pixels[i + 2];
      } else {
        data[i] = Math.min(255, Math.round((pixels[i] * 255) / a));
        data[i + 1] = Math.min(255, Math.round((pixels[i + 1] * 255) / a));
        data[i + 2] = Math.min(255, Math.round((pixels[i + 2] * 255) / a));
      }
      data[i + 3] = a;
    }
    const surface = makeCanvas(width, height);
    surface.getContext("2d").putImageData(new ImageData(data, width, height), 0, 0);
    entry.levels[level] = surface;
  }

  imageRemove(id) {
    this.images.delete(id);
  }

  instances(kind, count, data) {
    this.inst[kind] = data;
  }

  // ---- 路径和裁剪 ----

  roundRect(c, x, y, w, h, r) {
    c.beginPath();
    if (zero(r)) c.rect(x, y, w, h);
    else c.roundRect(x, y, w, h, r);
  }

  /** 把 (x, y, w, h) 加进当前裁剪区；整个范围已经在 mask 里时什么也不做。 */
  clipTo(c, mask, mr, x, y, w, h) {
    if (
      zero(mr) &&
      mask[0] <= x &&
      mask[1] <= y &&
      mask[0] + mask[2] >= x + w &&
      mask[1] + mask[3] >= y + h
    ) {
      return false;
    }
    this.roundRect(c, mask[0], mask[1], mask[2], mask[3], mr);
    c.clip();
    return true;
  }

  /**
   * 进入一个图元的坐标系：保存状态，先在窗口坐标里裁剪，再套上变换，再在局部坐标里
   * 按内容遮罩裁剪。调用方用完要 `restore`。没有变换并且裁剪范围已经包含整个图元时
   * 不建裁剪路径。图元的外框一般在最前面。
   */
  enter(d, o, maskOffset, transformOffset, clipOffset, [bx, by, bw, bh] = d.subarray(o, o + 4)) {
    const c = this.ctx;
    const t = transformOffset;
    const identity =
      d[o + t] === 1 &&
      d[o + t + 1] === 0 &&
      d[o + t + 2] === 0 &&
      d[o + t + 3] === 1 &&
      d[o + t + 4] === 0 &&
      d[o + t + 5] === 0;
    c.save();
    const clip = d.subarray(o + clipOffset, o + clipOffset + 4);
    const clipRadii = radii(d, o + clipOffset + 4);
    if (identity) {
      this.clipTo(c, clip, clipRadii, bx, by, bw, bh);
    } else {
      this.roundRect(c, clip[0], clip[1], clip[2], clip[3], clipRadii);
      c.clip();
      c.transform(d[o + t], d[o + t + 1], d[o + t + 2], d[o + t + 3], d[o + t + 4], d[o + t + 5]);
    }
    this.clipTo(
      c,
      d.subarray(o + maskOffset, o + maskOffset + 4),
      radii(d, o + maskOffset + 4),
      bx,
      by,
      bw,
      bh,
    );
    return { identity };
  }

  // ---- 图元 ----

  fillFor(c, bg, to, params, x, y, w, h) {
    const kind = params[3];
    if (kind === 0) return css(bg[0], bg[1], bg[2], bg[3]);
    const radians = (((params[0] % 360) - 90) * Math.PI) / 180;
    let dx = Math.cos(radians);
    let dy = Math.sin(radians);
    if (w > h) dy *= h / w;
    else dx *= w / h;
    const extent = Math.abs(dx) > Math.abs(dy) ? w : h;
    const length = Math.hypot(dx, dy);
    if (length === 0 || extent === 0) return css(bg[0], bg[1], bg[2], bg[3]);
    const ux = dx / length;
    const uy = dy / length;
    const cx = x + w / 2;
    const cy = y + h / 2;
    const gradient = c.createLinearGradient(
      cx - (ux * extent) / 2,
      cy - (uy * extent) / 2,
      cx + (ux * extent) / 2,
      cy + (uy * extent) / 2,
    );
    gradient.addColorStop(Math.min(1, Math.max(0, params[1])), css(bg[0], bg[1], bg[2], bg[3]));
    gradient.addColorStop(Math.min(1, Math.max(0, params[2])), css(to[0], to[1], to[2], to[3]));
    return gradient;
  }

  quads(start, count) {
    const d = this.inst[KIND.QUAD];
    if (!d) return;
    const c = this.ctx;
    for (let i = start; i < start + count; i++) {
      const o = i * 52;
      const x = d[o];
      const y = d[o + 1];
      const w = d[o + 2];
      const h = d[o + 3];
      // 不透明、没有圆角边框、没有变换的普通矩形：直接填，不保存状态
      const widths = d.subarray(o + 32, o + 36);
      const r = radii(d, o + 28);
      const hasBorder = widths[0] > 0 || widths[1] > 0 || widths[2] > 0 || widths[3] > 0;
      this.enter(d, o, 4, 36, 44);
      const fill = this.fillFor(c, d.subarray(o + 12, o + 16), d.subarray(o + 16, o + 20), d.subarray(o + 20, o + 24), x, y, w, h);
      if (d[o + 15] > 0 || d[o + 20 + 3] !== 0) {
        this.roundRect(c, x, y, w, h, r);
        c.fillStyle = fill;
        c.fill();
      }
      if (hasBorder) this.border(c, x, y, w, h, r, widths, d.subarray(o + 24, o + 28));
      c.restore();
    }
  }

  /** 边框：外圆角矩形减去按四边宽度内缩后的内圆角矩形。 */
  border(c, x, y, w, h, r, [top, right, bottom, left], [red, green, blue, alpha]) {
    const iw = w - left - right;
    const ih = h - top - bottom;
    c.beginPath();
    if (zero(r)) c.rect(x, y, w, h);
    else c.roundRect(x, y, w, h, r);
    if (iw > 0 && ih > 0) {
      const inner = [
        Math.max(0, r[0] - Math.max(top, left)),
        Math.max(0, r[1] - Math.max(top, right)),
        Math.max(0, r[2] - Math.max(bottom, right)),
        Math.max(0, r[3] - Math.max(bottom, left)),
      ];
      if (zero(inner)) c.rect(x + left, y + top, iw, ih);
      else c.roundRect(x + left, y + top, iw, ih, inner);
    }
    c.fillStyle = css(red, green, blue, alpha);
    c.fill("evenodd");
  }

  /** 多色标、径向和扫描渐变的矩形，槽的布局见 `GradientSlot`。 */
  gradientQuads(start, count) {
    const d = this.inst[KIND.GRADIENT_QUAD];
    if (!d) return;
    const c = this.ctx;
    for (let i = start; i < start + count; i++) {
      const o = i * 64;
      // 色标槽和空槽不是图元
      if (d[o + 63] !== 1) continue;
      const [x, y, w, h] = d.subarray(o, o + 4);
      const r = radii(d, o + 16);
      const widths = d.subarray(o + 20, o + 24);
      this.enter(d, o, 4, 36, 44);
      this.roundRect(c, x, y, w, h, r);
      fillSlotGradient(c, d, i, 0, 0);
      if (widths.some((width) => width > 0)) this.border(c, x, y, w, h, r, widths, d.subarray(o + 12, o + 16));
      c.restore();
    }
  }

  shadows(start, count) {
    const d = this.inst[KIND.SHADOW];
    if (!d) return;
    const c = this.ctx;
    for (let i = start; i < start + count; i++) {
      const o = i * 40;
      const sigma = d[o + 20];
      this.enter(d, o, 8, 24, 32);
      const color = css(d[o + 16], d[o + 17], d[o + 18], d[o + 19]);
      c.fillStyle = color;
      if (sigma > 0) {
        if (this.hasFilter) c.filter = `blur(${sigma}px)`;
        else this.castShadow(c, color, sigma);
      }
      this.roundRect(c, d[o], d[o + 1], d[o + 2], d[o + 3], radii(d, o + 4));
      c.fill();
      c.restore();
    }
  }

  /**
   * 让接下来填的图形只留下模糊的影子：图形本身挪到画布外，影子偏移回原处。偏移和模糊
   * 半径按设备像素，不受变换影响；`shadowBlur` 是两倍 sigma。调用方用 `restore` 复原。
   */
  castShadow(c, color, sigma) {
    const far = 4 * (this.width + this.height);
    const m = c.getTransform();
    c.setTransform(m.a, m.b, m.c, m.d, m.e - far, m.f);
    c.shadowColor = color;
    c.shadowOffsetX = far;
    c.shadowBlur = 2 * sigma;
    c.fillStyle = "#000";
  }

  sprites(page, start, count) {
    const d = this.inst[KIND.SPRITE];
    const entry = this.mono[page];
    if (!d || !entry) return;
    const c = this.ctx;
    for (let i = start; i < start + count; i++) {
      const o = i * 36;
      const { identity } = this.enter(d, o, 4, 20, 28);
      const surface = this.tinted(entry, d[o + 12], d[o + 13], d[o + 14]);
      c.globalAlpha = d[o + 15];
      c.imageSmoothingEnabled = !identity;
      c.drawImage(surface, d[o + 16], d[o + 17], d[o + 18], d[o + 19], d[o], d[o + 1], d[o + 2], d[o + 3]);
      c.restore();
    }
  }

  pathSprites(page, start, count) {
    const d = this.inst[KIND.PATH_SPRITE];
    const entry = this.mono[page];
    if (!d || !entry) return;
    const c = this.ctx;
    for (let i = start; i < start + count; i++) {
      const o = i * 48;
      const bx = d[o];
      const by = d[o + 1];
      const bw = d[o + 2];
      const bh = d[o + 3];
      const { identity } = this.enter(d, o, 4, 32, 40);
      c.imageSmoothingEnabled = !identity;
      const params = d.subarray(o + 20, o + 24);
      if (params[3] === 0) {
        const surface = this.tinted(entry, d[o + 12], d[o + 13], d[o + 14]);
        c.globalAlpha = d[o + 15];
        c.drawImage(surface, d[o + 28], d[o + 29], d[o + 30], d[o + 31], bx, by, bw, bh);
      } else {
        // 渐变着色：先把覆盖率画进临时画布，再按渐变用 source-in 着色
        const w = Math.max(1, Math.ceil(bw));
        const h = Math.max(1, Math.ceil(bh));
        const scratch = makeCanvas(w, h);
        const sc = scratch.getContext("2d");
        sc.drawImage(entry.surface, d[o + 28], d[o + 29], d[o + 30], d[o + 31], 0, 0, w, h);
        sc.globalCompositeOperation = "source-in";
        const gb = d.subarray(o + 24, o + 28);
        sc.fillStyle = this.fillFor(
          sc,
          d.subarray(o + 12, o + 16),
          d.subarray(o + 16, o + 20),
          params,
          gb[0] - bx,
          gb[1] - by,
          gb[2],
          gb[3],
        );
        sc.fillRect(0, 0, w, h);
        c.drawImage(scratch, bx, by, bw, bh);
      }
      c.restore();
    }
  }

  /** 用多色标、径向和扫描渐变着色的精灵：和 `pathSprites` 一样先画覆盖率，再着色。 */
  gradientSprites(page, start, count) {
    const d = this.inst[KIND.GRADIENT_SPRITE];
    const entry = this.mono[page];
    if (!d || !entry) return;
    const c = this.ctx;
    for (let i = start; i < start + count; i++) {
      const o = i * 64;
      if (d[o + 63] !== 1) continue;
      const [bx, by, bw, bh] = d.subarray(o, o + 4);
      const { identity } = this.enter(d, o, 4, 36, 44);
      c.imageSmoothingEnabled = !identity;
      const w = Math.max(1, Math.ceil(bw));
      const h = Math.max(1, Math.ceil(bh));
      const scratch = makeCanvas(w, h);
      const sc = scratch.getContext("2d");
      sc.drawImage(entry.surface, d[o + 12], d[o + 13], d[o + 14], d[o + 15], 0, 0, w, h);
      sc.globalCompositeOperation = "source-in";
      sc.beginPath();
      sc.rect(0, 0, w, h);
      fillSlotGradient(sc, d, i, bx, by);
      c.drawImage(scratch, bx, by, bw, bh);
      c.restore();
    }
  }

  /** 下一条路径，参数见 web/ffi.mbt 的 `js_gfx_path`。 */
  path(data, head, scale, stroke, cap, join, x, y, width, height) {
    let shape = this.shapes.get(data);
    if (!shape) {
      if (this.shapes.size >= MAX_SHAPES) this.shapes.clear();
      shape = new Path2D(data);
      this.shapes.set(data, shape);
    }
    this.paths.push({ shape, head, scale, stroke, cap, join, bounds: [x, y, width, height] });
  }

  /** 图元头的布局见着色器的 `PathSlot`；格子不用，直接让浏览器画原来的路径。 */
  pathShapes(start, count) {
    const d = this.inst[KIND.PATH];
    const c = this.ctx;
    for (const { shape, head, scale, stroke, cap, join, bounds } of this.paths.slice(start, start + count)) {
      const o = head * 32;
      const draw = (target, dx, dy, color) => {
        target.save();
        target.translate(d[o] - dx, d[o + 1] - dy);
        target.scale(scale, scale);
        if (stroke < 0) {
          target.fillStyle = color;
          target.fill(shape, d[o + 3] === 1 ? "evenodd" : "nonzero");
        } else {
          target.strokeStyle = color;
          target.lineWidth = stroke;
          target.lineCap = cap;
          target.lineJoin = join;
          target.miterLimit = MITER_LIMIT;
          target.stroke(shape);
        }
        target.restore();
      };
      this.enter(d, o, 4, 12, 20, bounds);
      if (d[o + 18] === 0) {
        draw(c, 0, 0, css(d[o + 28], d[o + 29], d[o + 30], d[o + 19]));
      } else {
        // 渐变着色：先把形状画进临时画布，再按渐变用 source-in 着色
        const x = Math.floor(bounds[0]);
        const y = Math.floor(bounds[1]);
        const w = Math.max(1, Math.ceil(bounds[0] + bounds[2]) - x);
        const h = Math.max(1, Math.ceil(bounds[1] + bounds[3]) - y);
        const scratch = makeCanvas(w, h);
        const sc = scratch.getContext("2d");
        draw(sc, x, y, "#fff");
        sc.globalCompositeOperation = "source-in";
        sc.beginPath();
        sc.rect(0, 0, w, h);
        fillGradient(sc, d.subarray(o + 32, o + 42), d.subarray(o + 64), x, y);
        c.drawImage(scratch, x, y);
      }
      c.restore();
    }
  }

  polySprites(page, start, count) {
    const d = this.inst[KIND.POLY_SPRITE];
    const entry = this.color[page];
    if (!d || !entry) return;
    const c = this.ctx;
    for (let i = start; i < start + count; i++) {
      const o = i * 36;
      const { identity } = this.enter(d, o, 4, 20, 28);
      c.globalAlpha = d[o + 16];
      c.imageSmoothingEnabled = !identity;
      c.drawImage(entry.surface, d[o + 12], d[o + 13], d[o + 14], d[o + 15], d[o], d[o + 1], d[o + 2], d[o + 3]);
      c.restore();
    }
  }

  imageSprites(id, start, count) {
    const d = this.inst[KIND.IMAGE];
    const image = this.images.get(id);
    if (!d || !image) return;
    const c = this.ctx;
    for (let i = start; i < start + count; i++) {
      const o = i * 32;
      const w = d[o + 2];
      // 按缩放比例选 mip 层，缩小时画质更好
      const scale = Math.max(1e-6, w / image.width);
      const level = Math.min(image.levels.length - 1, Math.max(0, Math.floor(-Math.log2(scale))));
      this.enter(d, o, 4, 16, 24);
      c.globalAlpha = d[o + 12];
      c.imageSmoothingEnabled = true;
      c.imageSmoothingQuality = "high";
      c.drawImage(image.levels[level], d[o], d[o + 1], d[o + 2], d[o + 3]);
      c.restore();
    }
  }

  // ---- 图层和背景模糊 ----

  beginLayer() {
    const layer = makeCanvas(this.width, this.height);
    this.layers.push({ surface: layer, parent: this.ctx });
    this.ctx = layer.getContext("2d");
  }

  endLayer(opacity) {
    const layer = this.layers.pop();
    this.ctx = layer.parent;
    this.ctx.save();
    this.ctx.globalAlpha = opacity;
    this.ctx.drawImage(layer.surface, 0, 0);
    this.ctx.restore();
  }

  backdrops(start, count) {
    const d = this.inst[KIND.BACKDROP_SHAPE];
    if (!d) return;
    const c = this.ctx;
    const surface = c.canvas;
    for (let i = start; i < start + count; i++) {
      const o = i * 36;
      const sigma = d[o + 16];
      const x = Math.max(0, Math.floor(d[o]));
      const y = Math.max(0, Math.floor(d[o + 1]));
      const w = Math.min(this.width - x, Math.ceil(d[o + 2]) + 1);
      const h = Math.min(this.height - y, Math.ceil(d[o + 3]) + 1);
      if (w <= 0 || h <= 0) continue;
      const pad = Math.ceil(sigma * 3);
      const sx = Math.max(0, x - pad);
      const sy = Math.max(0, y - pad);
      const sw = Math.min(this.width - sx, w + 2 * pad);
      const sh = Math.min(this.height - sy, h + 2 * pad);
      // 先把这一块背景拷出来，再以模糊的方式画回形状里
      const copy = makeCanvas(sw, sh);
      copy.getContext("2d").drawImage(surface, sx, sy, sw, sh, 0, 0, sw, sh);
      this.enter(d, o, 8, 20, 28);
      c.beginPath();
      const r = radii(d, o + 4);
      if (zero(r)) c.rect(d[o], d[o + 1], d[o + 2], d[o + 3]);
      else c.roundRect(d[o], d[o + 1], d[o + 2], d[o + 3], r);
      c.clip();
      c.globalAlpha = d[o + 17] > 0 ? d[o + 17] : 1;
      let source = copy;
      if (sigma > 0) {
        if (this.hasFilter) c.filter = `blur(${sigma}px)`;
        else source = softBlur(copy, sigma);
      }
      c.drawImage(source, sx, sy, sw, sh);
      c.restore();
    }
  }

  // ---- 一帧 ----

  beginFrame(width, height, background) {
    if (this.canvas.width !== width) this.canvas.width = width;
    if (this.canvas.height !== height) this.canvas.height = height;
    this.width = width;
    this.height = height;
    this.ctx = this.root;
    this.layers = [];
    this.inst = [];
    this.paths = [];
    const c = this.ctx;
    c.setTransform(1, 0, 0, 1, 0, 0);
    c.globalAlpha = 1;
    c.globalCompositeOperation = "copy";
    c.fillStyle = css(background[0], background[1], background[2], background[3]);
    c.fillRect(0, 0, width, height);
    c.globalCompositeOperation = "source-over";
  }

  draw(kind, arg, start, count) {
    switch (kind) {
      case KIND.QUAD:
        return this.quads(start, count);
      case KIND.SHADOW:
        return this.shadows(start, count);
      case KIND.SPRITE:
        return this.sprites(arg, start, count);
      case KIND.PATH_SPRITE:
        return this.pathSprites(arg, start, count);
      case KIND.POLY_SPRITE:
        return this.polySprites(arg, start, count);
      case KIND.IMAGE:
        return this.imageSprites(arg, start, count);
      case KIND.GRADIENT_QUAD:
        return this.gradientQuads(start, count);
      case KIND.GRADIENT_SPRITE:
        return this.gradientSprites(arg, start, count);
      case KIND.PATH:
        return this.pathShapes(start, count);
    }
  }

  effect(kind, start, count, from, to, opacity) {
    switch (kind) {
      case EFFECT.BEGIN_LAYER:
        for (let i = 0; i < count; i++) this.beginLayer();
        break;
      case EFFECT.END_LAYER:
        for (let i = 0; i < count; i++) this.endLayer(opacity);
        break;
      case EFFECT.BACKDROP:
        this.backdrops(start, count);
        break;
    }
  }

  endFrame() {
    while (this.layers.length > 0) this.endLayer(1);
  }

  /** 对应 WebGPU 渲染器的同名方法：Canvas2D 当场画完，没有出错就是成功。 */
  async finished() {
    return true;
  }

  /** 画布留给下一个渲染器：重设宽度会清空内容和出错时留下的绘制状态。 */
  release() {
    this.canvas.width = this.canvas.width;
  }
}

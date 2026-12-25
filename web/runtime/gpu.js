// WebGPU 渲染器：与原生后端（gpu/scene_renderer.mbt）同一套着色器、同一套实例数据布局和
// 批次顺序。MoonBit 一侧把一帧拆成 `beginFrame`、各种上传、`draw`/`effect` 命令和
// `endFrame`，这里把它们翻译成 WebGPU 的命令。

import { KIND, EFFECT } from "./moonbow.js";

// 各类图元的实例缓冲：着色器里的绑定号、每个实例的字节数、入口函数的后缀、
// 用到第 1 组（图集或图片纹理）时的资源形态。
const KINDS = {
  [KIND.QUAD]: { name: "quad", binding: 1, stride: 208 },
  [KIND.SHADOW]: { name: "shadow", binding: 2, stride: 160 },
  [KIND.SPRITE]: { name: "sprite", binding: 3, stride: 144 },
  [KIND.POLY_SPRITE]: { name: "poly_sprite", binding: 4, stride: 144 },
  [KIND.IMAGE]: { name: "image", binding: 5, stride: 128 },
  [KIND.PATH_SPRITE]: { name: "path_sprite", binding: 6, stride: 192 },
  [KIND.BACKDROP]: { name: "backdrop", binding: 7, stride: 256 },
  [KIND.GRADIENT_QUAD]: { name: "gradient_quad", binding: 8, stride: 256 },
  [KIND.GRADIENT_SPRITE]: { name: "gradient_sprite", binding: 9, stride: 256 },
  [KIND.PATH]: { name: "path", binding: 10, stride: 128 },
};

const INITIAL_CAPACITY = 16;

const BLEND = {
  color: { operation: "add", srcFactor: "src-alpha", dstFactor: "one-minus-src-alpha" },
  alpha: { operation: "add", srcFactor: "one", dstFactor: "one-minus-src-alpha" },
};

/**
 * 创建 WebGPU 渲染器。所有可能失败的步骤（适配器、设备、着色器编译、管线创建）都在这里
 * 做完，失败时抛出异常，宿主据此退回 Canvas2D；画布的 webgpu 上下文最后才取，
 * 失败不会占用画布。
 */
export async function createGpuRenderer(canvas, shaderSource) {
  if (!navigator.gpu) throw new Error("浏览器没有 WebGPU");
  const adapter = await navigator.gpu.requestAdapter();
  if (!adapter) throw new Error("没有可用的 WebGPU 适配器");
  const device = await adapter.requestDevice();
  try {
    const module = device.createShaderModule({ code: shaderSource });
    const info = await module.getCompilationInfo();
    const problems = info.messages.filter((m) => m.type === "error");
    if (problems.length > 0) {
      throw new Error(
        "着色器编译失败：" + problems.map((m) => `${m.lineNum}:${m.linePos} ${m.message}`).join("；"),
      );
    }
    const format = navigator.gpu.getPreferredCanvasFormat();
    const renderer = new GpuRenderer(canvas, device, module, format);
    // 把全部管线建一遍：校验错误在这里暴露，而不是在第一次绘制时
    device.pushErrorScope("validation");
    for (const kind of Object.keys(KINDS)) renderer.pipelineFor(Number(kind));
    const error = await device.popErrorScope();
    if (error) throw new Error(`管线创建失败：${error.message}`);
    const context = canvas.getContext("webgpu");
    if (!context) throw new Error("画布不能取得 webgpu 上下文");
    context.configure({ device, format, alphaMode: "opaque" });
    renderer.context = context;
    device.addEventListener?.("uncapturederror", (e) => console.error("Moonbow：WebGPU 错误", e.error.message));
    return renderer;
  } catch (error) {
    device.destroy();
    throw error;
  }
}

class GpuRenderer {
  constructor(canvas, device, module, format) {
    this.canvas = canvas;
    this.device = device;
    // 设备已经丢失，不管什么原因
    this.gone = false;
    // 设备意外丢失时兑现，值是原因。主动销毁（`release`，或页面自己调 `device.destroy()`）不算
    this.lost = device.lost.then((info) => {
      this.gone = true;
      return info.reason === "destroyed" ? new Promise(() => {}) : `WebGPU 设备丢失：${info.message}`;
    });
    this.module = module;
    this.format = format;
    this.queue = device.queue;
    this.context = null;
    this.globals = device.createBuffer({
      size: 16,
      usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST,
    });
    this.sampler = device.createSampler({
      addressModeU: "clamp-to-edge",
      addressModeV: "clamp-to-edge",
      magFilter: "linear",
      minFilter: "linear",
      mipmapFilter: "linear",
      lodMinClamp: 0,
      lodMaxClamp: 32,
    });
    this.pipelines = new Map();
    this.buffers = new Map();
    this.mono = [];
    this.color = [];
    this.images = new Map();
    this.width = 0;
    this.height = 0;
    this.targets = [];
    this.layers = [];
    this.workWidth = 0;
    this.workHeight = 0;
    this.blurPlan = { width: 0, height: 0, layers: 0, passes: [] };
    this.encoder = null;
    this.pass = null;
    this.screen = null;
    this.background = [1, 1, 1, 1];
  }

  resize() {
    // 画布尺寸变了：交换链纹理和中间纹理在下一帧按新尺寸重建
    this.releaseTargets();
  }

  // ---- 管线和实例缓冲 ----

  pipelineFor(kind) {
    let entry = this.pipelines.get(kind);
    if (entry) return entry;
    const spec = KINDS[kind];
    const pipeline = this.device.createRenderPipeline({
      layout: "auto",
      vertex: { module: this.module, entryPoint: `vs_${spec.name}` },
      fragment: {
        module: this.module,
        entryPoint: `fs_${spec.name}`,
        targets: [{ format: this.format, blend: BLEND }],
      },
      primitive: { topology: "triangle-strip" },
    });
    entry = { pipeline, layout0: pipeline.getBindGroupLayout(0), textureLayout: null };
    this.pipelines.set(kind, entry);
    return entry;
  }

  textureLayout(kind) {
    const entry = this.pipelineFor(kind);
    entry.textureLayout ??= entry.pipeline.getBindGroupLayout(1);
    return entry.textureLayout;
  }

  /** 某类图元的实例缓冲，容量不够时按 2 倍扩容并重建绑定组。 */
  instanceBuffer(kind, count) {
    const spec = KINDS[kind];
    let buf = this.buffers.get(kind);
    if (buf && buf.capacity >= count) return buf;
    let capacity = buf ? buf.capacity : INITIAL_CAPACITY;
    while (capacity < count) capacity *= 2;
    buf?.buffer.destroy();
    const { layout0 } = this.pipelineFor(kind);
    const buffer = this.device.createBuffer({
      size: capacity * spec.stride,
      usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_DST,
    });
    const bindGroup = this.device.createBindGroup({
      layout: layout0,
      entries: [
        { binding: 0, resource: { buffer: this.globals } },
        { binding: spec.binding, resource: { buffer } },
      ],
    });
    buf = { buffer, bindGroup, capacity };
    this.buffers.set(kind, buf);
    return buf;
  }

  instances(kind, count, data) {
    if (count === 0) return;
    const buf = this.instanceBuffer(kind, count);
    this.queue.writeBuffer(buf.buffer, 0, data.buffer, data.byteOffset, count * KINDS[kind].stride);
  }

  // ---- 纹理 ----

  atlasPage(color, page, width, rows, pixels) {
    const list = color ? this.color : this.mono;
    let entry = list[page];
    if (!entry || entry.height !== rows) {
      entry?.texture.destroy();
      const texture = this.device.createTexture({
        size: [width, rows],
        format: color ? "rgba8unorm" : "r8unorm",
        usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST,
      });
      entry = { texture, view: texture.createView(), height: rows, groups: new Map() };
      list[page] = entry;
    }
    this.queue.writeTexture(
      { texture: entry.texture },
      pixels,
      { bytesPerRow: width * (color ? 4 : 1), rowsPerImage: rows },
      [width, rows],
    );
  }

  /** 图集页对应某一类图元管线的绑定组；自动布局的绑定组只能配创建它的那条管线。 */
  atlasGroup(entry, kind) {
    let group = entry.groups.get(kind);
    if (!group) {
      group = this.device.createBindGroup({
        layout: this.textureLayout(kind),
        entries: [{ binding: 0, resource: entry.view }],
      });
      entry.groups.set(kind, group);
    }
    return group;
  }

  imageLevel(id, width, height, levels, level, pixels) {
    let entry = this.images.get(id);
    if (level === 0 || !entry) {
      entry?.texture.destroy();
      const texture = this.device.createTexture({
        size: [width, height],
        format: "rgba8unorm",
        mipLevelCount: levels,
        usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST,
      });
      entry = { texture, group: null };
      this.images.set(id, entry);
    }
    this.queue.writeTexture(
      { texture: entry.texture, mipLevel: level },
      pixels,
      { bytesPerRow: width * 4, rowsPerImage: height },
      [width, height],
    );
    if (level === levels - 1) {
      entry.group = this.device.createBindGroup({
        layout: this.textureLayout(KIND.IMAGE),
        entries: [
          { binding: 0, resource: entry.texture.createView() },
          { binding: 1, resource: this.sampler },
        ],
      });
    }
  }

  imageRemove(id) {
    this.images.get(id)?.texture.destroy();
    this.images.delete(id);
  }

  newTarget(width, height) {
    const texture = this.device.createTexture({
      size: [width, height],
      format: this.format,
      usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.RENDER_ATTACHMENT,
    });
    const view = texture.createView();
    const group = this.device.createBindGroup({
      layout: this.textureLayout(KIND.BACKDROP),
      entries: [
        { binding: 0, resource: view },
        { binding: 1, resource: this.sampler },
      ],
    });
    return { texture, view, group };
  }

  releaseTargets() {
    for (const t of this.targets) t.texture.destroy();
    for (const t of this.layers) t.texture.destroy();
    this.targets = [];
    this.layers = [];
    this.workWidth = 0;
    this.workHeight = 0;
  }

  // ---- 背景模糊 ----

  /** 对应 `SceneRenderer::prepare_blur`：按计划准备图层和模糊用的工作纹理。 */
  blur(width, height, layers, passes) {
    this.blurPlan = { width, height, layers, passes };
    while (this.layers.length < layers) this.layers.push(this.newTarget(this.width, this.height));
    if (width === 0) return;
    if (this.targets.length === 0) {
      this.targets.push(this.newTarget(this.width, this.height));
    } else if (this.workWidth >= width && this.workHeight >= height) {
      return;
    } else {
      // 扩大模糊工作区时，保留分辨率未变的根纹理和图层
      this.targets.pop().texture.destroy();
      this.targets.pop().texture.destroy();
    }
    this.workWidth = width;
    this.workHeight = height;
    for (let i = 0; i < 2; i++) this.targets.push(this.newTarget(width, height));
  }

  attachment(index) {
    return index >= 3 ? this.layers[index - 3] : this.targets[index];
  }

  filterPass(index) {
    const plan = this.blurPlan;
    const p = plan.passes[index];
    const dest =
      p.target < 0 || (p.target === 0 && plan.width === 0)
        ? this.screen
        : this.attachment(p.target).view;
    const pass = this.encoder.beginRenderPass({
      colorAttachments: [
        p.load
          ? { view: dest, loadOp: "load", storeOp: "store" }
          : { view: dest, loadOp: "clear", clearValue: { r: 0, g: 0, b: 0, a: 0 }, storeOp: "store" },
      ],
    });
    pass.setViewport(0, 0, p.width, p.height, 0, 1);
    if (p.source < 0) return pass;
    const { pipeline } = this.pipelineFor(KIND.BACKDROP);
    pass.setPipeline(pipeline);
    pass.setBindGroup(0, this.buffers.get(KIND.BACKDROP).bindGroup);
    pass.setBindGroup(1, this.attachment(p.source).group);
    pass.draw(4, 1, 0, index);
    return pass;
  }

  // ---- 一帧 ----

  beginFrame(width, height, background) {
    if (this.width !== width || this.height !== height) {
      this.releaseTargets();
      this.width = width;
      this.height = height;
      if (this.canvas.width !== width) this.canvas.width = width;
      if (this.canvas.height !== height) this.canvas.height = height;
      this.queue.writeBuffer(this.globals, 0, new Float32Array([width, height, 0, 0]));
    }
    this.background = background;
    this.blurPlan = { width: 0, height: 0, layers: 0, passes: [] };
    this.encoder = this.device.createCommandEncoder();
    this.screen = this.context.getCurrentTexture().createView();
    this.pass = null;
  }

  ensurePass() {
    if (this.pass) return this.pass;
    const active = this.blurPlan.width > 0;
    const [r, g, b, a] = this.background;
    this.pass = this.encoder.beginRenderPass({
      colorAttachments: [
        {
          view: active ? this.targets[0].view : this.screen,
          loadOp: "clear",
          clearValue: { r, g, b, a },
          storeOp: "store",
        },
      ],
    });
    return this.pass;
  }

  draw(kind, arg, start, count) {
    const pass = this.ensurePass();
    const { pipeline } = this.pipelineFor(kind);
    const buf = this.buffers.get(kind);
    if (!buf) return;
    pass.setPipeline(pipeline);
    pass.setBindGroup(0, buf.bindGroup);
    if (kind === KIND.SPRITE || kind === KIND.PATH_SPRITE || kind === KIND.GRADIENT_SPRITE) {
      const entry = this.mono[arg];
      if (!entry) return;
      pass.setBindGroup(1, this.atlasGroup(entry, kind));
    } else if (kind === KIND.POLY_SPRITE) {
      const entry = this.color[arg];
      if (!entry) return;
      pass.setBindGroup(1, this.atlasGroup(entry, kind));
    } else if (kind === KIND.IMAGE) {
      const image = this.images.get(arg);
      if (!image?.group) return;
      pass.setBindGroup(1, image.group);
    }
    pass.draw(4, count, 0, start);
  }

  effect(kind, start, count, from, to) {
    this.ensurePass();
    for (let i = from; i < to; i++) {
      this.pass.end();
      this.pass = this.filterPass(i);
    }
  }

  endFrame() {
    this.ensurePass();
    this.pass.end();
    const plan = this.blurPlan;
    if (plan.width > 0) {
      const present = this.filterPass(plan.passes.length - 1);
      present.end();
    }
    this.queue.submit([this.encoder.finish()]);
    this.encoder = null;
    this.pass = null;
  }

  /** GPU 执行完已经提交的命令时兑现，值是设备还在不在。 */
  async finished() {
    await this.queue.onSubmittedWorkDone();
    return !this.gone;
  }

  /** 释放全部 GPU 资源，画布留给下一个渲染器。 */
  release() {
    this.device.destroy();
  }
}

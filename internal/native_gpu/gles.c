#if defined(__ANDROID__) || defined(__OHOS__)
#include <EGL/egl.h>
#include <GLES3/gl3.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "moonbit.h"
#include "gles_shaders.h"
#include "waker.h"

#ifdef __OHOS__
#include <hilog/log.h>
#include <stdio.h>
static void log_error(const char *text) {
  OH_LOG_Print(LOG_APP, LOG_ERROR, 0, "Moonbow GLES", "%{public}s", text);
}
#define LOGE(...) do { char msg[2304]; snprintf(msg, sizeof(msg), __VA_ARGS__); log_error(msg); } while (0)
#else
#include <android/log.h>
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, "Moonbow GLES", __VA_ARGS__)
#endif

// 绑定号与 WGSL 和 native.mbt 一致，块大小由 Naga 按实例步长生成。
#define SHADERS(binding, kind) {#kind, vs_##kind, fs_##kind, gpui_block_##binding}
static const struct {
  const char *name, *vs, *fs;
  GLsizeiptr block;
} shaders[] = {
    SHADERS(1, quad), SHADERS(2, shadow), SHADERS(3, sprite),
    SHADERS(4, poly_sprite), SHADERS(5, image), SHADERS(6, path_sprite),
    SHADERS(7, backdrop), SHADERS(8, gradient_quad), SHADERS(9, gradient_sprite),
    SHADERS(10, path)};

typedef struct {
  GLuint program, instances;
  GLint first_instance;
  GLintptr offset;
} Pipeline;

typedef struct {
  EGLDisplay display;
  EGLContext context;
  EGLSurface draw, read;
} Current;

typedef struct {
  GLuint fbo, name;
  GLsizei width, height;
} Attachment;

typedef struct {
  EGLDisplay display;
  EGLConfig config;
  EGLContext context;
  EGLSurface surface;
  Current previous;
  EGLNativeWindowType window;
  uint32_t width, height;
  GLuint viewport;
  GLint sample_buffers;
  int opaque;
  Attachment *attachments;
  int capacity;
  Pipeline pipelines[sizeof(shaders) / sizeof(shaders[0])];
#ifdef __ANDROID__
  struct FrameQueue *queue, *recording;
  // 帧录制和回放互斥。仅根纹理使用此矩形，工作纹理和窗口始终独立绘制。
  GLint damage[4];
#endif
} Renderer;

typedef struct {
  Renderer *renderer;
  GLuint name;
  int32_t width, height, channels, levels;
} Texture;

static EGLint egl_error(const char *action) {
  EGLint code = eglGetError();
  LOGE("%s: EGL 0x%x", action, code);
  return code;
}

static GLenum gl_error(const char *action) {
  GLenum code = glGetError();
  if (code) LOGE("%s: GL 0x%x", action, code);
  return code;
}

// UI 线程通常没有其他 EGL 上下文，帧间保持绑定。若宿主已有上下文，保存并在
// 帧末（包括上传失败时）恢复它的读写表面。切换离屏 pbuffer 时也要重新绑定。
static int activate(Renderer *r, EGLSurface surface, Current *previous) {
  EGLContext current = eglGetCurrentContext();
  if (current == r->context && surface == r->surface) return 1;
  if (current != EGL_NO_CONTEXT && current != r->context) {
    previous->display = eglGetCurrentDisplay();
    previous->draw = eglGetCurrentSurface(EGL_DRAW);
    previous->read = eglGetCurrentSurface(EGL_READ);
  }
  if (!eglMakeCurrent(r->display, surface, surface, r->context)) {
    egl_error("eglMakeCurrent");
    return 0;
  }
  if (current != r->context) previous->context = current;
  return 1;
}

static void restore(Current *previous) {
  if (previous->context == EGL_NO_CONTEXT) return;
  if (!eglMakeCurrent(previous->display, previous->draw, previous->read, previous->context))
    egl_error("restore eglMakeCurrent");
  previous->context = EGL_NO_CONTEXT;
}

#ifdef __ANDROID__
#include "android_frames.h"
#else
// eglSwapBuffers 当场返回结果，没有提交之后才知道的失败。
uint32_t gpui_native_frame_status(Renderer *r, int32_t wait) {
  (void)r;
  (void)wait;
  return 0;
}
#endif

void gpui_native_log(moonbit_bytes_t message) { LOGE("%s", (const char *)message); }

void gpui_native_release(Renderer *r) {
#ifdef __ANDROID__
  stop_queue(r);
#endif
  restore(&r->previous);
  if (r->context && eglGetCurrentContext() == r->context)
    eglMakeCurrent(r->display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
  // 上下文不与其他渲染器共享，销毁时一并回收程序、缓冲和纹理，设备丢失时也无需 GL 调用。
  if (r->surface) eglDestroySurface(r->display, r->surface);
  if (r->context) eglDestroyContext(r->display, r->context);
  eglTerminate(r->display);
  free(r->attachments);
  free(r);
}

static int create_window_surface(Renderer *r) {
  r->surface = eglCreateWindowSurface(r->display, r->config, r->window, NULL);
  if (r->surface) return 1;
  egl_error("eglCreateWindowSurface");
  return 0;
}

// 宿主持有原生窗口直到 EGLSurface 销毁。句柄为 0 时创建离屏表面。
// 移动端没有透明窗口，`transparent` 不起作用。
Renderer *gpui_native_new(uint64_t handle, int32_t transparent) {
  (void)transparent;
  Renderer *r = calloc(1, sizeof(*r));
  if (!r) return NULL;
  r->display = eglGetDisplay(EGL_DEFAULT_DISPLAY);
  if (!r->display || !eglInitialize(r->display, NULL, NULL)) {
    egl_error("eglInitialize");
    free(r);
    return NULL;
  }
  r->window = (EGLNativeWindowType)(uintptr_t)handle;
  const EGLint attrs[] = {
      EGL_SURFACE_TYPE, r->window ? EGL_WINDOW_BIT : EGL_PBUFFER_BIT,
      EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT,
      EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8,
      EGL_NONE};
  EGLint count;
  if (!eglChooseConfig(r->display, attrs, &r->config, 1, &count) || !count) {
    egl_error("eglChooseConfig RGBA8");
    goto fail;
  }
  const EGLint version[] = {EGL_CONTEXT_MAJOR_VERSION, 3, EGL_CONTEXT_MINOR_VERSION, 0, EGL_NONE};
  r->context = eglCreateContext(r->display, r->config, EGL_NO_CONTEXT, version);
  if (!r->context) {
    egl_error("eglCreateContext ES 3.0");
    goto fail;
  }
  if (r->window && !create_window_surface(r)) goto fail;
  return r;
fail:
  gpui_native_release(r);
  return NULL;
}

int32_t gpui_native_resize(Renderer *r, uint32_t width, uint32_t height) {
  if (r->width == width && r->height == height) return 1;
  if (width > INT32_MAX || height > INT32_MAX) return 0;
#ifdef __ANDROID__
  // SurfaceView 改变尺寸后，部分驱动到下一次 swap 才换掉旧缓冲。失焦后可能
  // 不再有下一帧。只在尺寸滞后时重建窗口表面，保留上下文、管线和纹理。
  if (r->window && r->width) {
    EGLint w, h;
    if (!eglQuerySurface(r->display, r->surface, EGL_WIDTH, &w) ||
        !eglQuerySurface(r->display, r->surface, EGL_HEIGHT, &h)) {
      egl_error("eglQuerySurface");
      return 0;
    }
    if (w != (EGLint)width || h != (EGLint)height) {
      if (eglGetCurrentContext() == r->context &&
          !eglMakeCurrent(r->display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT)) {
        egl_error("eglMakeCurrent");
        return 0;
      }
      if (!eglDestroySurface(r->display, r->surface)) {
        egl_error("eglDestroySurface");
        return 0;
      }
      if (!create_window_surface(r)) return 0;
    }
  }
#endif
  // 窗口缓冲随平台视图的布局调整，不能在这里固定尺寸。
  EGLSurface target = r->surface;
  if (!r->window) {
    const EGLint size[] = {EGL_WIDTH, (EGLint)width, EGL_HEIGHT, (EGLint)height, EGL_NONE};
    target = eglCreatePbufferSurface(r->display, r->config, size);
    if (!target) {
      egl_error("eglCreatePbufferSurface");
      return 0;
    }
  }
  Current previous = {0};
  if (!activate(r, target, &previous)) {
    if (!r->window) eglDestroySurface(r->display, target);
    return 0;
  }
  if (!r->viewport) {
    GLint major;
    glGetIntegerv(GL_MAJOR_VERSION, &major);
    if (major < 3) {
      LOGE("OpenGL ES 3.0 required, got %d", major);
      goto fail;
    }
    glDisable(GL_DITHER);
    glGetIntegerv(GL_SAMPLE_BUFFERS, &r->sample_buffers);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
    // WGSL 输出非预乘颜色，RGB 在混合时乘一次源 alpha，alpha 本身不再相乘。
    glEnable(GL_BLEND);
    glBlendFuncSeparate(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA, GL_ONE, GL_ONE_MINUS_SRC_ALPHA);
    glGenBuffers(1, &r->viewport);
  }
  const GLfloat viewport[] = {(float)width, (float)height, 0, 0};
  glBindBuffer(GL_UNIFORM_BUFFER, r->viewport);
  glBufferData(GL_UNIFORM_BUFFER, sizeof(viewport), viewport, GL_STATIC_DRAW);
  glBindBufferBase(GL_UNIFORM_BUFFER, 0, r->viewport);
  glViewport(0, 0, width, height);
  if (gl_error("resize")) goto fail;
  if (!r->window && r->surface) eglDestroySurface(r->display, r->surface);
  r->surface = target;
  r->width = width;
  r->height = height;
  restore(&previous);
  return 1;
fail:
  restore(&previous);
  if (!r->window) {
    if (eglGetCurrentContext() == r->context)
      eglMakeCurrent(r->display, r->surface, r->surface, r->surface ? r->context : EGL_NO_CONTEXT);
    eglDestroySurface(r->display, target);
  }
  return 0;
}

static GLuint compile(GLenum type, const char *name, const char *source) {
  GLuint shader = glCreateShader(type);
  if (!shader) return 0;
  glShaderSource(shader, 1, &source, NULL);
  glCompileShader(shader);
  GLint ok;
  glGetShaderiv(shader, GL_COMPILE_STATUS, &ok);
  if (ok) return shader;
  char log[2048];
  glGetShaderInfoLog(shader, sizeof(log), NULL, log);
  LOGE("%s %s: %s", name, type == GL_VERTEX_SHADER ? "vertex" : "fragment", log);
  glDeleteShader(shader);
  return 0;
}

static int create_pipeline(Pipeline *p, int index) {
  const char *name = shaders[index].name;
  GLuint vs = compile(GL_VERTEX_SHADER, name, shaders[index].vs);
  if (!vs) return 0;
  GLuint fs = compile(GL_FRAGMENT_SHADER, name, shaders[index].fs);
  if (!fs) {
    glDeleteShader(vs);
    return 0;
  }
  GLuint program = glCreateProgram();
  if (program) {
    glAttachShader(program, vs);
    glAttachShader(program, fs);
    glLinkProgram(program);
  }
  glDeleteShader(vs);
  glDeleteShader(fs);
  if (!program) return 0;
  GLint linked;
  glGetProgramiv(program, GL_LINK_STATUS, &linked);
  if (!linked) {
    char log[2048];
    glGetProgramInfoLog(program, sizeof(log), NULL, log);
    LOGE("%s link: %s", name, log);
    glDeleteProgram(program);
    return 0;
  }
  p->first_instance = glGetUniformLocation(program, "naga_vs_first_instance");
  if (p->first_instance < 0) {
    LOGE("%s: missing naga_vs_first_instance", name);
    glDeleteProgram(program);
    return 0;
  }
  // 视口的 UBO 绑定到 0，图元实例绑定到和 WGSL 相同的 1..10。
  GLint blocks;
  glGetProgramiv(program, GL_ACTIVE_UNIFORM_BLOCKS, &blocks);
  for (GLint i = 0; i < blocks; i++) {
    char block[64];
    glGetActiveUniformBlockName(program, i, sizeof(block), NULL, block);
    glUniformBlockBinding(program, i, strncmp(block, "Globals_", 8) ? index + 1 : 0);
  }
  p->program = program;
  glGenBuffers(1, &p->instances);
  return 1;
}

int32_t gpui_native_prepare(Renderer *r) {
  return activate(r, r->surface, &r->previous);
}

int32_t gpui_native_instances(Renderer *r, int32_t binding, const float *data, int32_t count) {
#ifdef __ANDROID__
  if (r->recording) return record_instances(r->recording, binding, data, count);
#endif
  int index = binding - 1;
  Pipeline *p = &r->pipelines[index];
  if (!p->program && !create_pipeline(p, index)) goto fail;
  GLsizeiptr bytes = (GLsizeiptr)count * sizeof(float);
  GLsizeiptr block = shaders[index].block;
  // 末块也要能绑定完整 UBO，但只从 MoonBit 暂存区读取实际上传的字节数。
  GLsizeiptr capacity = (bytes + block - 1) / block * block;
  glBindBuffer(GL_UNIFORM_BUFFER, p->instances);
  glBufferData(GL_UNIFORM_BUFFER, capacity, NULL, GL_STREAM_DRAW);
  glBufferSubData(GL_UNIFORM_BUFFER, 0, bytes, data);
  if (gl_error("instances")) goto fail;
  p->offset = -1;
  return 1;
fail:
  restore(&r->previous);
  return 0;
}

Texture *gpui_native_texture(Renderer *r, int32_t width, int32_t height, int32_t channels, int32_t levels) {
#ifdef __ANDROID__
  // 录制时仅在有新图集或图片需要上传的帧才接管 EGL。
  if (r->recording && !activate(r, r->surface, &r->previous)) return NULL;
#endif
  if (width <= 0 || height <= 0 || levels <= 0) goto fail;
  Texture *t = malloc(sizeof(*t));
  if (!t) goto fail;
  *t = (Texture){r, 0, width, height, channels, levels};
  glGenTextures(1, &t->name);
  glBindTexture(GL_TEXTURE_2D, t->name);
  glTexStorage2D(GL_TEXTURE_2D, levels, channels == 1 ? GL_R8 : GL_RGBA8, width, height);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, levels > 1 ? GL_LINEAR_MIPMAP_LINEAR : GL_LINEAR);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
  if (!gl_error("texture")) return t;
  glDeleteTextures(1, &t->name);
  free(t);
fail:
  restore(&r->previous);
  return NULL;
}

int32_t gpui_native_write(Renderer *r, Texture *t, int32_t level, moonbit_bytes_t data) {
  if (level < 0 || level >= t->levels) goto fail;
  int32_t width = t->width >> level, height = t->height >> level;
  if (!width) width = 1;
  if (!height) height = 1;
  if (Moonbit_array_length(data) != (int64_t)width * height * t->channels) goto fail;
  // 纹理坐标仍以首行作为 y=0，图集和图片均按 MoonBit 字节顺序上传。
  glBindTexture(GL_TEXTURE_2D, t->name);
  glTexSubImage2D(GL_TEXTURE_2D, level, 0, 0, width, height,
                  t->channels == 1 ? GL_RED : GL_RGBA, GL_UNSIGNED_BYTE, data);
  if (!gl_error("texture upload")) return 1;
fail:
  restore(&r->previous);
  return 0;
}

void gpui_native_drop_texture(Texture *t) {
  if (!t) return;
  Renderer *r = t->renderer;
  Current previous = {0};
  if (activate(r, r->surface, &previous)) {
    glDeleteTextures(1, &t->name);
    restore(&previous);
  }
  free(t);
}

static int prepare_attachment(Renderer *r, int i, GLsizei w, GLsizei h) {
  Attachment *a = &r->attachments[i];
  int exact = i != 1 && i != 2;
  if (a->fbo && (exact ? a->width == w && a->height == h : a->width >= w && a->height >= h))
    return 1;
  if (!a->fbo) glGenFramebuffers(1, &a->fbo);
  glBindFramebuffer(GL_FRAMEBUFFER, a->fbo);
  glDeleteTextures(1, &a->name);
  glGenTextures(1, &a->name);
  glBindTexture(GL_TEXTURE_2D, a->name);
  glTexStorage2D(GL_TEXTURE_2D, 1, GL_RGBA8, w, h);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
  glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, a->name, 0);
  if (gl_error("backdrop") || glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) {
    a->width = a->height = 0;
    return 0;
  }
  a->width = w;
  a->height = h;
  return 1;
}

#include "attachments.h"

#ifdef __ANDROID__
void gpui_android_damage(Renderer *r, int32_t x, int32_t y, int32_t w, int32_t h) {
  r->damage[0] = x;
  r->damage[1] = r->height - y - h;
  r->damage[2] = w;
  r->damage[3] = h;
}

static void root_scissor(Renderer *r, int root) {
  if (!r->damage[2]) return;
  if (root) {
    glEnable(GL_SCISSOR_TEST);
    glScissor(r->damage[0], r->damage[1], r->damage[2], r->damage[3]);
  } else {
    glDisable(GL_SCISSOR_TEST);
  }
}
#endif

int32_t gpui_native_begin(Renderer *r, float red, float green, float blue, float alpha,
                          int32_t bw, int32_t bh, int32_t layers) {
#ifdef __ANDROID__
  FrameQueue *q = r->recording;
  if (q) {
    q->clear = 1;
    q->red = red;
    q->green = green;
    q->blue = blue;
    q->alpha = alpha;
    q->bw = bw;
    q->bh = bh;
    q->layers = layers;
    return 1;
  }
#endif
  if (!prepare_attachments(r, r->width, r->height, bw, bh, layers)) {
    glBindFramebuffer(GL_FRAMEBUFFER, 0);
    restore(&r->previous);
    return 0;
  }
  r->opaque = alpha == 1.0f;
  glBindFramebuffer(GL_FRAMEBUFFER, bw ? r->attachments[0].fbo : 0);
#ifdef __ANDROID__
  root_scissor(r, 1);
#endif
  glClearColor(red, green, blue, alpha);
  glClear(GL_COLOR_BUFFER_BIT);
  if (!gl_error("clear")) return 1;
  restore(&r->previous);
  return 0;
}

void gpui_native_draw(Renderer *r, int32_t binding, Texture *texture, int32_t start, int32_t count) {
#ifdef __ANDROID__
  if (r->recording) {
    Command command = {.binding = binding, .draw = {.start = start, .count = count}};
    if (binding == 2) command.draw.cover = (ShadowCover){0};
    else command.draw.texture = texture;
    record_command(r->recording, command);
    return;
  }
#endif
  int index = binding - 1;
  Pipeline *p = &r->pipelines[index];
  GLsizeiptr block = shaders[index].block;
  glUseProgram(p->program);
  if (texture) glBindTexture(GL_TEXTURE_2D, texture->name);
  // gl_InstanceID 每次从 0 开始。跨块时按原顺序拆批，把块内起点传给 Naga。
  while (count > 0) {
    GLintptr offset = (start / gpui_instances_per_block) * block;
    if (p->offset != offset) {
      glBindBufferRange(GL_UNIFORM_BUFFER, binding, p->instances, offset, block);
      p->offset = offset;
    }
    int first = start % gpui_instances_per_block;
    int n = gpui_instances_per_block - first;
    if (n > count) n = count;
    glUniform1ui(p->first_instance, first);
    glDrawArraysInstanced(GL_TRIANGLE_STRIP, 0, 4, n);
    start += n;
    count -= n;
  }
}

#ifdef __ANDROID__
// 从 RGBA8 根附件复制到同格式的工作纹理左上角。两者均为单采样。
// 纯色区域只复制一个纹素，可供多个相互独立的实例共用。
void gpui_android_glass(Renderer *r, int32_t x, int32_t y, int32_t w, int32_t h,
                        int32_t start, int32_t count) {
  if (r->recording) {
    record_command(r->recording, (Command){.binding = -1, .glass = {x, y, w, h, start, count}});
    return;
  }
  Attachment *root = &r->attachments[0], *scratch = &r->attachments[1];
  int top = root->height - y;
  root_scissor(r, 0);
  glBindFramebuffer(GL_DRAW_FRAMEBUFFER, scratch->fbo);
  glBlitFramebuffer(x, top - h, x + w, top, 0, scratch->height - h, w, scratch->height,
                    GL_COLOR_BUFFER_BIT, GL_NEAREST);
  glBindFramebuffer(GL_DRAW_FRAMEBUFFER, root->fbo);
  root_scissor(r, 1);
  glBindTexture(GL_TEXTURE_2D, scratch->name);
  gpui_native_draw(r, 7, NULL, start, count);
}
#endif

void gpui_native_filter(Renderer *r, int32_t src, int32_t dst, int32_t w, int32_t h,
                        int32_t index, int32_t load) {
#ifdef __ANDROID__
  if (r->recording) {
    record_command(r->recording, (Command){.filter = {src, dst, w, h, index, load}});
    return;
  }
#endif
  glBindFramebuffer(GL_FRAMEBUFFER, dst < 0 ? 0 : r->attachments[dst].fbo);
  // 工作纹理的有效区域从左上角开始，GL 视口从左下角计量。
  glViewport(0, dst < 0 ? 0 : r->attachments[dst].height - h, w, h);
#ifdef __ANDROID__
  root_scissor(r, dst == 0);
  if (dst < 0) r->damage[2] = 0;
  // 根纹理和窗口同尺寸、同原点。不透明单采样窗口可逐像素复制，
  // 不必在全屏片元着色器中解预乘再混合。透明组仍按原透明度合成。
  if (src == 0 && dst < 0 && r->opaque && !r->sample_buffers) {
    glBindFramebuffer(GL_READ_FRAMEBUFFER, r->attachments[0].fbo);
    glBlitFramebuffer(0, 0, w, h, 0, 0, w, h, GL_COLOR_BUFFER_BIT, GL_NEAREST);
    glBindFramebuffer(GL_READ_FRAMEBUFFER, 0);
    return;
  }
#endif
  if (!load) {
    glClearColor(0, 0, 0, 0);
    glClear(GL_COLOR_BUFFER_BIT);
  }
  if (src < 0) return;
  glBindTexture(GL_TEXTURE_2D, r->attachments[src].name);
  gpui_native_draw(r, 7, NULL, index, 1);
}

uint32_t gpui_native_end(Renderer *r) {
#ifdef __ANDROID__
  if (r->recording) return submit_frame(r);
#endif
  uint32_t status = gl_error("draw");
  // 先取 swap 的原始错误码，再恢复宿主上下文。上层据 EGL_CONTEXT_LOST 重建渲染器。
  if (r->window && !eglSwapBuffers(r->display, r->surface)) status = egl_error("eglSwapBuffers");
  restore(&r->previous);
  return status;
}

#ifdef __ANDROID__
static void draw_shadow_batch(Renderer *r, const Command *c) {
  ShadowCover box = c->draw.cover;
  int start = c->draw.start, count = c->draw.count;
  if (!box.right || r->damage[2]) {
    gpui_native_draw(r, 2, NULL, start, count);
    return;
  }
  // 四条带互不相交，保留原顶点和采样位置。GL 的剪裁原点在左下角。
  int w = r->width, h = r->height;
  int y = h - box.bottom, height = box.bottom - box.top;
  glEnable(GL_SCISSOR_TEST);
  if (box.top > 0) {
    glScissor(0, h - box.top, w, box.top);
    gpui_native_draw(r, 2, NULL, start, count);
  }
  if (box.bottom < h) {
    glScissor(0, 0, w, y);
    gpui_native_draw(r, 2, NULL, start, count);
  }
  if (box.left > 0) {
    glScissor(0, y, box.left, height);
    gpui_native_draw(r, 2, NULL, start, count);
  }
  if (box.right < w) {
    glScissor(box.right, y, w - box.right, height);
    gpui_native_draw(r, 2, NULL, start, count);
  }
  glDisable(GL_SCISSOR_TEST);
}

static uint32_t replay_frame(Renderer *r, FrameQueue *q) {
  if (!eglMakeCurrent(r->display, r->surface, r->surface, r->context))
    return egl_error("render thread eglMakeCurrent");
  for (size_t i = 0; i < sizeof(q->blocks) / sizeof(q->blocks[0]); ++i) {
    InstanceBlock *b = &q->blocks[i];
    if (b->count && !gpui_native_instances(r, i + 1, b->data, b->count)) {
      LOGE("instance upload failed for %s", shaders[i].name);
      return GL_INVALID_OPERATION;
    }
  }
  if (q->clear && !gpui_native_begin(r, q->red, q->green, q->blue, q->alpha,
                                    q->bw, q->bh, q->layers)) return UINT32_MAX - 1;
  for (size_t i = 0; i < q->count; ++i) {
    Command *c = &q->commands[i];
    if (c->binding == -1) {
      gpui_android_glass(r, c->glass.x, c->glass.y, c->glass.width, c->glass.height,
                         c->glass.start, c->glass.count);
    } else if (c->binding == 2) {
      draw_shadow_batch(r, c);
    } else if (c->binding) {
      gpui_native_draw(r, c->binding, c->draw.texture, c->draw.start, c->draw.count);
    } else {
      gpui_native_filter(r, c->filter.src, c->filter.dst, c->filter.width, c->filter.height,
                         c->filter.index, c->filter.load);
    }
  }
  return gpui_native_end(r);
}
#endif

moonbit_bytes_t gpui_native_read(Renderer *r) {
  uint64_t size = (uint64_t)r->width * r->height * 4;
  if (r->window || !size || size > INT32_MAX) return moonbit_empty_int8_array;
  Current previous = {0};
  if (!activate(r, r->surface, &previous)) return moonbit_empty_int8_array;
  moonbit_bytes_t pixels = moonbit_make_bytes_raw((int32_t)size);
  glReadPixels(0, 0, r->width, r->height, GL_RGBA, GL_UNSIGNED_BYTE, pixels);
  GLenum error = gl_error("readback");
  restore(&previous);
  if (error) {
    moonbit_decref(pixels);
    return moonbit_empty_int8_array;
  }
  // GL 从最底行开始读，原生接口要求左上角为首像素。
  size_t stride = r->width * 4;
  for (uint32_t y = 0; y < r->height / 2; ++y) {
    uint8_t *top = pixels + y * stride;
    uint8_t *bottom = pixels + (r->height - y - 1) * stride;
    for (size_t x = 0; x < stride; ++x) {
      uint8_t byte = top[x];
      top[x] = bottom[x];
      bottom[x] = byte;
    }
  }
  return pixels;
}
#endif

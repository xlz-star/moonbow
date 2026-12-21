#pragma once
#include <pthread.h>
#include <string.h>

// 仅供 gles.c 的 Android 窗口使用。主线程编码一帧后交给渲染线程，完成前
// 不再录制或改动纹理。线程之间只传 C 数据，不持有 MoonBit 对象或 JNI 引用。
typedef struct {
  float *data;
  int32_t count, capacity;
} InstanceBlock;

typedef struct {
  int32_t left, top, right, bottom;
} ShadowCover;

typedef struct {
  // 正数为图元绑定，0 是滤镜，-1 是局部复制后的一批玻璃。
  int32_t binding;
  union {
    struct {
      int32_t start, count;
      union { Texture *texture; ShadowCover cover; };
    } draw;
    struct { int32_t src, dst, width, height, index, load; } filter;
    struct { int32_t x, y, width, height, start, count; } glass;
  };
} Command;

typedef struct FrameQueue {
  pthread_t thread;
  pthread_mutex_t lock;
  pthread_cond_t changed;
  int pending, stopping;
  uint32_t status;
  InstanceBlock blocks[sizeof(shaders) / sizeof(shaders[0])];
  int clear;
  float red, green, blue, alpha;
  int32_t bw, bh, layers;
  Command *commands;
  size_t count, capacity;
} FrameQueue;

static void (*wake_on_error)(void);

void gpui_android_set_frame_waker(void (*wake)(void)) {
  wake_on_error = wake;
}

static int record_instances(FrameQueue *q, int32_t binding, const float *data, int32_t count) {
  InstanceBlock *block = &q->blocks[binding - 1];
  if (block->capacity < count) {
    float *next = realloc(block->data, sizeof(float) * count);
    if (!next) return 0;
    block->data = next;
    block->capacity = count;
  }
  // MoonBit 用同一块暂存区依次编码不同绑定，返回前必须保存本批数据。
  memcpy(block->data, data, sizeof(float) * count);
  block->count = count;
  return 1;
}

static void record_command(FrameQueue *q, Command command) {
  if (q->status) return;
  if (q->count == q->capacity) {
    size_t capacity = q->capacity ? q->capacity * 2 : 64;
    Command *next = realloc(q->commands, sizeof(Command) * capacity);
    if (!next) {
      q->status = GL_OUT_OF_MEMORY;
      return;
    }
    q->commands = next;
    q->capacity = capacity;
  }
  q->commands[q->count++] = command;
}

// 紧接阴影的矩形在自身入队前标注遮挡范围。录制失败时不再更改队列。
void gpui_android_cover_shadow(Renderer *r, int32_t left, int32_t top,
                               int32_t right, int32_t bottom) {
  FrameQueue *q = r->recording;
  if (!q->status) q->commands[q->count - 1].draw.cover = (ShadowCover){left, top, right, bottom};
}

// EGL 上下文每次只由一条线程持有。纹理上传、窗口尺寸变化以及系统要求
// 同步呈现的重绘仍在主线程执行，交接前须解除当前线程的绑定。
static uint32_t unbind_frame(Renderer *r) {
  if (eglGetCurrentContext() == r->context &&
      !eglMakeCurrent(r->display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT))
    return egl_error("release frame context");
  return 0;
}

static uint32_t replay_frame(Renderer *r, FrameQueue *q);

static void *render_loop(void *data) {
  Renderer *r = data;
  FrameQueue *q = r->queue;
  pthread_setname_np(pthread_self(), "GPUI Render");
  pthread_mutex_lock(&q->lock);
  for (;;) {
    while (!q->pending && !q->stopping) pthread_cond_wait(&q->changed, &q->lock);
    if (q->stopping) break;
    pthread_mutex_unlock(&q->lock);
    uint32_t status = replay_frame(r, q);
    uint32_t release = unbind_frame(r);
    pthread_mutex_lock(&q->lock);
    q->status = status ? status : release;
    q->pending = 0;
    pthread_cond_signal(&q->changed);
    // 最后一帧也可能失败，此时 Choreographer 已休眠。
    if (q->status && wake_on_error) wake_on_error();
  }
  pthread_mutex_unlock(&q->lock);
  eglReleaseThread();
  return NULL;
}

static void free_queue(FrameQueue *q) {
  pthread_cond_destroy(&q->changed);
  pthread_mutex_destroy(&q->lock);
  for (size_t i = 0; i < sizeof(q->blocks) / sizeof(q->blocks[0]); ++i) free(q->blocks[i].data);
  free(q->commands);
  free(q);
}

// 调用前已经由主线程取走上一帧的结果。首帧、离屏和同步重绘不创建队列。
int32_t gpui_android_record(Renderer *r) {
  FrameQueue *q = r->queue;
  if (!q) {
    q = calloc(1, sizeof(*q));
    if (!q) return 0;
    pthread_mutex_init(&q->lock, NULL);
    pthread_cond_init(&q->changed, NULL);
    r->queue = q;
    int error = pthread_create(&q->thread, NULL, render_loop, r);
    if (error) {
      LOGE("pthread_create: %d", error);
      r->queue = NULL;
      free_queue(q);
      return 0;
    }
  }
  for (size_t i = 0; i < sizeof(q->blocks) / sizeof(q->blocks[0]); ++i) q->blocks[i].count = 0;
  q->count = 0;
  q->clear = 0;
  r->recording = q;
  return 1;
}

static uint32_t submit_frame(Renderer *r) {
  FrameQueue *q = r->recording;
  r->recording = NULL;
  restore(&r->previous);
  uint32_t error = unbind_frame(r);
  if (error || q->status) return error ? error : q->status;
  pthread_mutex_lock(&q->lock);
  q->pending = 1;
  pthread_cond_signal(&q->changed);
  pthread_mutex_unlock(&q->lock);
  return 0;
}

// 正常帧只看状态。系统重绘和销毁必须等到 EGL 不再访问 Surface 和纹理。
uint32_t gpui_android_frame_status(Renderer *r, int32_t wait) {
  FrameQueue *q = r->queue;
  if (!q) return 0;
  pthread_mutex_lock(&q->lock);
  while (wait && q->pending) pthread_cond_wait(&q->changed, &q->lock);
  uint32_t status = q->pending ? UINT32_MAX : q->status;
  q->status = 0;
  pthread_mutex_unlock(&q->lock);
  return status;
}

static void stop_queue(Renderer *r) {
  FrameQueue *q = r->queue;
  if (!q) return;
  pthread_mutex_lock(&q->lock);
  q->stopping = 1;
  pthread_cond_signal(&q->changed);
  pthread_mutex_unlock(&q->lock);
  pthread_join(q->thread, NULL);
  free_queue(q);
}

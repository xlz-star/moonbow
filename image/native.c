// MSVC 里 _wfopen 等 CRT 函数会触发 C4996 弃用警告，这里的用法是安全的
#if defined(_MSC_VER) && !defined(_CRT_SECURE_NO_WARNINGS)
#define _CRT_SECURE_NO_WARNINGS
#endif

#include <errno.h>
#include <limits.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "moonbit.h"
#include "../background/background.h"

// 图片解码任务：读文件、用 Wuffs 解码成 RGBA8、转预乘 alpha、生成 mipmap 链。
// 整个过程是纯 C 代码，作为后台任务在工作线程上执行（见 background.h），
// 同步路径用 `Job::run_now` 在当前线程执行同一段代码。

// 只编译需要的格式。Wuffs 处理不可信输入是内存安全的，见 vendor/wuffs/README.md。
#define WUFFS_IMPLEMENTATION
#define WUFFS_CONFIG__STATIC_FUNCTIONS
#define WUFFS_CONFIG__MODULES
#define WUFFS_CONFIG__MODULE__BASE
#define WUFFS_CONFIG__MODULE__ADLER32
#define WUFFS_CONFIG__MODULE__CRC32
#define WUFFS_CONFIG__MODULE__DEFLATE
#define WUFFS_CONFIG__MODULE__ZLIB
#define WUFFS_CONFIG__MODULE__PNG
#define WUFFS_CONFIG__MODULE__JPEG
#define WUFFS_CONFIG__MODULE__GIF
#define WUFFS_CONFIG__MODULE__BMP
#define WUFFS_CONFIG__MODULE__VP8
#define WUFFS_CONFIG__MODULE__WEBP
// stb_image 兼容接口；失败原因存在线程局部变量里，多个线程同时解码互不影响
#define WUFFS_CONFIG__ENABLE_DROP_IN_REPLACEMENT__STB
#define STBI_NO_STDIO
#include "../vendor/wuffs/wuffs-v0.4.c"

// Windows.h 放在 Wuffs 之后，免得它的宏（near、far 等）影响 Wuffs 的实现
#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#endif

// 解码前按图片头里的尺寸拒绝过大的图片，避免恶意文件让解码器分配大量内存：
// 一边不超过 16384，总像素不超过 6400 万（RGBA8 约 256 MB）。
#define GPUI_IMAGE_MAX_SIDE 16384
#define GPUI_IMAGE_MAX_PIXELS ((int64_t)64 * 1024 * 1024)
// 图片文件大小上限
#define GPUI_IMAGE_MAX_FILE ((int64_t)256 * 1024 * 1024)

enum {
  GPUI_IMAGE_PENDING = 0,
  GPUI_IMAGE_OK = 1,
  GPUI_IMAGE_FAILED = 2,
  GPUI_IMAGE_TAKEN = 3,
};

typedef struct {
  // ---- 输入 ----
  // 非空时读这个文件（UTF-8，以 0 结尾），否则用 input
  char *path;
  uint8_t *input;
  size_t input_len;
  // 为真时 input 是 width x height 的非预乘 RGBA8 像素，不需要解码
  int32_t raw;
  int32_t max_size;
  // 解码目标，见 types.mbt 的 Target；target_width 小于 0 表示没有
  float target_width;
  float target_height;
  int32_t target_cover;
  // ---- 输出 ----
  int32_t state;
  char *error;
  // 第 0 层的尺寸（raw 时也是输入的尺寸）
  int32_t width;
  int32_t height;
  // 原图的尺寸
  int32_t source_width;
  int32_t source_height;
  int32_t level_count;
  uint8_t **levels;
} gpui_image_job;

static void *gpui_image_alloc(size_t size) {
  void *p = malloc(size > 0 ? size : 1);
  if (p == NULL) {
    fprintf(stderr, "Moonbow image: out of memory\n");
    abort();
  }
  return p;
}

static void gpui_image_fail(gpui_image_job *job, const char *format, ...) {
  va_list args;
  va_start(args, format);
  int n = vsnprintf(NULL, 0, format, args);
  va_end(args);
  job->error = (char *)gpui_image_alloc((size_t)(n > 0 ? n : 0) + 1);
  va_start(args, format);
  vsnprintf(job->error, (size_t)(n > 0 ? n : 0) + 1, format, args);
  va_end(args);
  job->state = GPUI_IMAGE_FAILED;
}

// 以二进制只读方式打开 UTF-8 路径。Windows 上 fopen 按本地代码页解释路径，中文
// 等非本地代码页的路径打不开，所以转成 UTF-16 用 _wfopen。
static FILE *gpui_image_open(const char *path) {
#ifdef _WIN32
  int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, NULL, 0);
  if (n <= 0) {
    errno = EINVAL;
    return NULL;
  }
  wchar_t *wide = (wchar_t *)gpui_image_alloc((size_t)n * sizeof(wchar_t));
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, wide, n);
  FILE *file = _wfopen(wide, L"rb");
  int err = errno;
  free(wide);
  errno = err;
  return file;
#else
  return fopen(path, "rb");
#endif
}

// Windows 上 long 只有 32 位，文件位置用 64 位的版本。
static int gpui_image_seek(FILE *file, int origin) {
#ifdef _WIN32
  return _fseeki64(file, 0, origin);
#else
  return fseek(file, 0, origin);
#endif
}

static int64_t gpui_image_tell(FILE *file) {
#ifdef _WIN32
  return _ftelli64(file);
#else
  return ftell(file);
#endif
}

#ifndef _WIN32
// strerror_r 有两个版本：XSI 版返回 int 并把原因写进 buf；GNU 版返回 char *，
// 不一定指向 buf。两个都接。
static const char *gpui_image_reason_xsi(int rc, const char *buf, int err) {
  (void)err;
  return rc == 0 ? buf : "未知错误";
}

static const char *gpui_image_reason_gnu(const char *msg, const char *buf, int err) {
  (void)buf;
  (void)err;
  return msg;
}

#define GPUI_IMAGE_REASON(call, buf, err)                                       \
  _Generic((call), int : gpui_image_reason_xsi,                                 \
           default : gpui_image_reason_gnu)((call), (buf), (err))
#endif

// errno 对应的原因文字，线程安全；返回 buf 或静态字符串。
static const char *gpui_image_reason(int err, char *buf, size_t size) {
#ifdef _WIN32
  if (strerror_s(buf, size, err) != 0) {
    snprintf(buf, size, "错误码 %d", err);
  }
  return buf;
#else
  return GPUI_IMAGE_REASON(strerror_r(err, buf, size), buf, err);
#endif
}

static int gpui_image_read_file(gpui_image_job *job) {
  FILE *file = gpui_image_open(job->path);
  if (file == NULL) {
    char buf[128];
    gpui_image_fail(job, "无法打开 %s：%s", job->path,
                    gpui_image_reason(errno, buf, sizeof buf));
    return 0;
  }
  int64_t size = -1;
  if (gpui_image_seek(file, SEEK_END) == 0) {
    size = gpui_image_tell(file);
  }
  if (size < 0 || gpui_image_seek(file, SEEK_SET) != 0) {
    fclose(file);
    gpui_image_fail(job, "无法读取 %s", job->path);
    return 0;
  }
  if (size > GPUI_IMAGE_MAX_FILE) {
    fclose(file);
    gpui_image_fail(job, "文件太大：%s（%lld 字节）", job->path, (long long)size);
    return 0;
  }
  job->input = (uint8_t *)gpui_image_alloc((size_t)size);
  job->input_len = fread(job->input, 1, (size_t)size, file);
  int failed = ferror(file);
  fclose(file);
  if (failed || job->input_len != (size_t)size) {
    gpui_image_fail(job, "无法读取 %s", job->path);
    return 0;
  }
  return 1;
}

// 非预乘转预乘：颜色乘以 alpha，四舍五入。
static void gpui_image_premultiply(uint8_t *pixels, size_t count) {
  for (size_t i = 0; i < count; i++) {
    uint8_t *p = pixels + i * 4;
    uint32_t a = p[3];
    if (a == 255) {
      continue;
    }
    p[0] = (uint8_t)((p[0] * a + 127) / 255);
    p[1] = (uint8_t)((p[1] * a + 127) / 255);
    p[2] = (uint8_t)((p[2] * a + 127) / 255);
  }
}

// 宽高各减半（向下取整，至少 1），每个目标像素取 2x2 源像素的平均（在预乘
// 空间里平均，透明像素不会把颜色拉暗）。只剩一列或一行时沿另一个方向减半。
static uint8_t *gpui_image_downsample(const uint8_t *src, int32_t width,
                                      int32_t height, int32_t *out_width,
                                      int32_t *out_height) {
  int32_t w = width / 2 > 1 ? width / 2 : 1;
  int32_t h = height / 2 > 1 ? height / 2 : 1;
  int32_t dx = width > 1 ? 1 : 0;
  int32_t dy = height > 1 ? 1 : 0;
  uint8_t *out = (uint8_t *)gpui_image_alloc((size_t)w * (size_t)h * 4);
  for (int32_t y = 0; y < h; y++) {
    const uint8_t *row0 = src + (size_t)(y * (dy + 1)) * (size_t)width * 4;
    const uint8_t *row1 = row0 + (size_t)dy * (size_t)width * 4;
    uint8_t *dst = out + (size_t)y * (size_t)w * 4;
    for (int32_t x = 0; x < w; x++) {
      size_t a = (size_t)(x * (dx + 1)) * 4;
      size_t b = a + (size_t)dx * 4;
      for (int c = 0; c < 4; c++) {
        uint32_t sum = row0[a + c] + row0[b + c] + row1[a + c] + row1[b + c];
        dst[x * 4 + c] = (uint8_t)((sum + 2) / 4);
      }
    }
  }
  *out_width = w;
  *out_height = h;
  return out;
}

// 按解码目标，原图可以先减半几次。与 types.mbt 的 Target::level 相同。
static int32_t gpui_image_target_level(const gpui_image_job *job, int32_t width,
                                       int32_t height) {
  if (job->target_width < 0) {
    return 0;
  }
  float x = job->target_width / (float)width;
  float y = job->target_height / (float)height;
  float scale = job->target_cover ? (x > y ? x : y) : (x < y ? x : y);
  float need_width = (float)width * scale;
  float need_height = (float)height * scale;
  int32_t level = 0;
  while (width > 1 || height > 1) {
    width = width / 2 > 1 ? width / 2 : 1;
    height = height / 2 > 1 ? height / 2 : 1;
    if ((float)width + 0.5f < need_width || (float)height + 0.5f < need_height) {
      break;
    }
    level++;
  }
  return level;
}

// 由非预乘像素（接管所有权）生成预乘的 mip 链：先按解码目标减半，一边仍超过
// max_size 时继续，从第一个不超限的层开始，再一直减半到 1x1。
static void gpui_image_build(gpui_image_job *job, uint8_t *pixels, int32_t width,
                             int32_t height) {
  gpui_image_premultiply(pixels, (size_t)width * (size_t)height);
  int32_t w = width;
  int32_t h = height;
  job->source_width = width;
  job->source_height = height;
  int32_t skip = gpui_image_target_level(job, width, height);
  while (skip > 0 || w > job->max_size || h > job->max_size) {
    uint8_t *next = gpui_image_downsample(pixels, w, h, &w, &h);
    free(pixels);
    pixels = next;
    skip--;
  }
  job->width = w;
  job->height = h;
  int32_t count = 1;
  for (int32_t lw = w, lh = h; lw > 1 || lh > 1; count++) {
    lw = lw / 2 > 1 ? lw / 2 : 1;
    lh = lh / 2 > 1 ? lh / 2 : 1;
  }
  job->levels = (uint8_t **)gpui_image_alloc(sizeof(uint8_t *) * (size_t)count);
  job->levels[0] = pixels;
  for (int32_t i = 1; i < count; i++) {
    job->levels[i] = gpui_image_downsample(job->levels[i - 1], w, h, &w, &h);
  }
  job->level_count = count;
  job->state = GPUI_IMAGE_OK;
}

static void gpui_image_run(void *data) {
  gpui_image_job *job = (gpui_image_job *)data;
  if (job->raw) {
    int64_t expected = (int64_t)job->width * job->height * 4;
    if (job->width <= 0 || job->height <= 0 || (int64_t)job->input_len != expected) {
      gpui_image_fail(job, "像素数据与尺寸不符：%dx%d", job->width, job->height);
      return;
    }
    uint8_t *pixels = job->input;
    job->input = NULL;
    gpui_image_build(job, pixels, job->width, job->height);
    return;
  }
  if (job->path != NULL && !gpui_image_read_file(job)) {
    return;
  }
  if (job->input_len > INT_MAX) {
    gpui_image_fail(job, "图片数据太大");
    return;
  }
  int width = 0;
  int height = 0;
  int channels = 0;
  if (!stbi_info_from_memory(job->input, (int)job->input_len, &width, &height,
                             &channels)) {
    gpui_image_fail(job, "图片解码失败：%s", stbi_failure_reason());
    return;
  }
  if (width > GPUI_IMAGE_MAX_SIDE || height > GPUI_IMAGE_MAX_SIDE ||
      (int64_t)width * height > GPUI_IMAGE_MAX_PIXELS) {
    gpui_image_fail(job, "图片太大：%dx%d", width, height);
    return;
  }
  uint8_t *pixels = stbi_load_from_memory(job->input, (int)job->input_len, &width,
                                          &height, &channels, 4);
  free(job->input);
  job->input = NULL;
  if (pixels == NULL) {
    gpui_image_fail(job, "图片解码失败：%s", stbi_failure_reason());
    return;
  }
  // stbi_image_free 就是 free：像素直接作为第 0 层，由 gpui_image_destroy 释放
  gpui_image_build(job, pixels, width, height);
}

static void gpui_image_destroy(void *data) {
  gpui_image_job *job = (gpui_image_job *)data;
  free(job->path);
  free(job->input);
  free(job->error);
  if (job->levels != NULL) {
    for (int32_t i = 0; i < job->level_count; i++) {
      free(job->levels[i]);
    }
    free(job->levels);
  }
  free(job);
}

static gpui_image_job *gpui_image_job_alloc(int32_t max_size, float target_width,
                                            float target_height, int32_t target_cover) {
  gpui_image_job *job = (gpui_image_job *)gpui_image_alloc(sizeof(gpui_image_job));
  memset(job, 0, sizeof(gpui_image_job));
  job->max_size = max_size;
  job->target_width = target_width;
  job->target_height = target_height;
  job->target_cover = target_cover;
  return job;
}

static uint8_t *gpui_image_copy(const uint8_t *data, size_t len) {
  uint8_t *copy = (uint8_t *)gpui_image_alloc(len);
  if (len > 0) {
    memcpy(copy, data, len);
  }
  return copy;
}

// ---- MoonBit 接口（主线程） ----

MOONBIT_FFI_EXPORT void *gpui_image_file_job(moonbit_bytes_t path, int32_t max_size,
                                            float target_width, float target_height,
                                            int32_t cover) {
  gpui_image_job *job = gpui_image_job_alloc(max_size, target_width, target_height, cover);
  size_t len = (size_t)Moonbit_array_length(path);
  job->path = (char *)gpui_image_alloc(len + 1);
  memcpy(job->path, path, len);
  job->path[len] = '\0';
  return gpui_bg_job_new(gpui_image_run, gpui_image_destroy, job);
}

MOONBIT_FFI_EXPORT void *gpui_image_data_job(moonbit_bytes_t data, int32_t offset,
                                            int32_t len, int32_t max_size,
                                            float target_width, float target_height,
                                            int32_t cover) {
  gpui_image_job *job = gpui_image_job_alloc(max_size, target_width, target_height, cover);
  job->input = gpui_image_copy(data + offset, (size_t)len);
  job->input_len = (size_t)len;
  return gpui_bg_job_new(gpui_image_run, gpui_image_destroy, job);
}

MOONBIT_FFI_EXPORT void *gpui_image_rgba_job(moonbit_bytes_t pixels, int32_t width,
                                            int32_t height, int32_t max_size,
                                            float target_width, float target_height,
                                            int32_t cover) {
  gpui_image_job *job = gpui_image_job_alloc(max_size, target_width, target_height, cover);
  job->raw = 1;
  job->width = width;
  job->height = height;
  job->input_len = (size_t)Moonbit_array_length(pixels);
  job->input = gpui_image_copy(pixels, job->input_len);
  return gpui_bg_job_new(gpui_image_run, gpui_image_destroy, job);
}

static gpui_image_job *gpui_image_job_of(void *box) {
  return (gpui_image_job *)gpui_bg_job_data(box);
}

// 已经提交、还没交回的任务看作还没完成
MOONBIT_FFI_EXPORT int32_t gpui_image_result_state(void *box) {
  gpui_image_job *job = gpui_image_job_of(box);
  return job == NULL ? GPUI_IMAGE_PENDING : job->state;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t gpui_image_result_error(void *box) {
  gpui_image_job *job = gpui_image_job_of(box);
  size_t len = job->error == NULL ? 0 : strlen(job->error);
  moonbit_bytes_t bytes = moonbit_make_bytes_raw((int32_t)len);
  if (len > 0) {
    memcpy(bytes, job->error, len);
  }
  return bytes;
}

MOONBIT_FFI_EXPORT int32_t gpui_image_result_width(void *box) {
  return gpui_image_job_of(box)->width;
}

MOONBIT_FFI_EXPORT int32_t gpui_image_result_height(void *box) {
  return gpui_image_job_of(box)->height;
}

MOONBIT_FFI_EXPORT int32_t gpui_image_result_source_width(void *box) {
  return gpui_image_job_of(box)->source_width;
}

MOONBIT_FFI_EXPORT int32_t gpui_image_result_source_height(void *box) {
  return gpui_image_job_of(box)->source_height;
}

MOONBIT_FFI_EXPORT int32_t gpui_image_result_level_count(void *box) {
  return gpui_image_job_of(box)->level_count;
}

// 复制出第 i 层的像素并释放 C 端的那一份；之后结果算作已取走。
MOONBIT_FFI_EXPORT moonbit_bytes_t gpui_image_result_take_level(void *box, int32_t i) {
  gpui_image_job *job = gpui_image_job_of(box);
  int32_t w = job->width;
  int32_t h = job->height;
  for (int32_t k = 0; k < i; k++) {
    w = w / 2 > 1 ? w / 2 : 1;
    h = h / 2 > 1 ? h / 2 : 1;
  }
  int32_t len = w * h * 4;
  moonbit_bytes_t bytes = moonbit_make_bytes_raw(len);
  memcpy(bytes, job->levels[i], (size_t)len);
  free(job->levels[i]);
  job->levels[i] = NULL;
  job->state = GPUI_IMAGE_TAKEN;
  return bytes;
}

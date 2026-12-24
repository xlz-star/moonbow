#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <process.h>
#else
#include <pthread.h>
#include <time.h>
#include <unistd.h>
#endif

#include "moonbit.h"
#include "background.h"

// ---- 平台差异 ----
//
// 互斥锁、条件变量、线程、睡眠和核数。POSIX 用 pthread；Windows 用 SRWLOCK 和
// CONDITION_VARIABLE：静态初始化不需要运行时代码，条件变量也不用销毁。线程都是
// 分离的，没有 join。条件变量的等待都可能被虚假唤醒，调用处都在循环里重查条件。

#ifdef _WIN32

typedef SRWLOCK gpui_bg_mutex_t;
typedef CONDITION_VARIABLE gpui_bg_cond_t;
#define GPUI_BG_MUTEX_INIT SRWLOCK_INIT
#define GPUI_BG_COND_INIT CONDITION_VARIABLE_INIT

static void gpui_bg_mutex_lock(gpui_bg_mutex_t *mutex) {
  AcquireSRWLockExclusive(mutex);
}

static void gpui_bg_mutex_unlock(gpui_bg_mutex_t *mutex) {
  ReleaseSRWLockExclusive(mutex);
}

static void gpui_bg_cond_init(gpui_bg_cond_t *cond) {
  InitializeConditionVariable(cond);
}

static void gpui_bg_cond_destroy(gpui_bg_cond_t *cond) { (void)cond; }

static void gpui_bg_cond_wait(gpui_bg_cond_t *cond, gpui_bg_mutex_t *mutex) {
  SleepConditionVariableSRW(cond, mutex, INFINITE, 0);
}

static void gpui_bg_cond_signal(gpui_bg_cond_t *cond) {
  WakeConditionVariable(cond);
}

static void gpui_bg_cond_broadcast(gpui_bg_cond_t *cond) {
  WakeAllConditionVariable(cond);
}

typedef unsigned gpui_bg_thread_ret;
#define GPUI_BG_THREAD_CALL __stdcall
#define GPUI_BG_THREAD_EXIT 0
typedef gpui_bg_thread_ret(GPUI_BG_THREAD_CALL *gpui_bg_thread_fn)(void *);

// 起一个分离线程；stack_size 为 0 时用系统默认的栈。成功返回 1。
static int gpui_bg_thread_spawn(gpui_bg_thread_fn fn, void *arg, size_t stack_size) {
  uintptr_t handle = _beginthreadex(NULL, (unsigned)stack_size, fn, arg,
                                    STACK_SIZE_PARAM_IS_A_RESERVATION, NULL);
  if (handle == 0) {
    return 0;
  }
  CloseHandle((HANDLE)handle);
  return 1;
}

static int32_t gpui_bg_cpu_count(void) {
  SYSTEM_INFO info;
  GetSystemInfo(&info);
  return (int32_t)info.dwNumberOfProcessors;
}

static void gpui_bg_sleep_ms(int32_t ms) { Sleep((DWORD)ms); }

#else

typedef pthread_mutex_t gpui_bg_mutex_t;
typedef pthread_cond_t gpui_bg_cond_t;
#define GPUI_BG_MUTEX_INIT PTHREAD_MUTEX_INITIALIZER
#define GPUI_BG_COND_INIT PTHREAD_COND_INITIALIZER

static void gpui_bg_mutex_lock(gpui_bg_mutex_t *mutex) {
  pthread_mutex_lock(mutex);
}

static void gpui_bg_mutex_unlock(gpui_bg_mutex_t *mutex) {
  pthread_mutex_unlock(mutex);
}

static void gpui_bg_cond_init(gpui_bg_cond_t *cond) {
  pthread_cond_init(cond, NULL);
}

static void gpui_bg_cond_destroy(gpui_bg_cond_t *cond) {
  pthread_cond_destroy(cond);
}

static void gpui_bg_cond_wait(gpui_bg_cond_t *cond, gpui_bg_mutex_t *mutex) {
  pthread_cond_wait(cond, mutex);
}

static void gpui_bg_cond_signal(gpui_bg_cond_t *cond) {
  pthread_cond_signal(cond);
}

static void gpui_bg_cond_broadcast(gpui_bg_cond_t *cond) {
  pthread_cond_broadcast(cond);
}

typedef void *gpui_bg_thread_ret;
#define GPUI_BG_THREAD_CALL
#define GPUI_BG_THREAD_EXIT NULL
typedef gpui_bg_thread_ret (*gpui_bg_thread_fn)(void *);

// 起一个分离线程；stack_size 为 0 时用系统默认的栈。成功返回 1。
static int gpui_bg_thread_spawn(gpui_bg_thread_fn fn, void *arg, size_t stack_size) {
  pthread_attr_t attr;
  pthread_attr_init(&attr);
  if (stack_size > 0) {
    pthread_attr_setstacksize(&attr, stack_size);
  }
  pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
  pthread_t thread;
  int rc = pthread_create(&thread, &attr, fn, arg);
  pthread_attr_destroy(&attr);
  return rc == 0;
}

static int32_t gpui_bg_cpu_count(void) {
  return (int32_t)sysconf(_SC_NPROCESSORS_ONLN);
}

static void gpui_bg_sleep_ms(int32_t ms) {
  struct timespec t = {ms / 1000, (long)(ms % 1000) * 1000000L};
  nanosleep(&t, NULL);
}

#endif

// 后台执行器：一组工作线程执行 C 写的任务（见 background.h）。
//
// 工作线程和任务队列全进程共用，第一次提交任务时启动。每个通道（MoonBit 侧的
// Executor）有自己的完成队列和未完成计数，只能取回自己提交的任务。
//
// 任务在 MoonBit 侧是外部对象，载荷是指向 gpui_bg_job 的指针：提交时把指针
// 取走（置空），完成后由主线程包进一个新的外部对象交回。外部对象只在主线程上
// 创建和释放；工作线程只碰 gpui_bg_job 和它的 C 数据。

typedef struct gpui_bg_channel gpui_bg_channel;

enum { GPUI_BG_NEW = 0, GPUI_BG_SUBMITTED = 1, GPUI_BG_DONE = 2 };

struct gpui_bg_job {
  void (*run)(void *data);
  void (*destroy)(void *data);
  void *data;
  int32_t state;
  // 以下字段在提交后由 gpui_bg_mutex 保护
  int64_t id;
  gpui_bg_channel *channel;
  int32_t cancelled;
  struct gpui_bg_job *next;
};

typedef struct gpui_bg_job gpui_bg_job;

struct gpui_bg_channel {
  gpui_bg_cond_t done_cv;
  gpui_bg_job *done_head;
  gpui_bg_job *done_tail;
  int64_t next_id;
  // 排队中和执行中、没有取消的任务数
  int32_t outstanding;
  // 句柄一份，每个排队中或执行中的任务一份
  int32_t refs;
  int32_t closed;
};

// 工作线程数上限。图片解码这类任务受内存带宽限制，再多收益不大。
#define GPUI_BG_MAX_WORKERS 4

// 工作线程的栈。macOS 上非主线程默认只有 512 KB。
#define GPUI_BG_STACK_SIZE ((size_t)2 * 1024 * 1024)

// 以下全局状态都由 gpui_bg_mutex 保护（gpui_bg_waker 除外）
static gpui_bg_mutex_t gpui_bg_mutex = GPUI_BG_MUTEX_INIT;
static gpui_bg_cond_t gpui_bg_work_cv = GPUI_BG_COND_INIT;
static gpui_bg_job *gpui_bg_queue_head = NULL;
static gpui_bg_job *gpui_bg_queue_tail = NULL;
static gpui_bg_job *gpui_bg_running[GPUI_BG_MAX_WORKERS];
static int32_t gpui_bg_started = 0;

// 唤醒函数。用整数存函数指针，不依赖编译器对函数指针原子类型的支持。
static atomic_uintptr_t gpui_bg_waker = 0;

static void gpui_bg_fatal(const char *message) {
  fprintf(stderr, "Moonbow background: %s\n", message);
  abort();
}

static void gpui_bg_wake(void) {
  void (*waker)(void) = (void (*)(void))atomic_load(&gpui_bg_waker);
  if (waker != NULL) {
    waker();
  }
}

static void *gpui_bg_alloc(size_t size) {
  void *p = calloc(1, size);
  if (p == NULL) {
    gpui_bg_fatal("out of memory");
  }
  return p;
}

static void gpui_bg_job_free(gpui_bg_job *job) {
  if (job->destroy != NULL) {
    job->destroy(job->data);
  }
  free(job);
}

// 留一个核给主线程，至少一个，最多 GPUI_BG_MAX_WORKERS 个。
static int32_t gpui_bg_compute_workers(void) {
  long n = (long)gpui_bg_cpu_count() - 1;
  if (n < 1) {
    n = 1;
  }
  if (n > GPUI_BG_MAX_WORKERS) {
    n = GPUI_BG_MAX_WORKERS;
  }
  return (int32_t)n;
}

// ---- 任务对象 ----

static void gpui_bg_box_finalize(void *payload) {
  gpui_bg_job *job = *(gpui_bg_job **)payload;
  if (job != NULL) {
    gpui_bg_job_free(job);
  }
}

static void *gpui_bg_box(gpui_bg_job *job) {
  gpui_bg_job **payload = (gpui_bg_job **)moonbit_make_external_object(
      gpui_bg_box_finalize, sizeof(gpui_bg_job *));
  *payload = job;
  return payload;
}

void *gpui_bg_job_new(void (*run)(void *data), void (*destroy)(void *data),
                      void *data) {
  gpui_bg_job *job = (gpui_bg_job *)gpui_bg_alloc(sizeof(gpui_bg_job));
  job->run = run;
  job->destroy = destroy;
  job->data = data;
  job->state = GPUI_BG_NEW;
  return gpui_bg_box(job);
}

void *gpui_bg_job_data(void *box) {
  gpui_bg_job *job = *(gpui_bg_job **)box;
  return job == NULL ? NULL : job->data;
}

MOONBIT_FFI_EXPORT void gpui_bg_job_run_now(void *box) {
  gpui_bg_job *job = *(gpui_bg_job **)box;
  if (job == NULL || job->state != GPUI_BG_NEW) {
    gpui_bg_fatal("job has already been run or submitted");
  }
  job->run(job->data);
  job->state = GPUI_BG_DONE;
}

// ---- 工作线程 ----

static void gpui_bg_channel_release_locked(gpui_bg_channel *channel) {
  channel->refs -= 1;
  if (channel->refs == 0) {
    gpui_bg_cond_destroy(&channel->done_cv);
    free(channel);
  }
}

static void gpui_bg_push_done_locked(gpui_bg_channel *channel, gpui_bg_job *job) {
  job->next = NULL;
  if (channel->done_tail == NULL) {
    channel->done_head = job;
  } else {
    channel->done_tail->next = job;
  }
  channel->done_tail = job;
}

static gpui_bg_thread_ret GPUI_BG_THREAD_CALL gpui_bg_worker(void *arg) {
  int32_t slot = (int32_t)(intptr_t)arg;
  gpui_bg_mutex_lock(&gpui_bg_mutex);
  for (;;) {
    while (gpui_bg_queue_head == NULL) {
      gpui_bg_cond_wait(&gpui_bg_work_cv, &gpui_bg_mutex);
    }
    gpui_bg_job *job = gpui_bg_queue_head;
    gpui_bg_queue_head = job->next;
    if (gpui_bg_queue_head == NULL) {
      gpui_bg_queue_tail = NULL;
    }
    job->next = NULL;
    gpui_bg_running[slot] = job;
    gpui_bg_mutex_unlock(&gpui_bg_mutex);

    // 执行期间 run 和 data 只属于本线程；取消只会设置 job->cancelled
    job->run(job->data);

    gpui_bg_mutex_lock(&gpui_bg_mutex);
    gpui_bg_running[slot] = NULL;
    gpui_bg_channel *channel = job->channel;
    int32_t deliver = !job->cancelled && !channel->closed;
    if (deliver) {
      job->state = GPUI_BG_DONE;
      channel->outstanding -= 1;
      gpui_bg_push_done_locked(channel, job);
      gpui_bg_cond_broadcast(&channel->done_cv);
    } else {
      gpui_bg_job_free(job);
    }
    gpui_bg_channel_release_locked(channel);
    if (deliver) {
      gpui_bg_mutex_unlock(&gpui_bg_mutex);
      gpui_bg_wake();
      gpui_bg_mutex_lock(&gpui_bg_mutex);
    }
  }
  return GPUI_BG_THREAD_EXIT;
}

static void gpui_bg_start_locked(void) {
  if (gpui_bg_started) {
    return;
  }
  int32_t workers = gpui_bg_compute_workers();
  for (int32_t i = 0; i < workers; i++) {
    if (!gpui_bg_thread_spawn(gpui_bg_worker, (void *)(intptr_t)i,
                              GPUI_BG_STACK_SIZE)) {
      gpui_bg_fatal("failed to create worker thread");
    }
  }
  gpui_bg_started = 1;
}

// ---- 通道 ----

// 通道句柄被 MoonBit 释放：丢弃排队中的任务和还没取走的结果；执行中的任务
// 跑完后由工作线程丢弃。
static void gpui_bg_channel_finalize(void *payload) {
  gpui_bg_channel *channel = *(gpui_bg_channel **)payload;
  gpui_bg_mutex_lock(&gpui_bg_mutex);
  channel->closed = 1;
  gpui_bg_job *prev = NULL;
  gpui_bg_job *job = gpui_bg_queue_head;
  while (job != NULL) {
    gpui_bg_job *next = job->next;
    if (job->channel == channel) {
      if (prev == NULL) {
        gpui_bg_queue_head = next;
      } else {
        prev->next = next;
      }
      if (gpui_bg_queue_tail == job) {
        gpui_bg_queue_tail = prev;
      }
      gpui_bg_job_free(job);
      channel->refs -= 1;
    } else {
      prev = job;
    }
    job = next;
  }
  job = channel->done_head;
  while (job != NULL) {
    gpui_bg_job *next = job->next;
    gpui_bg_job_free(job);
    job = next;
  }
  channel->done_head = NULL;
  channel->done_tail = NULL;
  channel->outstanding = 0;
  gpui_bg_channel_release_locked(channel);
  gpui_bg_mutex_unlock(&gpui_bg_mutex);
}

MOONBIT_FFI_EXPORT void *gpui_bg_channel_new(void) {
  gpui_bg_channel **payload = (gpui_bg_channel **)moonbit_make_external_object(
      gpui_bg_channel_finalize, sizeof(gpui_bg_channel *));
  gpui_bg_channel *channel = (gpui_bg_channel *)gpui_bg_alloc(sizeof(gpui_bg_channel));
  gpui_bg_cond_init(&channel->done_cv);
  channel->next_id = 1;
  channel->refs = 1;
  *payload = channel;
  return payload;
}

MOONBIT_FFI_EXPORT int64_t gpui_bg_submit(void *handle, void *box) {
  gpui_bg_channel *channel = *(gpui_bg_channel **)handle;
  gpui_bg_job *job = *(gpui_bg_job **)box;
  if (job == NULL || job->state != GPUI_BG_NEW) {
    gpui_bg_fatal("job has already been run or submitted");
  }
  *(gpui_bg_job **)box = NULL;
  job->state = GPUI_BG_SUBMITTED;
  job->channel = channel;
  job->next = NULL;
  gpui_bg_mutex_lock(&gpui_bg_mutex);
  gpui_bg_start_locked();
  int64_t id = channel->next_id;
  channel->next_id += 1;
  job->id = id;
  channel->refs += 1;
  channel->outstanding += 1;
  if (gpui_bg_queue_tail == NULL) {
    gpui_bg_queue_head = job;
  } else {
    gpui_bg_queue_tail->next = job;
  }
  gpui_bg_queue_tail = job;
  gpui_bg_cond_signal(&gpui_bg_work_cv);
  gpui_bg_mutex_unlock(&gpui_bg_mutex);
  return id;
}

// 取消任务：排队中的直接移除并释放；执行中的跑完后释放；已完成还没取走的
// 直接释放。
MOONBIT_FFI_EXPORT void gpui_bg_cancel(void *handle, int64_t id) {
  gpui_bg_channel *channel = *(gpui_bg_channel **)handle;
  gpui_bg_mutex_lock(&gpui_bg_mutex);
  gpui_bg_job *prev = NULL;
  for (gpui_bg_job *job = gpui_bg_queue_head; job != NULL; job = job->next) {
    if (job->channel == channel && job->id == id) {
      if (prev == NULL) {
        gpui_bg_queue_head = job->next;
      } else {
        prev->next = job->next;
      }
      if (gpui_bg_queue_tail == job) {
        gpui_bg_queue_tail = prev;
      }
      gpui_bg_job_free(job);
      channel->outstanding -= 1;
      gpui_bg_channel_release_locked(channel);
      gpui_bg_mutex_unlock(&gpui_bg_mutex);
      return;
    }
    prev = job;
  }
  for (int32_t i = 0; i < GPUI_BG_MAX_WORKERS; i++) {
    gpui_bg_job *job = gpui_bg_running[i];
    if (job != NULL && job->channel == channel && job->id == id) {
      if (!job->cancelled) {
        job->cancelled = 1;
        channel->outstanding -= 1;
      }
      gpui_bg_mutex_unlock(&gpui_bg_mutex);
      return;
    }
  }
  prev = NULL;
  for (gpui_bg_job *job = channel->done_head; job != NULL; job = job->next) {
    if (job->id == id) {
      if (prev == NULL) {
        channel->done_head = job->next;
      } else {
        prev->next = job->next;
      }
      if (channel->done_tail == job) {
        channel->done_tail = prev;
      }
      gpui_bg_job_free(job);
      break;
    }
    prev = job;
  }
  gpui_bg_mutex_unlock(&gpui_bg_mutex);
}

// 下一个已完成任务的编号。没有已完成的任务时：`block` 为真且还有未完成的
// 任务就等待，否则返回 0。
MOONBIT_FFI_EXPORT int64_t gpui_bg_next(void *handle, int32_t block) {
  gpui_bg_channel *channel = *(gpui_bg_channel **)handle;
  gpui_bg_mutex_lock(&gpui_bg_mutex);
  while (channel->done_head == NULL && block && channel->outstanding > 0) {
    gpui_bg_cond_wait(&channel->done_cv, &gpui_bg_mutex);
  }
  int64_t id = channel->done_head == NULL ? 0 : channel->done_head->id;
  gpui_bg_mutex_unlock(&gpui_bg_mutex);
  return id;
}

// 取走 `gpui_bg_next` 返回的那个任务，包成新的任务对象交回。
MOONBIT_FFI_EXPORT void *gpui_bg_take(void *handle) {
  gpui_bg_channel *channel = *(gpui_bg_channel **)handle;
  gpui_bg_mutex_lock(&gpui_bg_mutex);
  gpui_bg_job *job = channel->done_head;
  if (job != NULL) {
    channel->done_head = job->next;
    if (channel->done_head == NULL) {
      channel->done_tail = NULL;
    }
  }
  gpui_bg_mutex_unlock(&gpui_bg_mutex);
  if (job == NULL) {
    gpui_bg_fatal("no finished job to take");
  }
  job->next = NULL;
  job->channel = NULL;
  return gpui_bg_box(job);
}

MOONBIT_FFI_EXPORT int32_t gpui_bg_outstanding(void *handle) {
  gpui_bg_channel *channel = *(gpui_bg_channel **)handle;
  gpui_bg_mutex_lock(&gpui_bg_mutex);
  int32_t outstanding = channel->outstanding;
  gpui_bg_mutex_unlock(&gpui_bg_mutex);
  return outstanding;
}

void gpui_bg_set_waker(void (*waker)(void)) {
  atomic_store(&gpui_bg_waker, (uintptr_t)waker);
}

// ---- 消息流 ----

struct gpui_bg_message {
  struct gpui_bg_message *next;
  size_t len;
  uint8_t data[];
};

// 字段都由 gpui_bg_mutex 保护
struct gpui_bg_stream {
  gpui_bg_cond_t cv;
  gpui_bg_message *head;
  gpui_bg_message *tail;
  int32_t finished;
  int32_t code;
  // MoonBit 对象已释放，之后推送的消息直接丢弃
  int32_t closed;
  // 生产者一份，MoonBit 对象一份
  int32_t refs;
};

static void gpui_bg_stream_clear_locked(gpui_bg_stream *stream) {
  gpui_bg_message *m = stream->head;
  while (m != NULL) {
    gpui_bg_message *next = m->next;
    free(m);
    m = next;
  }
  stream->head = NULL;
  stream->tail = NULL;
}

static void gpui_bg_stream_release_locked(gpui_bg_stream *stream) {
  stream->refs -= 1;
  if (stream->refs == 0) {
    gpui_bg_stream_clear_locked(stream);
    gpui_bg_cond_destroy(&stream->cv);
    free(stream);
  }
}

gpui_bg_stream *gpui_bg_stream_create(void) {
  gpui_bg_stream *stream = (gpui_bg_stream *)gpui_bg_alloc(sizeof(gpui_bg_stream));
  gpui_bg_cond_init(&stream->cv);
  stream->refs = 1;
  return stream;
}

static void gpui_bg_stream_finalize(void *payload) {
  gpui_bg_stream *stream = *(gpui_bg_stream **)payload;
  gpui_bg_mutex_lock(&gpui_bg_mutex);
  stream->closed = 1;
  gpui_bg_stream_clear_locked(stream);
  gpui_bg_stream_release_locked(stream);
  gpui_bg_mutex_unlock(&gpui_bg_mutex);
}

void *gpui_bg_stream_object(gpui_bg_stream *stream) {
  gpui_bg_stream **payload = (gpui_bg_stream **)moonbit_make_external_object(
      gpui_bg_stream_finalize, sizeof(gpui_bg_stream *));
  *payload = stream;
  gpui_bg_mutex_lock(&gpui_bg_mutex);
  stream->refs += 1;
  gpui_bg_mutex_unlock(&gpui_bg_mutex);
  return payload;
}

gpui_bg_message *gpui_bg_message_new(size_t len) {
  gpui_bg_message *m = (gpui_bg_message *)malloc(sizeof(gpui_bg_message) + len);
  if (m == NULL) {
    gpui_bg_fatal("out of memory");
  }
  m->next = NULL;
  m->len = len;
  return m;
}

uint8_t *gpui_bg_message_data(gpui_bg_message *message) { return message->data; }

void gpui_bg_message_free(gpui_bg_message *message) { free(message); }

void gpui_bg_stream_push(gpui_bg_stream *stream, const void *data, size_t len) {
  gpui_bg_message *m = gpui_bg_message_new(len);
  if (len > 0) {
    memcpy(m->data, data, len);
  }
  gpui_bg_stream_push_message(stream, m);
}

void gpui_bg_stream_push_message(gpui_bg_stream *stream, gpui_bg_message *m) {
  gpui_bg_mutex_lock(&gpui_bg_mutex);
  if (stream->closed) {
    gpui_bg_mutex_unlock(&gpui_bg_mutex);
    free(m);
    return;
  }
  if (stream->tail == NULL) {
    stream->head = m;
  } else {
    stream->tail->next = m;
  }
  stream->tail = m;
  gpui_bg_cond_broadcast(&stream->cv);
  gpui_bg_mutex_unlock(&gpui_bg_mutex);
  gpui_bg_wake();
}

void gpui_bg_stream_finish(gpui_bg_stream *stream, int32_t code) {
  gpui_bg_mutex_lock(&gpui_bg_mutex);
  stream->finished = 1;
  stream->code = code;
  gpui_bg_cond_broadcast(&stream->cv);
  int32_t wake = !stream->closed;
  gpui_bg_stream_release_locked(stream);
  gpui_bg_mutex_unlock(&gpui_bg_mutex);
  if (wake) {
    gpui_bg_wake();
  }
}

// 0：暂时没有消息；1：有消息可取；2：生产者已结束，消息也取完了。`block` 为真
// 时等到不是 0 为止。
MOONBIT_FFI_EXPORT int32_t gpui_bg_stream_state(void *object, int32_t block) {
  gpui_bg_stream *stream = *(gpui_bg_stream **)object;
  gpui_bg_mutex_lock(&gpui_bg_mutex);
  while (block && stream->head == NULL && !stream->finished) {
    gpui_bg_cond_wait(&stream->cv, &gpui_bg_mutex);
  }
  int32_t state = stream->head != NULL ? 1 : (stream->finished ? 2 : 0);
  gpui_bg_mutex_unlock(&gpui_bg_mutex);
  return state;
}

// 取走最早的一条消息；只能在 gpui_bg_stream_state 返回 1 之后调用。
MOONBIT_FFI_EXPORT moonbit_bytes_t gpui_bg_stream_pop(void *object) {
  gpui_bg_stream *stream = *(gpui_bg_stream **)object;
  gpui_bg_mutex_lock(&gpui_bg_mutex);
  gpui_bg_message *m = stream->head;
  if (m != NULL) {
    stream->head = m->next;
    if (stream->head == NULL) {
      stream->tail = NULL;
    }
  }
  gpui_bg_mutex_unlock(&gpui_bg_mutex);
  if (m == NULL) {
    gpui_bg_fatal("no message to pop");
  }
  moonbit_bytes_t bytes = moonbit_make_bytes_raw((int32_t)m->len);
  if (m->len > 0) {
    memcpy(bytes, m->data, m->len);
  }
  free(m);
  return bytes;
}

MOONBIT_FFI_EXPORT int32_t gpui_bg_stream_code(void *object) {
  gpui_bg_stream *stream = *(gpui_bg_stream **)object;
  gpui_bg_mutex_lock(&gpui_bg_mutex);
  int32_t code = stream->code;
  gpui_bg_mutex_unlock(&gpui_bg_mutex);
  return code;
}

// ---- 测试用 ----

MOONBIT_FFI_EXPORT int32_t gpui_bg_worker_count(void) {
  return gpui_bg_compute_workers();
}

// 测试任务：等 delay_ms 毫秒，结果是 value * 2；释放时计数。
typedef struct {
  int32_t value;
  int32_t delay_ms;
  int32_t result;
} gpui_bg_test_data;

static atomic_int gpui_bg_test_destroyed = 0;

static void gpui_bg_test_run(void *data) {
  gpui_bg_test_data *d = (gpui_bg_test_data *)data;
  if (d->delay_ms > 0) {
    gpui_bg_sleep_ms(d->delay_ms);
  }
  d->result = d->value * 2;
}

static void gpui_bg_test_destroy(void *data) {
  free(data);
  atomic_fetch_add(&gpui_bg_test_destroyed, 1);
}

MOONBIT_FFI_EXPORT void *gpui_bg_test_job_new(int32_t value, int32_t delay_ms) {
  gpui_bg_test_data *d = (gpui_bg_test_data *)gpui_bg_alloc(sizeof(gpui_bg_test_data));
  d->value = value;
  d->delay_ms = delay_ms;
  return gpui_bg_job_new(gpui_bg_test_run, gpui_bg_test_destroy, d);
}

MOONBIT_FFI_EXPORT int32_t gpui_bg_test_job_result(void *box) {
  gpui_bg_test_data *d = (gpui_bg_test_data *)gpui_bg_job_data(box);
  return d == NULL ? -1 : d->result;
}

MOONBIT_FFI_EXPORT int32_t gpui_bg_test_destroyed_count(void) {
  return atomic_load(&gpui_bg_test_destroyed);
}

// 测试消息流：另起一个线程，每隔 delay_ms 毫秒推送 "msg i"，共 count 条，最后
// 以 count 为结束码结束。
typedef struct {
  gpui_bg_stream *stream;
  int32_t count;
  int32_t delay_ms;
} gpui_bg_test_producer;

static gpui_bg_thread_ret GPUI_BG_THREAD_CALL gpui_bg_test_produce(void *arg) {
  gpui_bg_test_producer *p = (gpui_bg_test_producer *)arg;
  for (int32_t i = 0; i < p->count; i++) {
    if (p->delay_ms > 0) {
      gpui_bg_sleep_ms(p->delay_ms);
    }
    char buf[32];
    int n = snprintf(buf, sizeof(buf), "msg %d", (int)i);
    gpui_bg_stream_push(p->stream, buf, (size_t)n);
  }
  gpui_bg_stream_finish(p->stream, p->count);
  free(p);
  return GPUI_BG_THREAD_EXIT;
}

MOONBIT_FFI_EXPORT void *gpui_bg_test_stream_new(int32_t count, int32_t delay_ms) {
  gpui_bg_test_producer *p =
      (gpui_bg_test_producer *)gpui_bg_alloc(sizeof(gpui_bg_test_producer));
  p->stream = gpui_bg_stream_create();
  p->count = count;
  p->delay_ms = delay_ms;
  void *object = gpui_bg_stream_object(p->stream);
  if (!gpui_bg_thread_spawn(gpui_bg_test_produce, p, 0)) {
    gpui_bg_fatal("failed to create producer thread");
  }
  return object;
}

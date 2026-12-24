// 工作端的 C 部分（见 docs/worker.md）。
//
// 工作端执行应用自己的 MoonBit 代码，有两种放法：
// - 手机：同一个进程里的线程。构建时 scripts/lib/worker-cc.cjs 把 moonc 生成的 C 里可变的全局变量
//   改成线程局部变量，每个线程调用一次应用的 main 就有一份自己的全局状态，和主线程不共用任何
//   MoonBit 对象。main 执行到 `@worker.serve` 时开始等请求，不会再往下启动界面。
// - 桌面：同一个可执行文件的另一个进程，请求和结果走标准输入输出。主进程一侧用 `@process`，
//   这里只有子进程一侧。
//
// 两边交接的只有字节：线程之间直接移交没有别人引用的 `Bytes` 对象（它没有子对象，引用计数为 1
// 时换一个线程用是安全的），有别人引用时才复制。

#ifndef _WIN32
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#endif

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
#include <fcntl.h>
#include <io.h>
#include <process.h>
#else
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <unistd.h>
#ifdef __APPLE__
#include <mach-o/dyld.h>
#endif
#endif

#include "moonbit.h"
#include "../../background/background.h"

MOONBIT_EXPORT _Noreturn void moonbit_panic(void);
MOONBIT_EXPORT int32_t moonbit_is_unique_ptr(void *ptr);

// ---- 平台差异 ----

#ifdef _WIN32

typedef CONDITION_VARIABLE gpui_worker_cond;
#define GPUI_WORKER_TLS __declspec(thread)
static SRWLOCK gpui_worker_mutex = SRWLOCK_INIT;
static void gpui_worker_lock(void) { AcquireSRWLockExclusive(&gpui_worker_mutex); }
static void gpui_worker_unlock(void) { ReleaseSRWLockExclusive(&gpui_worker_mutex); }
static void gpui_worker_cond_init(gpui_worker_cond *cond) { InitializeConditionVariable(cond); }
static void gpui_worker_cond_destroy(gpui_worker_cond *cond) { (void)cond; }
static void gpui_worker_cond_signal(gpui_worker_cond *cond) { WakeConditionVariable(cond); }
static void gpui_worker_cond_wait(gpui_worker_cond *cond) {
  SleepConditionVariableSRW(cond, &gpui_worker_mutex, INFINITE, 0);
}

#else

typedef pthread_cond_t gpui_worker_cond;
#define GPUI_WORKER_TLS _Thread_local
static pthread_mutex_t gpui_worker_mutex = PTHREAD_MUTEX_INITIALIZER;
static void gpui_worker_lock(void) { pthread_mutex_lock(&gpui_worker_mutex); }
static void gpui_worker_unlock(void) { pthread_mutex_unlock(&gpui_worker_mutex); }
static void gpui_worker_cond_init(gpui_worker_cond *cond) { pthread_cond_init(cond, NULL); }
static void gpui_worker_cond_destroy(gpui_worker_cond *cond) { pthread_cond_destroy(cond); }
static void gpui_worker_cond_signal(gpui_worker_cond *cond) { pthread_cond_signal(cond); }
static void gpui_worker_cond_wait(gpui_worker_cond *cond) {
  pthread_cond_wait(cond, &gpui_worker_mutex);
}

#endif

static _Noreturn void gpui_worker_fatal(const char *message) {
  fprintf(stderr, "Moonbow worker: %s\n", message);
  abort();
}

static void *gpui_worker_alloc(size_t size) {
  void *p = calloc(1, size);
  if (p == NULL) {
    gpui_worker_fatal("out of memory");
  }
  return p;
}

// ---- 数据 ----

// 工作端发回的消息种类，和 worker/link_native.mbt 一致。
enum {
  // 已经执行到 `@worker.serve`
  GPUI_WORKER_READY = 0,
  GPUI_WORKER_PROGRESS = 1,
  GPUI_WORKER_DONE = 2,
  GPUI_WORKER_FAILED = 3,
  GPUI_WORKER_UNKNOWN = 4,
  // 开始之前就取消了，没有执行
  GPUI_WORKER_DROPPED = 5,
};

// 工作端结束的原因，只有线程用（进程用它的退出码）。
enum { GPUI_WORKER_EXIT_CLOSED = 0, GPUI_WORKER_EXIT_CRASHED = 1, GPUI_WORKER_EXIT_NOT_SERVED = 2 };

typedef struct gpui_worker_request {
  struct gpui_worker_request *next;
  int32_t id;
  int32_t canceled;
  // 只有这里引用的对象
  moonbit_bytes_t name;
  moonbit_bytes_t input;
} gpui_worker_request;

typedef struct gpui_worker_reply {
  struct gpui_worker_reply *next;
  moonbit_bytes_t data;
} gpui_worker_reply;

// 一个工作端。除了 `canceled` 都由 gpui_worker_mutex 保护。
typedef struct {
  // 有新请求，或者关闭了
  gpui_worker_cond cond;
  gpui_worker_request *head;
  gpui_worker_request *tail;
  // 正在执行的请求，没有时是 NULL。只有工作端自己换它
  gpui_worker_request *running;
  // 正在执行的请求已经取消，处理函数随时来查
  atomic_int canceled;
  int32_t closed;
  // 主线程的句柄一份，工作端一份
  int32_t refs;
  // 发往主线程：每条结果先放进 replies，再往 stream 推一条 {种类, 编号}。子进程里两者都不用
  gpui_bg_stream *stream;
  gpui_worker_reply *reply_head;
  gpui_worker_reply *reply_tail;
} gpui_worker;

static void gpui_worker_free_request(gpui_worker_request *request) {
  if (request->name != NULL) moonbit_decref(request->name);
  if (request->input != NULL) moonbit_decref(request->input);
  free(request);
}

// 拿走 `bytes` 的一份引用，返回可以交给别的线程的对象：没有别人引用时就是它自己。
static moonbit_bytes_t gpui_worker_detach(moonbit_bytes_t bytes) {
  if (moonbit_is_unique_ptr(bytes)) {
    return bytes;
  }
  int32_t len = (int32_t)Moonbit_array_length(bytes);
  moonbit_bytes_t copy = moonbit_make_bytes_raw(len);
  if (len > 0) {
    memcpy(copy, bytes, (size_t)len);
  }
  moonbit_decref(bytes);
  return copy;
}

// 丢掉排队的请求。持有锁时调用。
static void gpui_worker_clear_requests(gpui_worker *worker) {
  while (worker->head != NULL) {
    gpui_worker_request *next = worker->head->next;
    gpui_worker_free_request(worker->head);
    worker->head = next;
  }
  worker->tail = NULL;
}

// 持有锁时调用。
static void gpui_worker_release(gpui_worker *worker) {
  worker->refs -= 1;
  if (worker->refs > 0) {
    return;
  }
  gpui_worker_clear_requests(worker);
  while (worker->reply_head != NULL) {
    gpui_worker_reply *next = worker->reply_head->next;
    moonbit_decref(worker->reply_head->data);
    free(worker->reply_head);
    worker->reply_head = next;
  }
  gpui_worker_cond_destroy(&worker->cond);
  free(worker);
}

static gpui_worker *gpui_worker_new(void) {
  gpui_worker *worker = (gpui_worker *)gpui_worker_alloc(sizeof(gpui_worker));
  gpui_worker_cond_init(&worker->cond);
  worker->refs = 1;
  return worker;
}

static void gpui_worker_enqueue(gpui_worker *worker, int32_t id, moonbit_bytes_t name,
                                moonbit_bytes_t input) {
  gpui_worker_request *request =
      (gpui_worker_request *)gpui_worker_alloc(sizeof(gpui_worker_request));
  request->id = id;
  request->name = name;
  request->input = input;
  gpui_worker_lock();
  if (worker->closed) {
    gpui_worker_unlock();
    gpui_worker_free_request(request);
    return;
  }
  if (worker->tail == NULL) {
    worker->head = request;
  } else {
    worker->tail->next = request;
  }
  worker->tail = request;
  gpui_worker_cond_signal(&worker->cond);
  gpui_worker_unlock();
}

static void gpui_worker_mark_canceled(gpui_worker *worker, int32_t id) {
  gpui_worker_lock();
  if (worker->running != NULL && worker->running->id == id) {
    atomic_store(&worker->canceled, 1);
  } else {
    for (gpui_worker_request *r = worker->head; r != NULL; r = r->next) {
      if (r->id == id) {
        r->canceled = 1;
        break;
      }
    }
  }
  gpui_worker_unlock();
}

// ---- 当前线程的角色 ----

typedef struct gpui_worker_thread {
  gpui_worker_cond cond;
  // 要服务的工作端。空闲的线程没有，等主线程分派
  gpui_worker *worker;
  // 执行到过 `@worker.serve`
  int32_t served;
  struct gpui_worker_thread *next_idle;
} gpui_worker_thread;

// 工作线程自己的信息，主线程上是 NULL
static GPUI_WORKER_TLS gpui_worker_thread *gpui_worker_self;
// 正在服务的工作端，主线程上是 NULL
static GPUI_WORKER_TLS gpui_worker *gpui_worker_current;

// 应用的 main。只有改写过的程序会登记，见 gpui_worker_enter。之后不再改变，先于任何工作线程写入
static int (*gpui_worker_entry)(int, char **);

// 0：主线程；1：工作线程；2：工作进程里已经开始服务。
MOONBIT_FFI_EXPORT int32_t gpui_worker_role(void) {
  if (gpui_worker_self != NULL) return 1;
  return gpui_worker_current != NULL ? 2 : 0;
}

// worker-cc.cjs 在应用的 main 开头插入的调用。主线程登记入口，返回 1，接着初始化运行时；工作线程
// 再次进入 main 时返回 0，运行时已经初始化过了，只需要初始化本线程的全局变量。
int32_t gpui_worker_enter(int (*entry)(int, char **)) {
  if (gpui_worker_self != NULL) return 0;
  gpui_worker_entry = entry;
  return 1;
}

MOONBIT_FFI_EXPORT int32_t gpui_worker_has_threads(void) { return gpui_worker_entry != NULL; }

// 向主进程发送结果。只有工作进程用，实现在后面。
static void gpui_worker_write_reply(int32_t kind, int32_t id, moonbit_bytes_t data);

// 把一条结果交给主线程。拿走 `data` 的一份引用。
static void gpui_worker_post(gpui_worker *worker, int32_t kind, int32_t id, moonbit_bytes_t data) {
  if (worker->stream == NULL) {
    gpui_worker_write_reply(kind, id, data);
    moonbit_decref(data);
    return;
  }
  data = gpui_worker_detach(data);
  gpui_worker_reply *reply = (gpui_worker_reply *)gpui_worker_alloc(sizeof(gpui_worker_reply));
  reply->data = data;
  gpui_worker_lock();
  if (worker->closed) {
    gpui_worker_unlock();
    moonbit_decref(data);
    free(reply);
    return;
  }
  if (worker->reply_tail == NULL) {
    worker->reply_head = reply;
  } else {
    worker->reply_tail->next = reply;
  }
  worker->reply_tail = reply;
  gpui_worker_unlock();
  uint8_t message[5] = {(uint8_t)kind, (uint8_t)id, (uint8_t)(id >> 8), (uint8_t)(id >> 16),
                        (uint8_t)(id >> 24)};
  gpui_bg_stream_push(worker->stream, message, sizeof(message));
}

// ---- 工作端一侧，由 `@worker.serve` 调用 ----

static int32_t gpui_worker_start_process(void);

// 工作线程不再服务当前的工作端：结束消息流，放掉它。
static void gpui_worker_leave(int32_t code) {
  gpui_worker *worker = gpui_worker_current;
  gpui_worker_current = NULL;
  gpui_worker_self->worker = NULL;
  gpui_bg_stream_finish(worker->stream, code);
  gpui_worker_lock();
  worker->closed = 1;
  gpui_worker_release(worker);
  gpui_worker_unlock();
}

static gpui_worker_thread *gpui_worker_idle;

// 等着服务下一个工作端。返回 0 表示不会再有了，`@worker.serve` 应当返回。
//
// 工作线程服务完一个工作端后不退出，等着给以后新建的用：MoonBit 没有释放全局变量的办法，每次都用
// 新线程的话，它们会一直泄漏。
MOONBIT_FFI_EXPORT int32_t gpui_worker_attach(void) {
  gpui_worker_thread *self = gpui_worker_self;
  if (self == NULL) {
    if (gpui_worker_current != NULL || !gpui_worker_start_process()) return 0;
  } else {
    gpui_worker_lock();
    if (self->worker == NULL) {
      self->next_idle = gpui_worker_idle;
      gpui_worker_idle = self;
      while (self->worker == NULL) {
        gpui_worker_cond_wait(&self->cond);
      }
    }
    gpui_worker_unlock();
    self->served = 1;
    gpui_worker_current = self->worker;
  }
  gpui_worker_post(gpui_worker_current, GPUI_WORKER_READY, 0, moonbit_make_bytes_raw(0));
  return 1;
}

// 等下一个请求，返回它的编号；工作端关闭后返回 0。
MOONBIT_FFI_EXPORT int32_t gpui_worker_next(void) {
  gpui_worker *worker = gpui_worker_current;
  gpui_worker_lock();
  for (;;) {
    while (worker->head == NULL && !worker->closed) {
      gpui_worker_cond_wait(&worker->cond);
    }
    if (worker->closed) {
      gpui_worker_unlock();
      if (gpui_worker_self != NULL) gpui_worker_leave(GPUI_WORKER_EXIT_CLOSED);
      return 0;
    }
    gpui_worker_request *request = worker->head;
    worker->head = request->next;
    if (worker->head == NULL) worker->tail = NULL;
    if (!request->canceled) {
      worker->running = request;
      atomic_store(&worker->canceled, 0);
      gpui_worker_unlock();
      return request->id;
    }
    gpui_worker_unlock();
    int32_t id = request->id;
    gpui_worker_free_request(request);
    gpui_worker_post(worker, GPUI_WORKER_DROPPED, id, moonbit_make_bytes_raw(0));
    gpui_worker_lock();
  }
}

// 正在执行的请求的名字和输入，各取一次。
MOONBIT_FFI_EXPORT moonbit_bytes_t gpui_worker_name(void) {
  gpui_worker_request *request = gpui_worker_current->running;
  moonbit_bytes_t name = request->name;
  request->name = NULL;
  return name;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t gpui_worker_input(void) {
  gpui_worker_request *request = gpui_worker_current->running;
  moonbit_bytes_t input = request->input;
  request->input = NULL;
  return input;
}

MOONBIT_FFI_EXPORT int32_t gpui_worker_is_canceled(void) {
  gpui_worker *worker = gpui_worker_current;
  return worker == NULL || atomic_load(&worker->canceled);
}

// 发送进度，或者以结果结束正在执行的请求。拿走 `data` 的一份引用。
MOONBIT_FFI_EXPORT void gpui_worker_reply_with(int32_t kind, moonbit_bytes_t data) {
  gpui_worker *worker = gpui_worker_current;
  if (worker == NULL || worker->running == NULL) {
    // 处理函数把 `Request` 留到了请求结束之后
    moonbit_decref(data);
    return;
  }
  int32_t id = worker->running->id;
  int32_t canceled = atomic_load(&worker->canceled);
  if (kind == GPUI_WORKER_PROGRESS) {
    if (canceled) {
      moonbit_decref(data);
    } else {
      gpui_worker_post(worker, kind, id, data);
    }
    return;
  }
  gpui_worker_lock();
  gpui_worker_request *request = worker->running;
  worker->running = NULL;
  gpui_worker_unlock();
  gpui_worker_free_request(request);
  if (canceled) {
    // 没有人要结果，不必搬运
    moonbit_decref(data);
    data = moonbit_make_bytes_raw(0);
  }
  gpui_worker_post(worker, kind, id, data);
}

// worker-cc.cjs 把应用代码里的 moonbit_panic（数组越界、abort 等）换成它：工作线程上只结束这个线程。
// 它的 MoonBit 堆和别的线程没有关系，不再使用就是安全的，但占的内存收不回来。
_Noreturn void gpui_worker_panic(void) {
#ifndef _WIN32
  gpui_worker_thread *self = gpui_worker_self;
  if (self != NULL) {
    if (gpui_worker_current != NULL) {
      gpui_worker_leave(GPUI_WORKER_EXIT_CRASHED);
    } else if (self->worker != NULL) {
      // main 在 `@worker.serve` 之前就崩溃了
      gpui_worker_current = self->worker;
      gpui_worker_leave(GPUI_WORKER_EXIT_CRASHED);
    }
    gpui_worker_cond_destroy(&self->cond);
    free(self);
    gpui_worker_self = NULL;
    pthread_exit(NULL);
  }
#endif
  moonbit_panic();
}

// ---- 工作线程，主线程一侧 ----

#ifndef _WIN32

// 主线程的栈一般是 8 MB，处理函数按同样的深度写。只占地址空间，用到才分配。
#define GPUI_WORKER_STACK_SIZE ((size_t)8 * 1024 * 1024)

static void *gpui_worker_thread_main(void *arg) {
  gpui_worker_thread *self = (gpui_worker_thread *)arg;
  gpui_worker_self = self;
#ifdef __APPLE__
  pthread_setname_np("moonbow.worker");
  // 界面在等结果，但不该和界面抢大核
  pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, 0);
#else
  pthread_setname_np(pthread_self(), "moonbow.worker");
#endif
  static char name[] = "worker";
  static char *argv[] = {name, NULL};
  gpui_worker_entry(1, argv);
  // `@worker.serve` 在线程上不会返回，走到这里说明 main 没有调用它
  gpui_worker_current = self->worker;
  if (gpui_worker_current != NULL) {
    gpui_worker_leave(GPUI_WORKER_EXIT_NOT_SERVED);
  }
  gpui_worker_cond_destroy(&self->cond);
  free(self);
  gpui_worker_self = NULL;
  return NULL;
}

static int gpui_worker_spawn_thread(gpui_worker *worker) {
  gpui_worker_thread *thread = (gpui_worker_thread *)gpui_worker_alloc(sizeof(gpui_worker_thread));
  gpui_worker_cond_init(&thread->cond);
  thread->worker = worker;
  pthread_attr_t attr;
  pthread_attr_init(&attr);
  pthread_attr_setstacksize(&attr, GPUI_WORKER_STACK_SIZE);
  pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
  pthread_t id;
  int rc = pthread_create(&id, &attr, gpui_worker_thread_main, thread);
  pthread_attr_destroy(&attr);
  if (rc != 0) {
    gpui_worker_cond_destroy(&thread->cond);
    free(thread);
  }
  return rc == 0;
}

#else

static int gpui_worker_spawn_thread(gpui_worker *worker) {
  (void)worker;
  return 0;
}

#endif

// 主线程不再要这个工作端：排队的请求丢掉，正在执行的得知取消，结束后线程转为空闲。
static void gpui_worker_shut(gpui_worker *worker) {
  gpui_worker_lock();
  worker->closed = 1;
  atomic_store(&worker->canceled, 1);
  gpui_worker_clear_requests(worker);
  gpui_worker_cond_signal(&worker->cond);
  gpui_worker_unlock();
}

// 主线程的句柄。
typedef struct {
  gpui_worker *worker;
  // 消息流对象，被 gpui_worker_stream 取走之前归这里
  void *stream;
} gpui_worker_handle;

static void gpui_worker_finalize(void *payload) {
  gpui_worker_handle *handle = (gpui_worker_handle *)payload;
  if (handle->stream != NULL) moonbit_decref(handle->stream);
  if (handle->worker == NULL) return;
  gpui_worker_shut(handle->worker);
  gpui_worker_lock();
  gpui_worker_release(handle->worker);
  gpui_worker_unlock();
}

// 用空闲的线程或者新线程启动一个工作端。起不了线程时返回的句柄是空的，见 gpui_worker_started。
MOONBIT_FFI_EXPORT void *gpui_worker_start(void) {
  gpui_worker_handle *handle = (gpui_worker_handle *)moonbit_make_external_object(
      gpui_worker_finalize, sizeof(gpui_worker_handle));
  gpui_worker *worker = gpui_worker_new();
  worker->stream = gpui_bg_stream_create();
  worker->refs = 2;
  handle->worker = worker;
  // 线程启动之后随时可能结束消息流，要先取对象
  handle->stream = gpui_bg_stream_object(worker->stream);
  gpui_worker_lock();
  gpui_worker_thread *idle = gpui_worker_idle;
  if (idle != NULL) {
    gpui_worker_idle = idle->next_idle;
    idle->next_idle = NULL;
    idle->worker = worker;
    gpui_worker_cond_signal(&idle->cond);
  }
  gpui_worker_unlock();
  if (idle == NULL && !gpui_worker_spawn_thread(worker)) {
    gpui_bg_stream_finish(worker->stream, GPUI_WORKER_EXIT_CLOSED);
    gpui_worker_lock();
    worker->refs = 1;
    gpui_worker_release(worker);
    gpui_worker_unlock();
    handle->worker = NULL;
  }
  return handle;
}

MOONBIT_FFI_EXPORT int32_t gpui_worker_started(void *object) {
  return ((gpui_worker_handle *)object)->worker != NULL;
}

// 结果的消息流，每条是 5 个字节：种类和小端的编号。收到一条就用 gpui_worker_take 取一次内容。
// 只能取一次。
MOONBIT_FFI_EXPORT void *gpui_worker_stream(void *object) {
  gpui_worker_handle *handle = (gpui_worker_handle *)object;
  void *stream = handle->stream;
  handle->stream = NULL;
  return stream;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t gpui_worker_take(void *object) {
  gpui_worker *worker = ((gpui_worker_handle *)object)->worker;
  gpui_worker_lock();
  gpui_worker_reply *reply = worker->reply_head;
  if (reply != NULL) {
    worker->reply_head = reply->next;
    if (worker->reply_head == NULL) worker->reply_tail = NULL;
  }
  gpui_worker_unlock();
  if (reply == NULL) gpui_worker_fatal("no reply to take");
  moonbit_bytes_t data = reply->data;
  free(reply);
  return data;
}

// 拿走 `name`、`input` 各一份引用。
MOONBIT_FFI_EXPORT void gpui_worker_send(void *object, int32_t id, moonbit_bytes_t name,
                                         moonbit_bytes_t input) {
  gpui_worker_enqueue(((gpui_worker_handle *)object)->worker, id, gpui_worker_detach(name),
                      gpui_worker_detach(input));
}

MOONBIT_FFI_EXPORT void gpui_worker_cancel(void *object, int32_t id) {
  gpui_worker_mark_canceled(((gpui_worker_handle *)object)->worker, id);
}

MOONBIT_FFI_EXPORT void gpui_worker_close(void *object) {
  gpui_worker_shut(((gpui_worker_handle *)object)->worker);
}

// ---- 工作进程，子进程一侧 ----
//
// 主进程写来的请求：种类（1 请求、2 取消）、编号、名字长度、输入长度，都是小端，后面接名字和输入。
// 发回的结果按 `@process.spawn(frames=true)` 的格式分帧，每条结果两帧：{种类, 编号} 和内容。

enum { GPUI_WORKER_CALL = 1, GPUI_WORKER_CANCEL = 2 };
#define GPUI_WORKER_HEADER_SIZE 13

#ifdef _WIN32
typedef HANDLE gpui_worker_fd;
#else
typedef int gpui_worker_fd;
#endif

static gpui_worker_fd gpui_worker_in;
static gpui_worker_fd gpui_worker_out;

static void gpui_worker_exit_now(void) {
#ifdef _WIN32
  ExitProcess(0);
#else
  _exit(0);
#endif
}

// 读满 `len` 个字节。读不到说明主进程关掉了这个工作端，或者已经退出：正在执行的请求没有人要了，
// 直接结束进程。
static void gpui_worker_read_exact(void *out, size_t len) {
  uint8_t *data = (uint8_t *)out;
  while (len > 0) {
#ifdef _WIN32
    DWORD n = 0;
    DWORD want = len > 0x1000000 ? 0x1000000 : (DWORD)len;
    if (!ReadFile(gpui_worker_in, data, want, &n, NULL)) gpui_worker_exit_now();
#else
    ssize_t n = read(gpui_worker_in, data, len);
    if (n < 0 && errno == EINTR) continue;
    if (n <= 0) gpui_worker_exit_now();
#endif
    data += n;
    len -= (size_t)n;
  }
}

static void gpui_worker_write_exact(const void *source, size_t len) {
  const uint8_t *data = (const uint8_t *)source;
  while (len > 0) {
#ifdef _WIN32
    DWORD n = 0;
    DWORD want = len > 0x1000000 ? 0x1000000 : (DWORD)len;
    if (!WriteFile(gpui_worker_out, data, want, &n, NULL)) gpui_worker_exit_now();
#else
    ssize_t n = write(gpui_worker_out, data, len);
    if (n < 0 && errno == EINTR) continue;
    if (n < 0) gpui_worker_exit_now();
#endif
    data += n;
    len -= (size_t)n;
  }
}

static void gpui_worker_put32(uint8_t *out, uint32_t value) {
  out[0] = (uint8_t)value;
  out[1] = (uint8_t)(value >> 8);
  out[2] = (uint8_t)(value >> 16);
  out[3] = (uint8_t)(value >> 24);
}

static uint32_t gpui_worker_get32(const uint8_t *in) {
  return (uint32_t)in[0] | ((uint32_t)in[1] << 8) | ((uint32_t)in[2] << 16) |
         ((uint32_t)in[3] << 24);
}

static void gpui_worker_write_reply(int32_t kind, int32_t id, moonbit_bytes_t data) {
  uint32_t len = (uint32_t)Moonbit_array_length(data);
  uint8_t header[13];
  gpui_worker_put32(header, 5);
  header[4] = (uint8_t)kind;
  gpui_worker_put32(header + 5, (uint32_t)id);
  gpui_worker_put32(header + 9, len);
  gpui_worker_write_exact(header, sizeof(header));
  gpui_worker_write_exact(data, len);
}

// 读请求的线程：执行请求时也要能收到取消。
#ifdef _WIN32
static unsigned __stdcall gpui_worker_read_requests(void *arg) {
#else
static void *gpui_worker_read_requests(void *arg) {
#endif
  gpui_worker *worker = (gpui_worker *)arg;
  for (;;) {
    uint8_t header[GPUI_WORKER_HEADER_SIZE];
    gpui_worker_read_exact(header, sizeof(header));
    int32_t id = (int32_t)gpui_worker_get32(header + 1);
    if (header[0] == GPUI_WORKER_CANCEL) {
      gpui_worker_mark_canceled(worker, id);
      continue;
    }
    int32_t name_len = (int32_t)gpui_worker_get32(header + 5);
    int32_t input_len = (int32_t)gpui_worker_get32(header + 9);
    // 只分配内存，不碰执行请求的线程上的任何对象
    moonbit_bytes_t name = moonbit_make_bytes_raw(name_len);
    gpui_worker_read_exact(name, (size_t)name_len);
    moonbit_bytes_t input = moonbit_make_bytes_raw(input_len);
    gpui_worker_read_exact(input, (size_t)input_len);
    gpui_worker_enqueue(worker, id, name, input);
  }
}

// 接管标准输入输出，开始读请求。处理函数的 `println` 改写到标准错误，不会混进结果；它启动的子进程
// 也拿不到这两根管道。
static int32_t gpui_worker_start_process(void) {
#ifdef _WIN32
  HANDLE self = GetCurrentProcess();
  if (!DuplicateHandle(self, GetStdHandle(STD_INPUT_HANDLE), self, &gpui_worker_in, 0, FALSE,
                       DUPLICATE_SAME_ACCESS) ||
      !DuplicateHandle(self, GetStdHandle(STD_OUTPUT_HANDLE), self, &gpui_worker_out, 0, FALSE,
                       DUPLICATE_SAME_ACCESS)) {
    gpui_worker_fatal("cannot take over the standard streams");
  }
  fflush(stdout);
  int null_input = _open("NUL", _O_RDONLY);
  if (null_input >= 0) {
    _dup2(null_input, 0);
    _close(null_input);
  }
  _dup2(2, 1);
#else
  gpui_worker_in = fcntl(0, F_DUPFD_CLOEXEC, 3);
  gpui_worker_out = fcntl(1, F_DUPFD_CLOEXEC, 3);
  if (gpui_worker_in < 0 || gpui_worker_out < 0) {
    gpui_worker_fatal("cannot take over the standard streams");
  }
  fflush(stdout);
  int null_input = open("/dev/null", O_RDONLY | O_CLOEXEC);
  if (null_input >= 0) {
    dup2(null_input, 0);
    close(null_input);
  }
  dup2(2, 1);
  // 主进程不读了：写失败后自己退出，不要被信号结束
  signal(SIGPIPE, SIG_IGN);
#endif
  gpui_worker *worker = gpui_worker_new();
  gpui_worker_current = worker;
#ifdef _WIN32
  uintptr_t thread = _beginthreadex(NULL, 0, gpui_worker_read_requests, worker, 0, NULL);
  if (thread == 0) gpui_worker_fatal("cannot start the reader thread");
  CloseHandle((HANDLE)thread);
#else
  pthread_attr_t attr;
  pthread_attr_init(&attr);
  pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
  pthread_t thread;
  int rc = pthread_create(&thread, &attr, gpui_worker_read_requests, worker);
  pthread_attr_destroy(&attr);
  if (rc != 0) gpui_worker_fatal("cannot start the reader thread");
#endif
  return 1;
}

// 当前可执行文件的完整路径（UTF-8），取不到时为空。
MOONBIT_FFI_EXPORT moonbit_bytes_t gpui_worker_program(void) {
  char *path = NULL;
  size_t len = 0;
#if defined(_WIN32)
  wchar_t wide[32768];
  DWORD n = GetModuleFileNameW(NULL, wide, 32768);
  if (n > 0 && n < 32768) {
    int size = WideCharToMultiByte(CP_UTF8, 0, wide, (int)n, NULL, 0, NULL, NULL);
    path = (char *)gpui_worker_alloc((size_t)size + 1);
    WideCharToMultiByte(CP_UTF8, 0, wide, (int)n, path, size, NULL, NULL);
    len = (size_t)size;
  }
#elif defined(__APPLE__)
  uint32_t size = 0;
  _NSGetExecutablePath(NULL, &size);
  path = (char *)gpui_worker_alloc((size_t)size + 1);
  if (_NSGetExecutablePath(path, &size) == 0) len = strlen(path);
#else
  path = (char *)gpui_worker_alloc(4096);
  ssize_t n = readlink("/proc/self/exe", path, 4095);
  if (n > 0) len = (size_t)n;
#endif
  moonbit_bytes_t bytes = moonbit_make_bytes_raw((int32_t)len);
  if (len > 0) memcpy(bytes, path, len);
  free(path);
  return bytes;
}

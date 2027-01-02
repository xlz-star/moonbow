// Windows 桌面插件宿主：请求队列、请求/应答关联、取消、工作线程池、UI 主线程交付队列。
// 由 platform/windows_plugins.c 在 _WIN32 下包含；本地 macOS 测试用 MOONBOW_PLUGINS_PORTABLE
// 以 pthread 运行同一份核心逻辑（两边共享全部队列和状态机代码）。
//
// 线程约定：
// - MoonBit 只在 UI 主线程调用 moonbow_host_send / moonbow_host_next_record。
// - 插件处理器在宿主工作线程执行；回复/事件从任意线程调用 reply 系列函数只进队列。
// - 主线程调 moonbow_host_next_record 取走一条交付记录（二进制打包，见 record 编码）。
// - 任何工作线程提交交付后调用 moonbow_host_wake_impl() 唤醒 UI 事件循环。
//
// 请求句柄是对外不透明的编号（MoonBit 请求 id），取消或终态后立即失效；宿主查找句柄不需要
// 解引用插件手里的指针，因此插件线程在取消后提交迟到回复是安全的（直接丢弃）。
//
// 生产环境（_WIN32）：Win32 CRITICAL_SECTION / CONDITION_VARIABLE / CreateThread。
// 本地测试（!defined(_WIN32) && defined(MOONBOW_PLUGINS_PORTABLE)）：pthread 等价物。
#ifndef MOONBOW_WINDOWS_PLUGINS_H_INC
#define MOONBOW_WINDOWS_PLUGINS_H_INC

#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <stdarg.h>

#include "../include/moonbow/plugin.h"

#ifndef MOONBOW_PLUGIN_WORKER_COUNT
#define MOONBOW_PLUGIN_WORKER_COUNT 4
#endif
#define MW_MAX_WORKERS 16
#define MW_HOST_MESSAGE_BASE 0x4000000000000000LL

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
typedef CRITICAL_SECTION MwLock;
typedef CONDITION_VARIABLE MwCond;
typedef HANDLE MwThread;
#define MW_LOCK_INIT(l) InitializeCriticalSection(l)
#define MW_LOCK_DESTROY(l) DeleteCriticalSection(l)
#define MW_LOCK(l) EnterCriticalSection(l)
#define MW_UNLOCK(l) LeaveCriticalSection(l)
#define MW_COND_INIT(c) InitializeConditionVariable(c)
#define MW_COND_DESTROY(c) ((void)0)
#define MW_COND_WAIT(c, l) SleepConditionVariableCS((c), (l), INFINITE)
#define MW_COND_SIGNAL(c) WakeConditionVariable(c)
#define MW_COND_BROADCAST(c) WakeAllConditionVariable(c)
static DWORD WINAPI mw_worker_entry(LPVOID arg);
static int mw_thread_start(MwThread *thread) {
  *thread = CreateThread(NULL, 0, mw_worker_entry, NULL, 0, NULL);
  return *thread ? 0 : -1;
}
static void mw_thread_join(MwThread thread) {
  WaitForSingleObject(thread, INFINITE);
  CloseHandle(thread);
}
#elif defined(MOONBOW_PLUGINS_PORTABLE)
#include <pthread.h>
typedef pthread_mutex_t MwLock;
typedef pthread_cond_t MwCond;
typedef pthread_t MwThread;
#define MW_LOCK_INIT(l) pthread_mutex_init((l), NULL)
#define MW_LOCK_DESTROY(l) pthread_mutex_destroy(l)
#define MW_LOCK(l) pthread_mutex_lock(l)
#define MW_UNLOCK(l) pthread_mutex_unlock(l)
#define MW_COND_INIT(c) pthread_cond_init((c), NULL)
#define MW_COND_DESTROY(c) pthread_cond_destroy(c)
#define MW_COND_WAIT(c, l) pthread_cond_wait((c), (l))
#define MW_COND_SIGNAL(c) pthread_cond_signal(c)
#define MW_COND_BROADCAST(c) pthread_cond_broadcast(c)
static void *mw_worker_entry(void *arg);
static int mw_thread_start(MwThread *thread) {
  return pthread_create(thread, NULL, mw_worker_entry, NULL) == 0 ? 0 : -1;
}
static void mw_thread_join(MwThread thread) { pthread_join(thread, NULL); }
#else
#error "windows_plugins.h.inc 只在 _WIN32 或 MOONBOW_PLUGINS_PORTABLE 下编译"
#endif

typedef void (*MwLogSink)(int32_t level, const char *message, void *data);

typedef struct MwHandler {
  struct MwHandler *next;
  char *channel;
  int32_t kind;
  MoonbowRequestHandler handler;
  void *user_data;
} MwHandler;

typedef struct MwRequest {
  struct MwRequest *next;
  int64_t id;
  int32_t kind;
  int32_t state;  // 0 活跃，2 已取消
  const char *channel;  // 指向 handler->channel，宿主生命周期内有效
} MwRequest;

typedef struct MwTask {
  struct MwTask *next;
  int64_t request_id;
  MoonbowRequestHandler handler;
  void *user_data;
  char *action;
  uint8_t *payload;
  int32_t length;
} MwTask;

typedef struct MwDelivery {
  struct MwDelivery *next;
  int32_t kind;
  int64_t id;
  char *name;
  char *message;
  uint8_t *payload;
  int32_t length;
} MwDelivery;

typedef struct MwHostMessage {
  struct MwHostMessage *next;
  int64_t id;
  MoonbowMessageReply reply;
  void *user_data;
} MwHostMessage;

typedef struct MwHost {
  MwLock lock;
  MwCond cond;
  int32_t primitives;
  int32_t initialized;
  int32_t enabled;
  int32_t shutting_down;
  int32_t workers_started;
  MwThread workers[MW_MAX_WORKERS];
  MwTask *task_head;
  MwTask *task_tail;
  MwHandler *handlers;
  MwRequest *pending;
  MwDelivery *delivery_head;
  MwDelivery *delivery_tail;
  MwHostMessage *messages;
  int64_t next_message_id;
  int32_t wake_queued;
  MwLogSink log_sink;
  void *log_data;
  MoonbowPluginApi api;
} MwHost;

static MwHost g_mw;

// 由 windows_plugins.c（或本地 C 测试）实现：唤醒 UI 事件循环。
void moonbow_host_wake_impl(void);

// 插件 api 里用到的宿主函数（plugin.h 给出函数指针签名）。
int32_t moonbow_plugin_register_handler(
  void *host, const char *channel, int32_t kind, MoonbowRequestHandler handler,
  void *user_data);
void moonbow_plugin_log(void *host, int32_t level, const char *message);

// 生成的注册代码（platform/windows_plugins.c 与测试提供）。
extern int32_t moonbow_generated_windows_plugins_count(void);
extern int32_t moonbow_generated_windows_plugins_register(const MoonbowPluginApi *api);

static MoonbowPluginRequest *mw_handle(int64_t id) {
  if (id <= 0) return NULL;
  return (MoonbowPluginRequest *)(uintptr_t)id;
}

static int64_t mw_handle_id(const MoonbowPluginRequest *handle) {
  if (!handle) return 0;
  return (int64_t)(uintptr_t)handle;
}

static char *mw_copy_string(const char *text) {
  if (!text) text = "";
  size_t length = strlen(text);
  char *copy = (char *)malloc(length + 1);
  if (!copy) return NULL;
  memcpy(copy, text, length + 1);
  return copy;
}

static uint8_t *mw_copy_payload(const uint8_t *data, int32_t length) {
  if (length <= 0 || !data) return NULL;
  uint8_t *copy = (uint8_t *)malloc((size_t)length);
  if (!copy) return NULL;
  memcpy(copy, data, (size_t)length);
  return copy;
}

static void mw_log(MwHost *h, int32_t level, const char *message) {
  if (!message) message = "";
  MwLogSink sink = NULL;
  void *data = NULL;
  if (h->primitives) {
    MW_LOCK(&h->lock);
    sink = h->log_sink;
    data = h->log_data;
    MW_UNLOCK(&h->lock);
  }
  if (sink) {
    sink(level, message, data);
    return;
  }
  const char *label = level >= MOONBOW_PLUGIN_LOG_ERROR ? "错误"
    : level == MOONBOW_PLUGIN_LOG_WARN ? "警告"
    : level == MOONBOW_PLUGIN_LOG_INFO ? "信息" : "调试";
  fprintf(stderr, "[Moonbow 插件 %s] %s\n", label, message);
#ifdef _WIN32
  OutputDebugStringA("[Moonbow 插件] ");
  OutputDebugStringA(message);
  OutputDebugStringA("\n");
#endif
}

static void mw_log_format(MwHost *h, int32_t level, const char *format, ...) {
  char buffer[512];
  va_list args;
  va_start(args, format);
  vsnprintf(buffer, sizeof(buffer), format, args);
  va_end(args);
  buffer[sizeof(buffer) - 1] = '\0';
  mw_log(h, level, buffer);
}

// 调用者持有 h->lock。返回 1 表示需要唤醒主线程。
static int32_t mw_enqueue_delivery_locked(
  MwHost *h, int32_t kind, int64_t id, const char *name, const char *message,
  const uint8_t *payload, int32_t length) {
  MwDelivery *delivery = (MwDelivery *)calloc(1, sizeof(MwDelivery));
  if (!delivery) return 0;
  delivery->kind = kind;
  delivery->id = id;
  delivery->name = mw_copy_string(name);
  delivery->message = mw_copy_string(message);
  if (length > 0 && payload) {
    delivery->payload = mw_copy_payload(payload, length);
    if (!delivery->payload) {
      free(delivery->name);
      free(delivery->message);
      free(delivery);
      return 0;
    }
    delivery->length = length;
  }
  if (!delivery->name || !delivery->message) {
    free(delivery->name);
    free(delivery->message);
    free(delivery->payload);
    free(delivery);
    return 0;
  }
  if (h->delivery_tail) h->delivery_tail->next = delivery;
  else h->delivery_head = delivery;
  h->delivery_tail = delivery;
  if (!h->wake_queued) {
    h->wake_queued = 1;
    return 1;
  }
  return 0;
}

static MwRequest *mw_find_request_locked(MwHost *h, int64_t id) {
  if (id <= 0) return NULL;
  for (MwRequest *request = h->pending; request; request = request->next) {
    if (request->id == id) return request;
  }
  return NULL;
}

static void mw_remove_and_free_request_locked(MwHost *h, MwRequest *request) {
  MwRequest **link = &h->pending;
  while (*link) {
    if (*link == request) {
      *link = request->next;
      break;
    }
    link = &(*link)->next;
  }
  free(request);
}

static void mw_remove_tasks_for_locked(MwHost *h, int64_t id) {
  MwTask **link = &h->task_head;
  MwTask *prev_tail = NULL;
  while (*link) {
    MwTask *current = *link;
    if (current->request_id == id) {
      *link = current->next;
      free(current->action);
      free(current->payload);
      free(current);
      continue;
    }
    prev_tail = current;
    link = &current->next;
  }
  h->task_tail = prev_tail;
}

static void mw_drop_deliveries_for_locked(MwHost *h, int64_t id) {
  MwDelivery **link = &h->delivery_head;
  MwDelivery *prev_tail = NULL;
  while (*link) {
    MwDelivery *current = *link;
    if (current->id == id && current->kind != 4) {
      *link = current->next;
      free(current->name);
      free(current->message);
      free(current->payload);
      free(current);
      continue;
    }
    prev_tail = current;
    link = &current->next;
  }
  h->delivery_tail = prev_tail;
}

static void mw_cancel_locked(MwHost *h, int64_t id) {
  MwRequest *request = mw_find_request_locked(h, id);
  if (request) {
    request->state = 2;
    mw_remove_and_free_request_locked(h, request);
  }
  // 未执行的任务也移除；已取消 id 不会再跑处理器。
  mw_remove_tasks_for_locked(h, id);
  // 丢弃已经排队的迟到回复/事件。
  mw_drop_deliveries_for_locked(h, id);
}

static void mw_worker_body(void) {
  MwHost *h = &g_mw;
  for (;;) {
    MW_LOCK(&h->lock);
    while (!h->task_head && !h->shutting_down) MW_COND_WAIT(&h->cond, &h->lock);
    if (h->shutting_down && !h->task_head) {
      MW_UNLOCK(&h->lock);
      break;
    }
    MwTask *task = h->task_head;
    h->task_head = task->next;
    if (!h->task_head) h->task_tail = NULL;
    int32_t skip = h->shutting_down || mw_find_request_locked(h, task->request_id) == NULL;
    MW_UNLOCK(&h->lock);
    if (!skip) {
      task->handler(mw_handle(task->request_id), task->action ? task->action : "",
                    task->payload, task->length, task->user_data);
    }
    free(task->action);
    free(task->payload);
    free(task);
  }
}

#ifdef _WIN32
static DWORD WINAPI mw_worker_entry(LPVOID arg) {
  (void)arg;
  mw_worker_body();
  return 0;
}
#elif defined(MOONBOW_PLUGINS_PORTABLE)
static void *mw_worker_entry(void *arg) {
  (void)arg;
  mw_worker_body();
  return NULL;
}
#endif

// ── 宿主生命周期 ──

int32_t moonbow_host_init(void) {
  MwHost *h = &g_mw;
  if (!h->primitives) {
    MW_LOCK_INIT(&h->lock);
    MW_COND_INIT(&h->cond);
    h->primitives = 1;
  }
  MW_LOCK(&h->lock);
  if (h->initialized) {
    int32_t enabled = h->enabled;
    MW_UNLOCK(&h->lock);
    return enabled;
  }
  h->initialized = 1;
  h->enabled = 0;
  h->shutting_down = 0;
  h->workers_started = 0;
  h->task_head = h->task_tail = NULL;
  h->handlers = NULL;
  h->pending = NULL;
  h->delivery_head = h->delivery_tail = NULL;
  h->messages = NULL;
  h->next_message_id = MW_HOST_MESSAGE_BASE;
  h->wake_queued = 0;
  MW_UNLOCK(&h->lock);

  int32_t plugin_count = moonbow_generated_windows_plugins_count();
  if (plugin_count <= 0) {
    // 没有 Windows 插件：宿主不启用，@channel 保持 unavailable。
    return 0;
  }

  MoonbowPluginApi *api = &h->api;
  memset(api, 0, sizeof(*api));
  api->abi_version = MOONBOW_PLUGIN_ABI_VERSION;
  api->host = h;
  api->register_handler = moonbow_plugin_register_handler;
  api->log = moonbow_plugin_log;
  moonbow_generated_windows_plugins_register(api);

  int32_t started = 0;
  for (int32_t i = 0; i < MOONBOW_PLUGIN_WORKER_COUNT && i < MW_MAX_WORKERS; ++i) {
    if (mw_thread_start(&h->workers[i]) == 0) started += 1;
  }
  MW_LOCK(&h->lock);
  h->workers_started = started;
  if (started <= 0) {
    h->enabled = 0;
    MW_UNLOCK(&h->lock);
    mw_log(h, MOONBOW_PLUGIN_LOG_ERROR, "无法创建工作线程，Windows 插件宿主未启用");
    return 0;
  }
  h->enabled = 1;
  MW_UNLOCK(&h->lock);
  return 1;
}

void moonbow_host_shutdown(void) {
  MwHost *h = &g_mw;
  if (!h->primitives) return;
  MW_LOCK(&h->lock);
  if (!h->initialized) {
    MW_UNLOCK(&h->lock);
    return;
  }
  h->shutting_down = 1;
  h->enabled = 0;
  // 全部挂起请求标为取消并立即失效；插件线程用句柄查询时得到“已取消”。
  while (h->pending) {
    MwRequest *request = h->pending;
    h->pending = request->next;
    free(request);
  }
  // 清掉未开始的任务。
  while (h->task_head) {
    MwTask *task = h->task_head;
    h->task_head = task->next;
    free(task->action);
    free(task->payload);
    free(task);
  }
  h->task_tail = NULL;
  // 清空交付队列。
  while (h->delivery_head) {
    MwDelivery *delivery = h->delivery_head;
    h->delivery_head = delivery->next;
    free(delivery->name);
    free(delivery->message);
    free(delivery->payload);
    free(delivery);
  }
  h->delivery_tail = NULL;
  h->wake_queued = 0;
  int32_t workers = h->workers_started;
  h->workers_started = 0;
  MW_COND_BROADCAST(&h->cond);
  MW_UNLOCK(&h->lock);
  for (int32_t i = 0; i < workers; ++i) mw_thread_join(h->workers[i]);
  MW_LOCK(&h->lock);
  while (h->handlers) {
    MwHandler *handler = h->handlers;
    h->handlers = handler->next;
    free(handler->channel);
    free(handler);
  }
  while (h->messages) {
    MwHostMessage *message = h->messages;
    h->messages = message->next;
    free(message);
  }
  h->initialized = 0;
  h->shutting_down = 0;
  MW_UNLOCK(&h->lock);
}

// ── 插件 API ──

int32_t moonbow_plugin_register_handler(
  void *host, const char *channel, int32_t kind, MoonbowRequestHandler handler,
  void *user_data) {
  MwHost *h = &g_mw;
  if (host != h || !channel || !channel[0] || kind < 0 || kind > 2 || !handler)
    return MOONBOW_PLUGIN_ERR_ARGUMENT;
  MW_LOCK(&h->lock);
  if (h->shutting_down || !h->initialized) {
    MW_UNLOCK(&h->lock);
    return MOONBOW_PLUGIN_ERR_UNAVAILABLE;
  }
  for (MwHandler *current = h->handlers; current; current = current->next) {
    if (current->kind == kind && strcmp(current->channel, channel) == 0) {
      MW_UNLOCK(&h->lock);
      mw_log_format(h, MOONBOW_PLUGIN_LOG_ERROR,
                    "重复注册通道处理器：%s（kind=%d）", channel, (int)kind);
      return MOONBOW_PLUGIN_ERR_DUPLICATE;
    }
  }
  MwHandler *entry = (MwHandler *)calloc(1, sizeof(MwHandler));
  if (!entry) {
    MW_UNLOCK(&h->lock);
    return MOONBOW_PLUGIN_ERR_OUT_OF_MEMORY;
  }
  entry->channel = mw_copy_string(channel);
  if (!entry->channel) {
    free(entry);
    MW_UNLOCK(&h->lock);
    return MOONBOW_PLUGIN_ERR_OUT_OF_MEMORY;
  }
  entry->kind = kind;
  entry->handler = handler;
  entry->user_data = user_data;
  entry->next = h->handlers;
  h->handlers = entry;
  MW_UNLOCK(&h->lock);
  return MOONBOW_PLUGIN_OK;
}

void moonbow_plugin_log(void *host, int32_t level, const char *message) {
  (void)host;
  mw_log(&g_mw, level, message);
}

int32_t moonbow_plugin_request_kind(const MoonbowPluginRequest *handle) {
  MwHost *h = &g_mw;
  if (!h->primitives) return -1;
  MW_LOCK(&h->lock);
  MwRequest *request = mw_find_request_locked(h, mw_handle_id(handle));
  int32_t kind = request ? request->kind : -1;
  MW_UNLOCK(&h->lock);
  return kind;
}

const char *moonbow_plugin_request_channel(const MoonbowPluginRequest *handle) {
  MwHost *h = &g_mw;
  if (!h->primitives) return "";
  MW_LOCK(&h->lock);
  MwRequest *request = mw_find_request_locked(h, mw_handle_id(handle));
  const char *channel = request && request->channel ? request->channel : "";
  MW_UNLOCK(&h->lock);
  return channel;
}

int32_t moonbow_plugin_is_cancelled(MoonbowPluginRequest *handle) {
  MwHost *h = &g_mw;
  if (!h->primitives) return 1;
  MW_LOCK(&h->lock);
  MwRequest *request = mw_find_request_locked(h, mw_handle_id(handle));
  int32_t cancelled = !request || request->state == 2 || h->shutting_down;
  MW_UNLOCK(&h->lock);
  return cancelled;
}

static void mw_emit(
  MoonbowPluginRequest *handle, int32_t delivery_kind, const uint8_t *data,
  int32_t length, const char *code, const char *message, int32_t terminal) {
  MwHost *h = &g_mw;
  if (!h->primitives) return;
  int32_t wake = 0;
  MW_LOCK(&h->lock);
  MwRequest *request = mw_find_request_locked(h, mw_handle_id(handle));
  if (!request || h->shutting_down || request->state != 0) {
    MW_UNLOCK(&h->lock);
    return;
  }
  if (length < 0) length = 0;
  if (delivery_kind == 0 || delivery_kind == 2) {
    wake = mw_enqueue_delivery_locked(h, delivery_kind, request->id, "", "", data, length);
  } else if (delivery_kind == 1) {
    wake = mw_enqueue_delivery_locked(
      h, 1, request->id, code ? code : "", message ? message : "", NULL, 0);
  } else if (delivery_kind == 3) {
    wake = mw_enqueue_delivery_locked(h, 3, request->id, "", "", NULL, 0);
  }
  if (terminal) mw_remove_and_free_request_locked(h, request);
  MW_UNLOCK(&h->lock);
  if (wake) moonbow_host_wake_impl();
}

void moonbow_plugin_reply_ok(MoonbowPluginRequest *handle, const uint8_t *data, int32_t length) {
  int32_t kind = moonbow_plugin_request_kind(handle);
  if (kind == 2) mw_emit(handle, 2, data, length, NULL, NULL, 0);
  else if (kind >= 0) mw_emit(handle, 0, data, length, NULL, NULL, 1);
}

void moonbow_plugin_reply_error(
  MoonbowPluginRequest *handle, const char *code, const char *message) {
  mw_emit(handle, 1, NULL, 0, code, message, 1);
}

void moonbow_plugin_reply_event(
  MoonbowPluginRequest *handle, const uint8_t *data, int32_t length) {
  if (moonbow_plugin_request_kind(handle) != 2) return;
  mw_emit(handle, 2, data, length, NULL, NULL, 0);
}

void moonbow_plugin_reply_end(MoonbowPluginRequest *handle) {
  if (moonbow_plugin_request_kind(handle) != 2) return;
  mw_emit(handle, 3, NULL, 0, NULL, NULL, 1);
}

int64_t moonbow_plugin_send_message(
  void *host, const char *channel, const uint8_t *data, int32_t length,
  MoonbowMessageReply reply, void *user_data) {
  MwHost *h = &g_mw;
  if (host != h || !channel || !channel[0] || length < 0 || (length > 0 && !data))
    return MOONBOW_PLUGIN_ERR_ARGUMENT;
  MW_LOCK(&h->lock);
  if (!h->initialized || !h->enabled || h->shutting_down) {
    MW_UNLOCK(&h->lock);
    return MOONBOW_PLUGIN_ERR_UNAVAILABLE;
  }
  MwHostMessage *message = (MwHostMessage *)calloc(1, sizeof(MwHostMessage));
  if (!message) {
    MW_UNLOCK(&h->lock);
    return MOONBOW_PLUGIN_ERR_OUT_OF_MEMORY;
  }
  message->id = h->next_message_id++;
  message->reply = reply;
  message->user_data = user_data;
  message->next = h->messages;
  h->messages = message;
  int32_t wake = mw_enqueue_delivery_locked(h, 4, message->id, channel, "", data, length);
  int64_t id = message->id;
  MW_UNLOCK(&h->lock);
  if (wake) moonbow_host_wake_impl();
  return id;
}

// ── MoonBit 与测试用的宿主入口 ──

// 发送（UTF-8 版本）。kind: 0/1/2 请求，3 取消，4/5 回复宿主发起的消息。
// 返回 1 表示宿主接受（包括没有处理器时排入 not_implemented 错误），0 表示宿主未启用。
int32_t moonbow_host_send(
  int32_t kind, int64_t id, const char *name, const char *action, const uint8_t *data,
  int32_t length) {
  MwHost *h = &g_mw;
  if (!h->primitives) return 0;
  MW_LOCK(&h->lock);
  int32_t ready = h->initialized && h->enabled && !h->shutting_down;
  MW_UNLOCK(&h->lock);
  if (!ready) return 0;
  if (length < 0) length = 0;
  if (length > 0 && !data) return 0;
  char *name_copy = mw_copy_string(name);
  char *action_copy = mw_copy_string(action);
  uint8_t *data_copy = mw_copy_payload(data, length);
  if (!name_copy || !action_copy || (length > 0 && !data_copy)) {
    free(name_copy);
    free(action_copy);
    free(data_copy);
    return 0;
  }

  if (kind == 3) {
    MW_LOCK(&h->lock);
    if (h->initialized && h->enabled && !h->shutting_down) mw_cancel_locked(h, id);
    MW_UNLOCK(&h->lock);
    free(name_copy);
    free(action_copy);
    free(data_copy);
    return 1;
  }

  if (kind == 4 || kind == 5) {
    // MoonBit 对宿主发起消息的回复。kind4: 成功，payload=data；kind5: 失败，name=code，action=message。
    MwHostMessage *found = NULL;
    MoonbowMessageReply callback = NULL;
    void *user_data = NULL;
    MW_LOCK(&h->lock);
    MwHostMessage **link = &h->messages;
    while (*link) {
      if ((*link)->id == id) {
        found = *link;
        *link = found->next;
        callback = found->reply;
        user_data = found->user_data;
        break;
      }
      link = &(*link)->next;
    }
    MW_UNLOCK(&h->lock);
    if (!found) {
      free(name_copy);
      free(action_copy);
      free(data_copy);
      return 0;
    }
    if (callback) {
      if (kind == 4) callback(user_data, 1, data_copy, length, NULL, NULL);
      else callback(user_data, 0, NULL, 0, name_copy, action_copy);
    }
    free(found);
    free(name_copy);
    free(action_copy);
    free(data_copy);
    return 1;
  }

  if (kind < 0 || kind > 2) {
    free(name_copy);
    free(action_copy);
    free(data_copy);
    return 0;
  }

  int32_t wake = 0;
  MW_LOCK(&h->lock);
  if (!h->initialized || !h->enabled || h->shutting_down) {
    MW_UNLOCK(&h->lock);
    free(name_copy);
    free(action_copy);
    free(data_copy);
    return 0;
  }
  MwHandler *handler = NULL;
  for (MwHandler *current = h->handlers; current; current = current->next) {
    if (current->kind == kind && strcmp(current->channel, name_copy) == 0) {
      handler = current;
      break;
    }
  }
  if (!handler) {
    wake = mw_enqueue_delivery_locked(h, 1, id, "not_implemented", name_copy, NULL, 0);
    MW_UNLOCK(&h->lock);
    if (wake) moonbow_host_wake_impl();
    free(name_copy);
    free(action_copy);
    free(data_copy);
    return 1;
  }
  MwRequest *request = (MwRequest *)calloc(1, sizeof(MwRequest));
  MwTask *task = (MwTask *)calloc(1, sizeof(MwTask));
  if (!request || !task) {
    free(request);
    free(task);
    MW_UNLOCK(&h->lock);
    free(name_copy);
    free(action_copy);
    free(data_copy);
    return 0;
  }
  request->id = id;
  request->kind = kind;
  request->state = 0;
  request->channel = handler->channel;
  request->next = h->pending;
  h->pending = request;

  task->request_id = id;
  task->handler = handler->handler;
  task->user_data = handler->user_data;
  task->action = action_copy;  // 所有权移交给任务
  task->payload = data_copy;
  task->length = length;
  action_copy = NULL;
  data_copy = NULL;
  if (h->task_tail) h->task_tail->next = task;
  else h->task_head = task;
  h->task_tail = task;
  MW_COND_SIGNAL(&h->cond);
  MW_UNLOCK(&h->lock);
  free(name_copy);
  return 1;
}

// 主线程取一条交付记录。返回 1 表示 *out 是 malloc 分配的记录（调用者 free），0 表示队列空。
// 记录格式（小端）：kind i32 | id i64 | name_len i32 | message_len i32 | payload_len i32 |
//                  name UTF-8 | message UTF-8 | payload
int32_t moonbow_host_next_record(uint8_t **out, int32_t *out_length) {
  if (!out || !out_length) return 0;
  *out = NULL;
  *out_length = 0;
  MwHost *h = &g_mw;
  if (!h->primitives) return 0;
  MW_LOCK(&h->lock);
  MwDelivery *delivery = h->delivery_head;
  if (!delivery) {
    h->wake_queued = 0;
    MW_UNLOCK(&h->lock);
    return 0;
  }
  h->delivery_head = delivery->next;
  if (!h->delivery_head) {
    h->delivery_tail = NULL;
    h->wake_queued = 0;
  }
  MW_UNLOCK(&h->lock);

  int32_t name_len = (int32_t)strlen(delivery->name);
  int32_t message_len = (int32_t)strlen(delivery->message);
  int32_t payload_len = delivery->length > 0 ? delivery->length : 0;
  int64_t total = 24LL + name_len + message_len + payload_len;
  if (total < 0 || total > 0x7FFFFFFFLL) {
    free(delivery->name);
    free(delivery->message);
    free(delivery->payload);
    free(delivery);
    return 0;
  }
  uint8_t *record = (uint8_t *)malloc((size_t)total);
  if (!record) {
    free(delivery->name);
    free(delivery->message);
    free(delivery->payload);
    free(delivery);
    return 0;
  }
  uint32_t kind = (uint32_t)delivery->kind;
  uint64_t id = (uint64_t)delivery->id;
  for (int i = 0; i < 4; ++i) record[i] = (uint8_t)(kind >> (i * 8));
  for (int i = 0; i < 8; ++i) record[4 + i] = (uint8_t)(id >> (i * 8));
  record[12] = (uint8_t)(name_len);
  record[13] = (uint8_t)(name_len >> 8);
  record[14] = (uint8_t)(name_len >> 16);
  record[15] = (uint8_t)(name_len >> 24);
  record[16] = (uint8_t)(message_len);
  record[17] = (uint8_t)(message_len >> 8);
  record[18] = (uint8_t)(message_len >> 16);
  record[19] = (uint8_t)(message_len >> 24);
  record[20] = (uint8_t)(payload_len);
  record[21] = (uint8_t)(payload_len >> 8);
  record[22] = (uint8_t)(payload_len >> 16);
  record[23] = (uint8_t)(payload_len >> 24);
  int32_t at = 24;
  if (name_len > 0) {
    memcpy(record + at, delivery->name, (size_t)name_len);
    at += name_len;
  }
  if (message_len > 0) {
    memcpy(record + at, delivery->message, (size_t)message_len);
    at += message_len;
  }
  if (payload_len > 0) memcpy(record + at, delivery->payload, (size_t)payload_len);
  free(delivery->name);
  free(delivery->message);
  free(delivery->payload);
  free(delivery);
  *out = record;
  *out_length = (int32_t)total;
  return 1;
}

// 测试/诊断：当前挂起请求数、交付队列长度。
int32_t moonbow_host_pending_count(void) {
  MwHost *h = &g_mw;
  if (!h->primitives) return 0;
  MW_LOCK(&h->lock);
  int32_t count = 0;
  for (MwRequest *r = h->pending; r; r = r->next) count += 1;
  MW_UNLOCK(&h->lock);
  return count;
}

int32_t moonbow_host_delivery_count(void) {
  MwHost *h = &g_mw;
  if (!h->primitives) return 0;
  MW_LOCK(&h->lock);
  int32_t count = 0;
  for (MwDelivery *d = h->delivery_head; d; d = d->next) count += 1;
  MW_UNLOCK(&h->lock);
  return count;
}

void moonbow_host_set_log_sink(MwLogSink sink, void *data) {
  MwHost *h = &g_mw;
  if (!h->primitives) {
    MW_LOCK_INIT(&h->lock);
    MW_COND_INIT(&h->cond);
    h->primitives = 1;
  }
  MW_LOCK(&h->lock);
  h->log_sink = sink;
  h->log_data = data;
  MW_UNLOCK(&h->lock);
}

#endif  // MOONBOW_WINDOWS_PLUGINS_H_INC

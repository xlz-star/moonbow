// Moonbow Windows 示例插件：异步应答、错误、取消、事件、宿主主动消息与退出清理。
// 入口函数名写在 moonbow-plugin.json 的 windows.plugin；C 源由 mb 用 MSVC 编译并链接。
#include <moonbow/plugin.h>
#include <moonbow/channel_codec.h>

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#include <windows.h>
#else
#include <pthread.h>
#include <unistd.h>
#endif

static const MoonbowPluginApi *g_api;

typedef struct EchoTask {
  MoonbowPluginRequest *request;
  int32_t mode;  // 0 echo, 1 fail, 2 slow(可取消), 3 late(取消后仍提交，宿主丢弃), 4 post
  uint8_t *data;
  int32_t length;
} EchoTask;

static void sleep_ms(int32_t ms) {
#ifdef _WIN32
  Sleep((DWORD)ms);
#else
  usleep((useconds_t)ms * 1000);
#endif
}

static uint8_t *copy_payload(const uint8_t *data, int32_t length) {
  if (length <= 0 || !data) return NULL;
  uint8_t *copy = (uint8_t *)malloc((size_t)length);
  if (copy) memcpy(copy, data, (size_t)length);
  return copy;
}

static void echo_reply_callback(
  void *user_data, int32_t ok, const uint8_t *data, int32_t length, const char *code,
  const char *message) {
  (void)user_data;
  if (g_api) {
    if (ok) {
      g_api->log(g_api->host, MOONBOW_PLUGIN_LOG_INFO, "MoonBit 回复了宿主消息");
    } else {
      char buffer[256];
      snprintf(buffer, sizeof(buffer), "MoonBit 拒绝宿主消息：%s (%s)", code ? code : "",
               message ? message : "");
      g_api->log(g_api->host, MOONBOW_PLUGIN_LOG_WARN, buffer);
    }
  }
  (void)data;
  (void)length;
}

// 等待 ms 毫秒；每 10ms 检查一次取消，被取消返回 1。
static int32_t sleep_or_cancel(MoonbowPluginRequest *request, int32_t ms) {
  for (int32_t waited = 0; waited < ms; waited += 10) {
    if (moonbow_plugin_is_cancelled(request)) return 1;
    sleep_ms(ms - waited < 10 ? ms - waited : 10);
  }
  return moonbow_plugin_is_cancelled(request);
}

static void echo_task_run(EchoTask *task) {
  MoonbowPluginRequest *request = task->request;
  switch (task->mode) {
    case 0:
      sleep_or_cancel(request, 10);
      moonbow_plugin_reply_ok(request, task->data, task->length);
      break;
    case 1:
      moonbow_plugin_reply_error(request, "EXAMPLE-FAILED", "示例错误");
      break;
    case 2:
      if (sleep_or_cancel(request, 1000)) break;
      moonbow_plugin_reply_ok(request, task->data, task->length);
      break;
    case 3:
      // 故意不检查取消：框架必须丢弃取消后到达的回复。
      sleep_ms(100);
      moonbow_plugin_reply_ok(request, task->data, task->length);
      break;
    case 4: {
      char channel[] = "moonbow.example/moonbit";
      int64_t id = moonbow_plugin_send_message(
        g_api->host, channel, task->data, task->length, echo_reply_callback, NULL);
      if (id > 0) {
        moonbow_plugin_reply_ok(request, task->data, task->length);
      } else {
        moonbow_plugin_reply_error(request, "MESSAGE-UNAVAILABLE", "无法发送宿主消息");
      }
      break;
    }
    default:
      moonbow_plugin_reply_error(request, "not_implemented", "未知动作");
      break;
  }
  free(task->data);
  free(task);
}

#ifdef _WIN32
static DWORD WINAPI echo_thread_entry(LPVOID arg) {
  echo_task_run((EchoTask *)arg);
  return 0;
}

static int32_t start_task(EchoTask *task) {
  HANDLE thread = CreateThread(NULL, 0, echo_thread_entry, task, 0, NULL);
  if (!thread) return -1;
  CloseHandle(thread);
  return 0;
}
#else
static void *echo_thread_entry(void *arg) {
  echo_task_run((EchoTask *)arg);
  return NULL;
}

static int32_t start_task(EchoTask *task) {
  pthread_t thread;
  if (pthread_create(&thread, NULL, echo_thread_entry, task) != 0) return -1;
  pthread_detach(thread);
  return 0;
}
#endif

static void start_or_fail(
  MoonbowPluginRequest *request, EchoTask *task, const uint8_t *data, int32_t length) {
  if (start_task(task) != 0) {
    free(task->data);
    free(task);
    moonbow_plugin_reply_error(request, "THREAD-FAILED", "无法创建线程");
    return;
  }
  (void)data;
  (void)length;
}

static int32_t mode_for_action(const char *action) {
  if (!action || !action[0] || strcmp(action, "echo") == 0) return 0;
  if (strcmp(action, "fail") == 0) return 1;
  if (strcmp(action, "slow") == 0) return 2;
  if (strcmp(action, "late") == 0) return 3;
  if (strcmp(action, "post") == 0) return 4;
  return -1;
}

static void echo_handler(
  MoonbowPluginRequest *request, const char *action, const uint8_t *data, int32_t length,
  void *user_data) {
  (void)user_data;
  if (moonbow_plugin_request_kind(request) != MOONBOW_PLUGIN_KIND_METHOD) {
    moonbow_plugin_reply_error(request, "invalid_message", "通道类型不符");
    return;
  }
  int32_t mode = mode_for_action(action);
  if (mode < 0) {
    moonbow_plugin_reply_error(request, "EXAMPLE-UNKNOWN", "未知动作");
    return;
  }
  EchoTask *task = (EchoTask *)calloc(1, sizeof(EchoTask));
  if (!task) {
    moonbow_plugin_reply_error(request, "OUT-OF-MEMORY", "内存不足");
    return;
  }
  task->request = request;
  task->mode = mode;
  task->data = copy_payload(data, length);
  task->length = length > 0 ? length : 0;
  if (task->length > 0 && !task->data) {
    free(task);
    moonbow_plugin_reply_error(request, "OUT-OF-MEMORY", "内存不足");
    return;
  }
  start_or_fail(request, task, data, length);
}

static void message_handler(
  MoonbowPluginRequest *request, const char *action, const uint8_t *data, int32_t length,
  void *user_data) {
  (void)action;
  (void)user_data;
  if (moonbow_plugin_request_kind(request) != MOONBOW_PLUGIN_KIND_BINARY) {
    moonbow_plugin_reply_error(request, "invalid_message", "通道类型不符");
    return;
  }
  EchoTask *task = (EchoTask *)calloc(1, sizeof(EchoTask));
  if (!task) {
    moonbow_plugin_reply_error(request, "OUT-OF-MEMORY", "内存不足");
    return;
  }
  task->request = request;
  task->mode = 0;
  task->data = copy_payload(data, length);
  task->length = length > 0 ? length : 0;
  if (task->length > 0 && !task->data) {
    free(task);
    moonbow_plugin_reply_error(request, "OUT-OF-MEMORY", "内存不足");
    return;
  }
  start_or_fail(request, task, data, length);
}

typedef struct StreamTask {
  MoonbowPluginRequest *request;
  int32_t fail;
} StreamTask;

static void encode_string(const char *text, uint8_t **out, int32_t *out_length) {
  MoonbowValue value;
  memset(&value, 0, sizeof(value));
  moonbow_value_set_string(&value, text, (int32_t)strlen(text));
  if (moonbow_codec_encode(&value, out, out_length) != 0) {
    *out = NULL;
    *out_length = 0;
  }
  moonbow_codec_free(&value);
}

static void stream_task_run(StreamTask *task) {
  MoonbowPluginRequest *request = task->request;
  if (task->fail) {
    uint8_t *encoded = NULL;
    int32_t length = 0;
    encode_string("start", &encoded, &length);
    moonbow_plugin_reply_event(request, encoded, length);
    moonbow_codec_free_bytes(encoded);
    sleep_ms(10);
    moonbow_plugin_reply_error(request, "STREAM-FAILED", "流失败");
    free(task);
    return;
  }
  for (int32_t i = 0; i < 3; ++i) {
    if (sleep_or_cancel(request, 15)) {
      free(task);
      return;
    }
    char text[32];
    snprintf(text, sizeof(text), "event-%d", (int)i);
    uint8_t *encoded = NULL;
    int32_t length = 0;
    encode_string(text, &encoded, &length);
    moonbow_plugin_reply_event(request, encoded, length);
    moonbow_codec_free_bytes(encoded);
  }
  if (sleep_or_cancel(request, 15)) {
    free(task);
    return;
  }
  moonbow_plugin_reply_end(request);
  free(task);
}

#ifdef _WIN32
static DWORD WINAPI stream_thread_entry(LPVOID arg) {
  stream_task_run((StreamTask *)arg);
  return 0;
}

static int32_t start_stream_task(StreamTask *task) {
  HANDLE thread = CreateThread(NULL, 0, stream_thread_entry, task, 0, NULL);
  if (!thread) return -1;
  CloseHandle(thread);
  return 0;
}
#else
static void *stream_thread_entry(void *arg) {
  stream_task_run((StreamTask *)arg);
  return NULL;
}

static int32_t start_stream_task(StreamTask *task) {
  pthread_t thread;
  if (pthread_create(&thread, NULL, stream_thread_entry, task) != 0) return -1;
  pthread_detach(thread);
  return 0;
}
#endif

static void stream_handler(
  MoonbowPluginRequest *request, const char *action, const uint8_t *data, int32_t length,
  void *user_data) {
  (void)action;
  (void)data;
  (void)length;
  int32_t fail = user_data != NULL ? 1 : 0;
  if (moonbow_plugin_request_kind(request) != MOONBOW_PLUGIN_KIND_STREAM) {
    moonbow_plugin_reply_error(request, "invalid_message", "通道类型不符");
    return;
  }
  StreamTask *task = (StreamTask *)calloc(1, sizeof(StreamTask));
  if (!task) {
    moonbow_plugin_reply_error(request, "OUT-OF-MEMORY", "内存不足");
    return;
  }
  task->request = request;
  task->fail = fail;
  if (start_stream_task(task) != 0) {
    free(task);
    moonbow_plugin_reply_error(request, "THREAD-FAILED", "无法创建线程");
  }
}

int32_t moonbow_windows_example_plugin_register(const MoonbowPluginApi *api) {
  if (!api || api->abi_version != MOONBOW_PLUGIN_ABI_VERSION) return -1;
  g_api = api;
  int32_t rc = 0;
  rc |= api->register_handler(
    api->host, "moonbow.example/echo", MOONBOW_PLUGIN_KIND_METHOD, echo_handler, NULL);
  rc |= api->register_handler(
    api->host, "moonbow.example/message", MOONBOW_PLUGIN_KIND_BINARY, message_handler, NULL);
  rc |= api->register_handler(
    api->host, "moonbow.example/stream", MOONBOW_PLUGIN_KIND_STREAM, stream_handler, NULL);
  rc |= api->register_handler(
    api->host, "moonbow.example/stream_error", MOONBOW_PLUGIN_KIND_STREAM, stream_handler,
    (void *)1);
  return rc == 0 ? 0 : -1;
}

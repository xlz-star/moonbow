// Windows 插件宿主核心的跨平台自动测试：macOS 用 MOONBOW_PLUGINS_PORTABLE + pthread，
// Windows CI 用 Win32 路径编译同一份文件。验证队列、工作线程、取消/迟到丢弃、并发、
// 流事件、宿主→MoonBit 消息、失败隔离、重复注册与退出清理。
#include <moonbow/plugin.h>
#include <moonbow/channel_codec.h>

#define MOONBOW_PLUGINS_PORTABLE 1
#include "../../../platform/windows_plugins.h.inc"

#include <stdio.h>
#include <string.h>

#ifdef _WIN32
#include <windows.h>
#else
#include <pthread.h>
#include <unistd.h>
#endif

static int failures = 0;
#define CHECK(cond) do { \
  if (!(cond)) { \
    fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond); \
    failures += 1; \
  } \
} while (0)

static void test_sleep_ms(int32_t ms) {
#ifdef _WIN32
  Sleep((DWORD)ms);
#else
  usleep((useconds_t)ms * 1000);
#endif
}

static volatile long g_wake_count = 0;
static volatile int g_plugin_count = 0;
static volatile int g_duplicate_error = 0;
static volatile long g_active_handlers = 0;
static volatile long g_max_handlers = 0;

void moonbow_host_wake_impl(void) {
#ifdef _WIN32
  InterlockedIncrement(&g_wake_count);
#else
  __sync_fetch_and_add(&g_wake_count, 1);
#endif
}

// ── 日志捕获 ──

static char g_logs[16384];
static size_t g_log_length = 0;

static void log_sink(int32_t level, const char *message, void *data) {
  (void)data;
  int written = snprintf(
    g_logs + g_log_length, sizeof(g_logs) - g_log_length, "[%d] %s\n", (int)level,
    message ? message : "");
  if (written > 0) {
    size_t used = (size_t)written;
    if (used >= sizeof(g_logs) - g_log_length) used = sizeof(g_logs) - g_log_length - 1;
    g_log_length += used;
  }
}

static int logs_contain(const char *text) { return strstr(g_logs, text) != NULL; }

// ── 测试插件入口 ──

extern int32_t moonbow_windows_example_plugin_register(const MoonbowPluginApi *api);

static int32_t failing_entry(const MoonbowPluginApi *api) {
  api->log(api->host, MOONBOW_PLUGIN_LOG_ERROR, "故意失败的入口");
  return -7;
}

static void duplicate_channel_handler(
  MoonbowPluginRequest *request, const char *action, const uint8_t *data, int32_t length,
  void *user_data) {
  (void)action;
  (void)user_data;
  moonbow_plugin_reply_ok(request, data, length);
}

static long atomic_add(volatile long *value, long delta) {
#ifdef _WIN32
  return InterlockedExchangeAdd(value, delta) + delta;
#else
  return __sync_add_and_fetch(value, delta);
#endif
}

static void concurrency_handler(
  MoonbowPluginRequest *request, const char *action, const uint8_t *data, int32_t length,
  void *user_data) {
  (void)action;
  (void)user_data;
  long active = atomic_add(&g_active_handlers, 1);
  long seen = g_max_handlers;
#ifdef _WIN32
  while (active > seen && InterlockedCompareExchange(&g_max_handlers, active, seen) != seen) {
    seen = g_max_handlers;
  }
  Sleep(40);
#else
  while (active > seen && !__sync_bool_compare_and_swap(&g_max_handlers, seen, active)) {
    seen = g_max_handlers;
  }
  usleep(40 * 1000);
#endif
  atomic_add(&g_active_handlers, -1);
  moonbow_plugin_reply_ok(request, data, length);
}

static int32_t duplicate_entry(const MoonbowPluginApi *api) {
  int32_t rc = api->register_handler(
    api->host, "moonbow.example/echo", MOONBOW_PLUGIN_KIND_METHOD, duplicate_channel_handler,
    NULL);
  g_duplicate_error = rc;
  if (rc == MOONBOW_PLUGIN_OK) return -99;  // 重复注册本应失败
  int32_t rc2 = api->register_handler(
    api->host, "test/dup", MOONBOW_PLUGIN_KIND_METHOD, duplicate_channel_handler, NULL);
  if (rc2 != MOONBOW_PLUGIN_OK) return rc2;
  return api->register_handler(
    api->host, "test/concurrency", MOONBOW_PLUGIN_KIND_METHOD, concurrency_handler, NULL);
}

int32_t moonbow_generated_windows_plugins_count(void) { return g_plugin_count; }

int32_t moonbow_generated_windows_plugins_register(const MoonbowPluginApi *api) {
  // 与生成代码一致：每个插件拿到独立的静态 api 副本，指针在宿主生命周期内稳定。
  static MoonbowPluginApi apis[3];
  int32_t ok = 0;
  apis[0] = *api;
  apis[0].plugin_id = "test/fail";
  if (failing_entry(&apis[0]) != 0) {
    api->log(api->host, MOONBOW_PLUGIN_LOG_ERROR, "插件 test/fail 注册失败");
  } else {
    ok += 1;
  }
  apis[1] = *api;
  apis[1].plugin_id = "examples/windows_plugin_echo";
  if (moonbow_windows_example_plugin_register(&apis[1]) != 0) {
    api->log(api->host, MOONBOW_PLUGIN_LOG_ERROR, "插件 examples/windows_plugin_echo 注册失败");
  } else {
    ok += 1;
  }
  apis[2] = *api;
  apis[2].plugin_id = "test/duplicate";
  if (duplicate_entry(&apis[2]) != 0) {
    api->log(api->host, MOONBOW_PLUGIN_LOG_ERROR, "插件 test/duplicate 注册失败");
  } else {
    ok += 1;
  }
  return ok;
}

// ── 交付记录解析 ──

typedef struct Record {
  int32_t kind;
  int64_t id;
  char *name;
  char *message;
  uint8_t *payload;
  int32_t length;
} Record;

static uint32_t read_u32(const uint8_t *p) {
  return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) |
    ((uint32_t)p[3] << 24);
}

static uint64_t read_u64(const uint8_t *p) {
  uint64_t value = 0;
  for (int i = 0; i < 8; ++i) value |= ((uint64_t)p[4 + i]) << (i * 8);
  return value;
}

static int pop_record(Record *record) {
  memset(record, 0, sizeof(*record));
  uint8_t *raw = NULL;
  int32_t length = 0;
  if (!moonbow_host_next_record(&raw, &length)) return 0;
  if (length < 24) {
    free(raw);
    return 0;
  }
  record->kind = (int32_t)read_u32(raw);
  record->id = (int64_t)read_u64(raw);
  int32_t name_len = (int32_t)read_u32(raw + 12);
  int32_t message_len = (int32_t)read_u32(raw + 16);
  int32_t payload_len = (int32_t)read_u32(raw + 20);
  if (name_len < 0 || message_len < 0 || payload_len < 0 ||
      24LL + name_len + message_len + payload_len != length) {
    free(raw);
    return 0;
  }
  int32_t at = 24;
  record->name = (char *)malloc((size_t)name_len + 1);
  record->message = (char *)malloc((size_t)message_len + 1);
  if (record->name && record->message) {
    memcpy(record->name, raw + at, (size_t)name_len);
    record->name[name_len] = '\0';
    at += name_len;
    memcpy(record->message, raw + at, (size_t)message_len);
    record->message[message_len] = '\0';
    at += message_len;
    if (payload_len > 0) {
      record->payload = (uint8_t *)malloc((size_t)payload_len);
      if (record->payload) memcpy(record->payload, raw + at, (size_t)payload_len);
    }
    record->length = payload_len;
  }
  free(raw);
  return record->name && record->message && (payload_len == 0 || record->payload);
}

static void free_record(Record *record) {
  free(record->name);
  free(record->message);
  free(record->payload);
  memset(record, 0, sizeof(*record));
}

static int wait_record(Record *record, int timeout_ms) {
  for (int waited = 0; waited <= timeout_ms; ++waited) {
    if (pop_record(record)) return 1;
    test_sleep_ms(1);
  }
  return 0;
}

static int wait_no_record_for(int64_t id, int duration_ms) {
  int still_other = 0;
  for (int waited = 0; waited <= duration_ms; ++waited) {
    Record record;
    while (pop_record(&record)) {
      if (record.id == id) {
        fprintf(stderr, "unexpected delivery for cancelled id %lld (kind %d)\n",
                (long long)id, (int)record.kind);
        free_record(&record);
        return 0;
      }
      free_record(&record);
      still_other += 1;
    }
    test_sleep_ms(1);
  }
  (void)still_other;
  return 1;
}

static int expect_payload(Record *record, const char *expected) {
  size_t length = strlen(expected);
  return record->length == (int32_t)length &&
    (length == 0 || memcmp(record->payload, expected, length) == 0);
}

// ── 测试用例 ──

static void test_disabled_without_plugins(void) {
  g_plugin_count = 0;
  CHECK(moonbow_host_init() == 0);
  CHECK(moonbow_host_send(
          1, 1, "moonbow.example/echo", "echo", (const uint8_t *)"x", 1) == 0);
  Record record;
  CHECK(!pop_record(&record));
  moonbow_host_shutdown();
}

static void test_registration_isolation_and_duplicate(void) {
  g_plugin_count = 3;
  g_duplicate_error = 0;
  CHECK(moonbow_host_init() == 1);
  CHECK(g_duplicate_error == MOONBOW_PLUGIN_ERR_DUPLICATE);
  CHECK(logs_contain("故意失败的入口"));
  CHECK(logs_contain("插件 test/fail 注册失败"));
  CHECK(logs_contain("重复注册通道处理器：moonbow.example/echo"));
  // 重复插件里另一个独立通道仍然注册成功。
  CHECK(moonbow_host_send(
          1, 90, "test/dup", "x", (const uint8_t *)"dup", 3) == 1);
  Record record;
  CHECK(wait_record(&record, 500));
  CHECK(record.kind == 0 && record.id == 90 && expect_payload(&record, "dup"));
  free_record(&record);
}

static void test_echo_error_and_missing_handler(void) {
  // 异步应答：不阻塞发送调用，10ms 后到达。
  CHECK(moonbow_host_send(
          1, 1, "moonbow.example/echo", "echo", (const uint8_t *)"hello", 5) == 1);
  Record record;
  CHECK(!pop_record(&record));  // 尚未完成，UI 线程不被阻塞
  CHECK(wait_record(&record, 1000));
  CHECK(record.kind == 0 && record.id == 1 && expect_payload(&record, "hello"));
  free_record(&record);

  // 插件返回错误。
  CHECK(moonbow_host_send(
          1, 2, "moonbow.example/echo", "fail", (const uint8_t *)"x", 1) == 1);
  CHECK(wait_record(&record, 1000));
  CHECK(record.kind == 1 && record.id == 2 && strcmp(record.name, "EXAMPLE-FAILED") == 0);
  CHECK(strcmp(record.message, "示例错误") == 0);
  free_record(&record);

  // 未知动作。
  CHECK(moonbow_host_send(
          1, 3, "moonbow.example/echo", "unknown", (const uint8_t *)"x", 1) == 1);
  CHECK(wait_record(&record, 1000));
  CHECK(record.kind == 1 && record.id == 3 && strcmp(record.name, "EXAMPLE-UNKNOWN") == 0);
  free_record(&record);

  // 未注册通道返回 not_implemented（不是 unavailable）。
  CHECK(moonbow_host_send(
          1, 4, "missing/channel", "x", (const uint8_t *)"x", 1) == 1);
  CHECK(wait_record(&record, 1000));
  CHECK(record.kind == 1 && record.id == 4 && strcmp(record.name, "not_implemented") == 0);
  CHECK(strcmp(record.message, "missing/channel") == 0);
  free_record(&record);

  // MessageChannel（binary kind 0）也走工作线程。
  CHECK(moonbow_host_send(
          0, 5, "moonbow.example/message", "", (const uint8_t *)"\x00\x01\x02", 3) == 1);
  CHECK(wait_record(&record, 1000));
  CHECK(record.kind == 0 && record.id == 5 && record.length == 3 &&
        record.payload[0] == 0 && record.payload[1] == 1 && record.payload[2] == 2);
  free_record(&record);
}

static int decode_string(const uint8_t *data, int32_t length, const char **out) {
  static char buffer[64];
  MoonbowValue value;
  memset(&value, 0, sizeof(value));
  if (moonbow_codec_decode(data, length, &value, NULL) != 0) return 0;
  int ok = value.kind == MOONBOW_VALUE_STRING && value.as.string.length < (int32_t)sizeof(buffer);
  if (ok) {
    memcpy(buffer, value.as.string.data, (size_t)value.as.string.length);
    buffer[value.as.string.length] = '\0';
    if (out) *out = buffer;
  }
  moonbow_codec_free(&value);
  return ok;
}

static void test_stream_events_and_error(void) {
  CHECK(moonbow_host_send(
          2, 6, "moonbow.example/stream", "", (const uint8_t *)"\x00", 1) == 1);
  Record record;
  const char *expected[3] = { "event-0", "event-1", "event-2" };
  for (int i = 0; i < 3; ++i) {
    CHECK(wait_record(&record, 1000));
    CHECK(record.kind == 2 && record.id == 6);
    const char *text = NULL;
    CHECK(decode_string(record.payload, record.length, &text));
    if (text) CHECK(strcmp(text, expected[i]) == 0);
    free_record(&record);
  }
  CHECK(wait_record(&record, 1000));
  CHECK(record.kind == 3 && record.id == 6);
  free_record(&record);
  CHECK(moonbow_host_pending_count() == 0);

  CHECK(moonbow_host_send(
          2, 7, "moonbow.example/stream_error", "", (const uint8_t *)"\x00", 1) == 1);
  CHECK(wait_record(&record, 1000));
  CHECK(record.kind == 2 && record.id == 7);
  const char *text = NULL;
  CHECK(decode_string(record.payload, record.length, &text));
  if (text) CHECK(strcmp(text, "start") == 0);
  free_record(&record);
  CHECK(wait_record(&record, 1000));
  CHECK(record.kind == 1 && record.id == 7 && strcmp(record.name, "STREAM-FAILED") == 0);
  free_record(&record);
  CHECK(moonbow_host_pending_count() == 0);
}

static void test_cancel_and_late_replies(void) {
  // 迟到回复：插件线程 100ms 后仍提交，宿主必须丢弃。
  CHECK(moonbow_host_send(
          1, 800, "moonbow.example/echo", "late", (const uint8_t *)"x", 1) == 1);
  test_sleep_ms(10);
  CHECK(moonbow_host_send(3, 800, "", "", NULL, 0) == 1);
  CHECK(moonbow_host_pending_count() == 0);
  CHECK(wait_no_record_for(800, 150));

  // 轮询取消的慢请求。
  CHECK(moonbow_host_send(
          1, 801, "moonbow.example/echo", "slow", (const uint8_t *)"x", 1) == 1);
  test_sleep_ms(10);
  CHECK(moonbow_host_send(3, 801, "", "", NULL, 0) == 1);
  CHECK(wait_no_record_for(801, 80));

  // 流取消：已排队和后续事件都不再交付。
  CHECK(moonbow_host_send(
          2, 802, "moonbow.example/stream", "", (const uint8_t *)"\x00", 1) == 1);
  test_sleep_ms(20);
  CHECK(moonbow_host_send(3, 802, "", "", NULL, 0) == 1);
  CHECK(wait_no_record_for(802, 90));
  CHECK(moonbow_host_pending_count() == 0);
}

static void test_concurrency(void) {
  enum { COUNT = 32 };
  for (int i = 0; i < COUNT; ++i) {
    char payload[16];
    snprintf(payload, sizeof(payload), "req-%d", i);
    CHECK(moonbow_host_send(
            1, 1000 + i, "moonbow.example/echo", "echo",
            (const uint8_t *)payload, (int32_t)strlen(payload)) == 1);
  }
  int seen[COUNT];
  memset(seen, 0, sizeof(seen));
  int received = 0;
  for (int waited = 0; waited < 3000 && received < COUNT; ++waited) {
    Record record;
    while (pop_record(&record)) {
      if (record.kind == 0 && record.id >= 1000 && record.id < 1000 + COUNT) {
        int index = (int)(record.id - 1000);
        char payload[16];
        snprintf(payload, sizeof(payload), "req-%d", index);
        CHECK(!seen[index]);
        CHECK(expect_payload(&record, payload));
        seen[index] = 1;
        received += 1;
      } else {
        fprintf(stderr, "unexpected concurrent delivery kind=%d id=%lld\n", (int)record.kind,
                (long long)record.id);
        failures += 1;
      }
      free_record(&record);
    }
    if (received >= COUNT) break;
    test_sleep_ms(1);
  }
  CHECK(received == COUNT);
  CHECK(moonbow_host_pending_count() == 0);
}

static void test_host_to_moonbit_message(void) {
  // 插件方法动作 "post"：先给 MoonBit 的 MessageChannel 处理器发消息，再回复自身请求。
  CHECK(moonbow_host_send(
          1, 200, "moonbow.example/echo", "post", (const uint8_t *)"ping", 4) == 1);
  int got_regular = 0;
  int got_message = 0;
  for (int waited = 0; waited < 1000 && !(got_regular && got_message); ++waited) {
    Record record;
    while (pop_record(&record)) {
      if (record.id == 200) {
        CHECK(record.kind == 0 && expect_payload(&record, "ping"));
        free_record(&record);
        got_regular = 1;
        continue;
      }
      if (record.kind == 4 && strcmp(record.name, "moonbow.example/moonbit") == 0) {
        CHECK(record.id >= 0x4000000000000000LL);
        CHECK(expect_payload(&record, "ping"));
        free_record(&record);
        got_message = 1;
        continue;
      }
      free_record(&record);
    }
    if (!(got_regular && got_message)) test_sleep_ms(1);
  }
  CHECK(got_regular && got_message);

  // 重新发一条并取得宿主消息 id，模拟 MoonBit 的 MessageChannel 处理器成功回复。
  for (int attempt = 0; attempt < 2; ++attempt) {
    CHECK(moonbow_host_send(
            1, 201 + attempt, "moonbow.example/echo", "post", (const uint8_t *)"ping", 4) == 1);
    int64_t message_id = 0;
    int got_self = 0;
    for (int waited = 0; waited < 1000 && (message_id == 0 || !got_self); ++waited) {
      Record record;
      while (pop_record(&record)) {
        if (record.kind == 4) message_id = record.id;
        else if (record.id == 201 + attempt) got_self = 1;
        free_record(&record);
      }
      if (message_id == 0 || !got_self) test_sleep_ms(1);
    }
    CHECK(message_id != 0 && got_self);
    if (attempt == 0) {
      CHECK(moonbow_host_send(4, message_id, "", "", (const uint8_t *)"pong", 4) == 1);
      CHECK(logs_contain("MoonBit 回复了宿主消息"));
    } else {
      CHECK(moonbow_host_send(5, message_id, "DENIED", "拒绝", NULL, 0) == 1);
      CHECK(logs_contain("MoonBit 拒绝宿主消息：DENIED (拒绝)"));
    }
  }
}

static void test_worker_pool_concurrency(void) {
  g_max_handlers = 0;
  enum { COUNT = 8 };
  for (int i = 0; i < COUNT; ++i) {
    char payload[16];
    snprintf(payload, sizeof(payload), "c-%d", i);
    CHECK(moonbow_host_send(
            1, 1200 + i, "test/concurrency", "block", (const uint8_t *)payload,
            (int32_t)strlen(payload)) == 1);
  }
  int seen[COUNT];
  memset(seen, 0, sizeof(seen));
  int received = 0;
  for (int waited = 0; waited < 3000 && received < COUNT; ++waited) {
    Record record;
    while (pop_record(&record)) {
      if (record.kind == 0 && record.id >= 1200 && record.id < 1200 + COUNT) {
        int index = (int)(record.id - 1200);
        char payload[16];
        snprintf(payload, sizeof(payload), "c-%d", index);
        CHECK(!seen[index]);
        CHECK(expect_payload(&record, payload));
        seen[index] = 1;
        received += 1;
      } else {
        failures += 1;
      }
      free_record(&record);
    }
    if (received >= COUNT) break;
    test_sleep_ms(1);
  }
  CHECK(received == COUNT);
  CHECK(g_max_handlers >= 4);
  CHECK(g_max_handlers <= MOONBOW_PLUGIN_WORKER_COUNT);
  CHECK(moonbow_host_pending_count() == 0);
}

static void test_shutdown_cleanup(void) {
  // 退出时还有挂起的流请求：shutdown 必须取消并清空，不留下回调或任务。
  CHECK(moonbow_host_send(
          2, 300, "moonbow.example/stream", "", (const uint8_t *)"\x00", 1) == 1);
  test_sleep_ms(5);
  CHECK(moonbow_host_pending_count() >= 1);
  moonbow_host_shutdown();
  CHECK(moonbow_host_pending_count() == 0);
  CHECK(moonbow_host_delivery_count() == 0);
  CHECK(moonbow_host_send(
          1, 301, "moonbow.example/echo", "echo", (const uint8_t *)"x", 1) == 0);
  Record record;
  CHECK(!pop_record(&record));
  // 等示例插件自己的后台线程观察到取消后退出，再允许测试进程结束。
  test_sleep_ms(120);

  // 重新初始化（没有插件时不启用）。
  g_plugin_count = 0;
  CHECK(moonbow_host_init() == 0);
  CHECK(moonbow_host_send(
          1, 302, "moonbow.example/echo", "echo", (const uint8_t *)"x", 1) == 0);
  moonbow_host_shutdown();
  CHECK(g_wake_count > 0);
}

int main(void) {
  moonbow_host_set_log_sink(log_sink, NULL);
  test_disabled_without_plugins();
  test_registration_isolation_and_duplicate();
  test_echo_error_and_missing_handler();
  test_stream_events_and_error();
  test_cancel_and_late_replies();
  test_concurrency();
  test_worker_pool_concurrency();
  test_host_to_moonbit_message();
  test_shutdown_cleanup();
  if (failures) {
    fprintf(stderr, "windows_plugins_test: %d failure(s)\n", failures);
    return 1;
  }
  printf("windows_plugins_test: ok\n");
  return 0;
}

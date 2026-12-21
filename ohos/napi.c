#ifdef __OHOS__
#include <napi/native_api.h>
#include <native_window/external_window.h>
#include <pthread.h>
#include <string.h>
#include "moonbit.h"
#include "../background/background.h"

int gpui_moon_main(int argc, char **argv);
typedef double (*Frame)(uint64_t, uint32_t, uint32_t, float, int32_t);
typedef int32_t (*Event)(int32_t, float, float, float, float);
typedef void (*Edit)(moonbit_string_t, int32_t, int32_t, int32_t, int32_t);
typedef int32_t (*Key)(moonbit_string_t, int32_t);
typedef void (*Deliver)(int32_t, int64_t, moonbit_string_t, moonbit_string_t, moonbit_bytes_t);
static Frame frame;
static Event event;
static Edit edit;
static Key key;
static Deliver deliver;
static uint32_t background;
static OHNativeWindow *window;
static napi_env ui;
static napi_ref wake, receive, sync_editor, clipboard_read, clipboard_write;

// 只有这里会从工作线程进入。队列容量 1，帧调度时一次取走所有完成的工作。
static pthread_mutex_t wake_lock = PTHREAD_MUTEX_INITIALIZER;
static napi_threadsafe_function signal_ui;
static void wake_main(void) {
  pthread_mutex_lock(&wake_lock);
  if (signal_ui) napi_call_threadsafe_function(signal_ui, NULL, napi_tsfn_nonblocking);
  pthread_mutex_unlock(&wake_lock);
}

static uint32_t channel(float v) {
  return v <= 0 ? 0 : v >= 1 ? 255 : (uint32_t)(v * 255 + 0.5f);
}

void gpui_ohos_run(Frame draw, Event input, Edit text, Key press, Deliver reply,
                   float r, float g, float b, float a) {
  frame = draw;
  event = input;
  edit = text;
  key = press;
  deliver = reply;
  background = (channel(a) << 24) | (channel(r) << 16) | (channel(g) << 8) | channel(b);
}

static napi_value fail(napi_env env, const char *reason) {
  napi_throw_error(env, NULL, reason);
  return NULL;
}

static bool args(napi_env env, napi_callback_info info, size_t count, napi_value *out) {
  size_t n = count;
  if (ui != env || napi_get_cb_info(env, info, &n, out, NULL, NULL) != napi_ok || n != count) {
    fail(env, "Invalid GPUI host call or thread");
    return false;
  }
  return true;
}

static napi_value number(double n) {
  napi_value value;
  napi_create_double(ui, n, &value);
  return value;
}

static double numeric(napi_value v) {
  double n = 0;
  napi_get_value_double(ui, v, &n);
  return n;
}

// N-API 与 MoonBit 都按 UTF-16 码元计数。显式传入长度以保留内嵌零。
static napi_value string(moonbit_string_t text) {
  napi_value value;
  napi_create_string_utf16(ui, text, Moonbit_array_length(text), &value);
  return value;
}

static moonbit_string_t to_moon(napi_value value) {
  size_t n = 0;
  if (!value || napi_get_value_string_utf16(ui, value, NULL, 0, &n) != napi_ok || !n)
    return moonbit_empty_int16_array;
  // moonbit_make_string_raw 为结尾的零额外留有一个码元。
  moonbit_string_t result = moonbit_make_string_raw((int32_t)n);
  napi_get_value_string_utf16(ui, value, result, n + 1, &n);
  return result;
}

static napi_value call(napi_ref ref, size_t n, napi_value *values) {
  napi_value fn, receiver, result;
  napi_get_reference_value(ui, ref, &fn);
  napi_get_undefined(ui, &receiver);
  return napi_call_function(ui, receiver, fn, n, values, &result) == napi_ok ? result : NULL;
}

static void disconnect(void) {
  if (!window) return;
  // 同步销毁 EGLSurface，再释放从 surface id 取得的窗口引用。
  event(2, 0, 0, 0, 0);
  OH_NativeWindow_DestroyNativeWindow(window);
  window = NULL;
  napi_delete_reference(ui, sync_editor);
  napi_delete_reference(ui, clipboard_read);
  napi_delete_reference(ui, clipboard_write);
}

static void cleanup(void *data) {
  (void)data;
  gpui_bg_set_waker(NULL);
  pthread_mutex_lock(&wake_lock);
  napi_threadsafe_function signal = signal_ui;
  signal_ui = NULL;
  pthread_mutex_unlock(&wake_lock);
  if (signal) napi_release_threadsafe_function(signal, napi_tsfn_abort);
  disconnect();
  napi_delete_reference(ui, receive);
  napi_delete_reference(ui, wake);
  ui = NULL;
}

static napi_value start(napi_env env, napi_callback_info info) {
  if (ui) return ui == env ? number(background) : fail(env, "GPUI already has a UI thread");
  size_t n = 2;
  napi_value argv[2], label;
  napi_threadsafe_function signal;
  napi_create_string_utf8(env, "gpui.wake", NAPI_AUTO_LENGTH, &label);
  if (napi_get_cb_info(env, info, &n, argv, NULL, NULL) != napi_ok || n != 2 ||
      napi_create_threadsafe_function(env, argv[0], NULL, label, 1, 1, NULL, NULL, NULL,
                                      NULL, &signal) != napi_ok)
    return fail(env, "Cannot register the GPUI frame callback");
  ui = env;
  napi_create_reference(env, argv[0], 1, &wake);
  napi_create_reference(env, argv[1], 1, &receive);
  napi_add_env_cleanup_hook(env, cleanup, NULL);
  pthread_mutex_lock(&wake_lock);
  signal_ui = signal;
  pthread_mutex_unlock(&wake_lock);
  gpui_bg_set_waker(wake_main);
  // 重建页面只更新窗口和编辑器，不重复启动 MoonBit 或创建第二棵实体树。
  if (!frame) {
    static char name[] = "gpui";
    static char *arguments[] = {name, NULL};
    if (gpui_moon_main(1, arguments) != 0 || !frame)
      return fail(env, "MoonBit main did not start GPUI");
  }
  return number(background);
}

static napi_value attach(napi_env env, napi_callback_info info) {
  napi_value a[4];
  if (!args(env, info, 4, a)) return NULL;
  uint64_t id;
  bool exact;
  if (window || napi_get_value_bigint_uint64(env, a[0], &id, &exact) != napi_ok || !exact ||
      OH_NativeWindow_CreateNativeWindowFromSurfaceId(id, &window) != 0 || !window)
    return fail(env, "Cannot acquire GPUI NativeWindow");
  napi_create_reference(env, a[1], 1, &sync_editor);
  napi_create_reference(env, a[2], 1, &clipboard_read);
  napi_create_reference(env, a[3], 1, &clipboard_write);
  return NULL;
}

static napi_value detach(napi_env env, napi_callback_info info) {
  (void)info;
  if (env == ui) disconnect();
  return NULL;
}

static napi_value draw(napi_env env, napi_callback_info info) {
  napi_value a[4];
  if (!args(env, info, 4, a)) return NULL;
  if (!window) return fail(env, "Missing GPUI surface");
  return number(frame((uintptr_t)window, numeric(a[0]), numeric(a[1]), numeric(a[2]), numeric(a[3])));
}

static napi_value input(napi_env env, napi_callback_info info) {
  napi_value a[5];
  if (!args(env, info, 5, a)) return NULL;
  bool handled = event(numeric(a[0]), numeric(a[1]), numeric(a[2]), numeric(a[3]), numeric(a[4]));
  napi_value result;
  napi_get_boolean(env, handled, &result);
  return result;
}

static napi_value text_edit(napi_env env, napi_callback_info info) {
  napi_value a[5];
  if (!args(env, info, 5, a)) return NULL;
  if (window) {
    edit(to_moon(a[0]), numeric(a[1]), numeric(a[2]), numeric(a[3]), numeric(a[4]));
    call(wake, 0, NULL);
  }
  return NULL;
}

static napi_value key_press(napi_env env, napi_callback_info info) {
  napi_value a[2], value;
  if (!args(env, info, 2, a)) return NULL;
  bool handled = window && key(to_moon(a[0]), numeric(a[1]));
  if (window) call(wake, 0, NULL);
  napi_get_boolean(env, handled, &value);
  return value;
}

void gpui_mobile_sync_editor(int32_t focus, moonbit_string_t text, int32_t changed,
                             int32_t start, int32_t end, int32_t reset, int32_t options,
                             float x, float y, float height) {
  napi_value content, flag;
  if (changed) content = string(text);
  else napi_get_null(ui, &content);
  napi_get_boolean(ui, reset, &flag);
  napi_value a[] = {number(focus), content, number(start), number(end), flag,
                    number(x), number(y), number(height), number(options)};
  call(sync_editor, 9, a);
}

moonbit_string_t gpui_mobile_clipboard_text(void) {
  return window ? to_moon(call(clipboard_read, 0, NULL)) : moonbit_empty_int16_array;
}

void gpui_mobile_set_clipboard_text(moonbit_string_t text) {
  if (!window) return;
  napi_value value = string(text);
  call(clipboard_write, 1, &value);
}

// 消息可能在 ArkTS 的下一轮事件循环处理，不能借用 MoonBit 的 Bytes。
int32_t gpui_mobile_send(int32_t kind, int64_t id, moonbit_string_t name,
                         moonbit_string_t method, moonbit_bytes_t bytes) {
  if (!ui) return 0;
  size_t len = Moonbit_array_length(bytes);
  napi_value token, array, view;
  void *data;
  if (napi_create_bigint_int64(ui, id, &token) != napi_ok ||
      napi_create_arraybuffer(ui, len, &data, &array) != napi_ok ||
      napi_create_typedarray(ui, napi_uint8_array, len, array, 0, &view) != napi_ok) return 0;
  if (len) memcpy(data, bytes, len);
  napi_value a[] = {number(kind), token, string(name), string(method), view};
  return call(receive, 5, a) != NULL;
}

static napi_value delivery(napi_env env, napi_callback_info info) {
  napi_value a[5];
  if (!args(env, info, 5, a)) return NULL;
  int64_t id;
  bool exact;
  size_t len;
  void *data;
  napi_typedarray_type type;
  if (napi_get_value_bigint_int64(env, a[1], &id, &exact) != napi_ok || !exact ||
      napi_get_typedarray_info(env, a[4], &type, &len, &data, NULL, NULL) != napi_ok ||
      type != napi_uint8_array || len > INT32_MAX)
    return fail(env, "Invalid GPUI message");
  moonbit_bytes_t bytes = len ? moonbit_make_bytes_raw((int32_t)len) : moonbit_empty_int8_array;
  if (len) memcpy(bytes, data, len);
  deliver(numeric(a[0]), id, to_moon(a[2]), to_moon(a[3]), bytes);
  call(wake, 0, NULL);
  return NULL;
}

static napi_value init(napi_env env, napi_value exports) {
  const napi_property_descriptor methods[] = {
    {.utf8name = "start", .method = start}, {.utf8name = "attach", .method = attach},
    {.utf8name = "detach", .method = detach}, {.utf8name = "frame", .method = draw},
    {.utf8name = "event", .method = input}, {.utf8name = "edit", .method = text_edit},
    {.utf8name = "key", .method = key_press}, {.utf8name = "deliver", .method = delivery}
  };
  napi_define_properties(env, exports, sizeof(methods) / sizeof(methods[0]), methods);
  return exports;
}
NAPI_MODULE(gpui, init)
#endif

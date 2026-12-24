#ifdef __OHOS__
#include <hilog/log.h>
#include <napi/native_api.h>
#include <native_window/external_window.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include "moonbit.h"
#include "../background/background.h"
#include <ace/xcomponent/native_interface_xcomponent.h>
#include "accessibility.h"
#include "../include/moonbow/ohos.h"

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
typedef int32_t (*Pointer)(int32_t, int32_t, float, float, double, int32_t);
typedef moonbit_string_t (*HitTest)(float, float);
typedef void (*EmbedEvent)(moonbit_string_t, int32_t, moonbit_string_t);
typedef void (*EmbedReset)(void);
typedef void (*AccessActive)(int32_t);
typedef void (*Locale)(moonbit_string_t);
typedef void (*TextScale)(float);
typedef void (*InsetsChanged)(float, float, float, float, float);
static Pointer pointer_hook;
static HitTest hit_test_hook;
static EmbedEvent embed_event_hook;
static EmbedReset embed_reset_hook;
static AccessActive access_active_hook;
static Locale locale_hook;
static TextScale text_scale_hook;
static InsetsChanged insets_hook;
static bool edge_to_edge;
static int32_t status_icons, navigation_icons;
typedef void (*Lifecycle)(int32_t);
typedef void (*TextEvent)(moonbit_string_t);
typedef moonbit_string_t (*SavedState)(void);
static Lifecycle lifecycle_hook;
static TextEvent open_link_hook, restore_hook;
static SavedState saved_state_hook;
static bool host_current;  // ArkTS 宿主会报告应用级事件，不是旧版本
static uint32_t background;
static OHNativeWindow *window;
static napi_env ui;
static napi_ref wake, receive, sync_editor, clipboard_read, clipboard_write, clipboard_has;
static napi_ref sync_views, before_access_action, surface_events, background_changed;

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

static uint32_t pack(float r, float g, float b, float a) {
  return (channel(a) << 24) | (channel(r) << 16) | (channel(g) << 8) | channel(b);
}

void gpui_ohos_run(Frame draw, Event input, Edit text, Key press, Deliver reply,
                   float r, float g, float b, float a) {
  frame = draw;
  event = input;
  edit = text;
  key = press;
  deliver = reply;
  background = pack(r, g, b, a);
}

static void wake_main(void);
static void run_before_access_action(void);

// 原生视图、触点、读屏、系统语言、系统字体大小的入口，和 `gpui_ohos_run` 分开登记。
void gpui_ohos_hooks(Pointer point, HitTest hit, EmbedEvent embed, EmbedReset reset,
                     AccessActive active, GpuiAccessAction act, Locale locale, TextScale text_scale) {
  pointer_hook = point;
  hit_test_hook = hit;
  embed_event_hook = embed;
  embed_reset_hook = reset;
  access_active_hook = active;
  locale_hook = locale;
  text_scale_hook = text_scale;
  gpui_ohos_a11y_setup(wake_main, run_before_access_action, act);
}

// 应用级事件：生命周期、链接、状态恢复，见 internal/mobile/app_events.mbt。旧的 ArkTS 宿主不调用它们。
void gpui_mobile_bind_app_events(Lifecycle lifecycle, TextEvent open_link, SavedState saved_state,
                                 TextEvent restore) {
  lifecycle_hook = lifecycle;
  open_link_hook = open_link;
  saved_state_hook = saved_state;
  restore_hook = restore;
}

// 画布要不要铺满屏幕，以及安全区和键盘尺寸的入口，见 internal/mobile/insets.mbt。
void gpui_mobile_bind_insets(int32_t edge, InsetsChanged insets) {
  edge_to_edge = edge != 0;
  insets_hook = insets;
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
  napi_delete_reference(ui, clipboard_has);
  gpui_ohos_a11y_release();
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
  if (sync_views) napi_delete_reference(ui, sync_views);
  if (before_access_action) napi_delete_reference(ui, before_access_action);
  if (surface_events) napi_delete_reference(ui, surface_events);
  if (background_changed) napi_delete_reference(ui, background_changed);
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

// 应用的 resourceManager，assets 包用它读 rawfile。宿主在 `start` 之前交来，MoonBit 的 main 里
// 就能读；页面重建时换成新的。
static napi_env resources_env;
static napi_ref resources_ref;

bool moonbow_ohos_resources(napi_env *env, napi_value *manager) {
  *env = resources_env;
  return resources_ref && napi_get_reference_value(resources_env, resources_ref, manager) == napi_ok && *manager;
}

static void release_resources(void *data) {
  (void)data;
  napi_delete_reference(resources_env, resources_ref);
  resources_env = NULL;
  resources_ref = NULL;
}

static napi_value resources(napi_env env, napi_callback_info info) {
  size_t n = 1;
  napi_value manager;
  napi_ref ref;
  if (resources_env && resources_env != env) return fail(env, "GPUI already has a UI thread");
  if (napi_get_cb_info(env, info, &n, &manager, NULL, NULL) != napi_ok || n != 1 ||
      napi_create_reference(env, manager, 1, &ref) != napi_ok)
    return fail(env, "Invalid GPUI resource manager");
  if (resources_ref) napi_delete_reference(env, resources_ref);
  else napi_add_env_cleanup_hook(env, release_resources, NULL);
  resources_env = env;
  resources_ref = ref;
  return NULL;
}

static napi_value attach(napi_env env, napi_callback_info info) {
  napi_value a[5];
  if (!args(env, info, 5, a)) return NULL;
  uint64_t id;
  bool exact;
  if (window || napi_get_value_bigint_uint64(env, a[0], &id, &exact) != napi_ok || !exact ||
      OH_NativeWindow_CreateNativeWindowFromSurfaceId(id, &window) != 0 || !window)
    return fail(env, "Cannot acquire GPUI NativeWindow");
  napi_create_reference(env, a[1], 1, &sync_editor);
  napi_create_reference(env, a[2], 1, &clipboard_read);
  napi_create_reference(env, a[3], 1, &clipboard_write);
  napi_create_reference(env, a[4], 1, &clipboard_has);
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
  if (!host_current) {
    host_current = true;
    OH_LOG_Print(LOG_APP, LOG_WARN, 0, "Moonbow",
                 "ohos/entry/src/main/ets/gpui 里的宿主文件是旧版本，应用收不到生命周期和链接，也不能恢复状态。"
                 "请用 mb build hap 重新构建，更新这些文件");
  }
  gpui_ohos_a11y_drain();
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

int32_t gpui_mobile_clipboard_has_text(void) {
  bool has = false;
  napi_value value = window ? call(clipboard_has, 0, NULL) : NULL;
  return value && napi_get_value_bool(ui, value, &has) == napi_ok && has;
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

static void run_before_access_action(void) {
  if (before_access_action) call(before_access_action, 0, NULL);
}

// 登记宿主在整个进程内保持的回调：原生视图同步、读屏动作到达前的通知、XComponent 的表面事件、
// 窗口底色变化。
static napi_value bind_host(napi_env env, napi_callback_info info) {
  napi_value a[4];
  if (!args(env, info, 4, a)) return NULL;
  if (sync_views) napi_delete_reference(env, sync_views);
  if (before_access_action) napi_delete_reference(env, before_access_action);
  if (surface_events) napi_delete_reference(env, surface_events);
  if (background_changed) napi_delete_reference(env, background_changed);
  napi_create_reference(env, a[0], 1, &sync_views);
  napi_create_reference(env, a[1], 1, &before_access_action);
  napi_create_reference(env, a[2], 1, &surface_events);
  napi_create_reference(env, a[3], 1, &background_changed);
  return NULL;
}

// XComponent 带 libraryname 时，ArkUI 不再触发 XComponentController 的表面回调，改调这里登记的
// 原生回调。它们在 UI 线程、不在 JS 调用栈里执行：开句柄作用域，把事件转给宿主的控制器。
static void surface_event(int32_t kind, OH_NativeXComponent *component, void *native_window) {
  if (!ui || !surface_events) return;
  uint64_t width = 0, height = 0;
  if (kind != 2) OH_NativeXComponent_GetXComponentSize(component, native_window, &width, &height);
  napi_handle_scope scope;
  if (napi_open_handle_scope(ui, &scope) != napi_ok) return;
  napi_value values[] = {number(kind), number((double)width), number((double)height)};
  call(surface_events, 3, values);
  napi_close_handle_scope(ui, scope);
}

static void surface_created(OH_NativeXComponent *component, void *native_window) { surface_event(0, component, native_window); }
static void surface_changed(OH_NativeXComponent *component, void *native_window) { surface_event(1, component, native_window); }
static void surface_destroyed(OH_NativeXComponent *component, void *native_window) { surface_event(2, component, native_window); }
static OH_NativeXComponent_Callback surface_callbacks = {
  .OnSurfaceCreated = surface_created, .OnSurfaceChanged = surface_changed,
  .OnSurfaceDestroyed = surface_destroyed, .DispatchTouchEvent = NULL};

// 框架在 `frame` 里同步通知宿主增删改原生视图，随同一帧生效。
void gpui_mobile_sync_platform_views(moonbit_string_t json) {
  if (!ui || !sync_views) return;
  napi_value value = string(json);
  call(sync_views, 1, &value);
}

// 框架在 `frame` 里（第一帧和 `Window::set_background` 换色之后、提交画面之前）同步通知窗口底色。
// 记下最新值，页面重建时 `start` 返回它；颜色没变不打扰 ArkTS。
void gpui_mobile_set_background(float r, float g, float b, float a) {
  uint32_t color = pack(r, g, b, a);
  if (color == background) return;
  background = color;
  if (!ui || !background_changed) return;
  napi_value value = number(color);
  call(background_changed, 1, &value);
}

// 应用指定的系统栏图标颜色（`Window::set_system_bars`）：0 跟着底色，1 浅色，2 深色。借底色的回调
// 让 ArkTS 重设系统栏，它从 `systemBars` 取这里的值，页面重建时也一样。
void gpui_mobile_set_system_bars(int32_t status, int32_t navigation) {
  status_icons = status;
  navigation_icons = navigation;
  if (!ui || !background_changed) return;
  napi_value value = number(background);
  call(background_changed, 1, &value);
}

static napi_value boolean(napi_env env, bool value) {
  napi_value result;
  napi_get_boolean(env, value, &result);
  return result;
}

static napi_value is_edge_to_edge(napi_env env, napi_callback_info info) {
  (void)info;
  return boolean(env, edge_to_edge);
}

// 状态栏的值乘 3 加导航栏的值。
static napi_value system_bars(napi_env env, napi_callback_info info) {
  (void)info;
  napi_value result;
  napi_create_int32(env, status_icons * 3 + navigation_icons, &result);
  return result;
}

static napi_value system_insets(napi_env env, napi_callback_info info) {
  napi_value a[5];
  if (!args(env, info, 5, a)) return NULL;
  if (insets_hook) {
    insets_hook((float)numeric(a[0]), (float)numeric(a[1]), (float)numeric(a[2]), (float)numeric(a[3]),
                (float)numeric(a[4]));
    call(wake, 0, NULL);
  }
  return NULL;
}

// 原始触点：返回 true 表示框架已接管这个触摸序列，宿主要取消自己的单指识别。
static napi_value touch_point(napi_env env, napi_callback_info info) {
  napi_value a[6];
  if (!args(env, info, 6, a)) return NULL;
  bool more = false;
  napi_get_value_bool(env, a[5], &more);
  return boolean(env, window && pointer_hook &&
                 pointer_hook(numeric(a[0]), numeric(a[1]), numeric(a[2]), numeric(a[3]), numeric(a[4]), more));
}

static napi_value hit_test(napi_env env, napi_callback_info info) {
  napi_value a[2];
  if (!args(env, info, 2, a)) return NULL;
  if (!window || !hit_test_hook) return string(moonbit_empty_int16_array);
  moonbit_string_t id = hit_test_hook(numeric(a[0]), numeric(a[1]));
  napi_value result = string(id);
  moonbit_decref(id);
  return result;
}

static napi_value embed_event(napi_env env, napi_callback_info info) {
  napi_value a[3];
  if (!args(env, info, 3, a)) return NULL;
  if (window && embed_event_hook) {
    embed_event_hook(to_moon(a[0]), numeric(a[1]), to_moon(a[2]));
    call(wake, 0, NULL);
  }
  return NULL;
}

static napi_value embed_reset(napi_env env, napi_callback_info info) {
  size_t n = 0;
  if (ui != env || napi_get_cb_info(env, info, &n, NULL, NULL, NULL) != napi_ok)
    return fail(env, "Invalid GPUI host call or thread");
  if (window && embed_reset_hook) {
    embed_reset_hook();
    call(wake, 0, NULL);
  }
  return NULL;
}

// 系统读屏（无障碍服务）开关。返回 provider 是否已注册，没有注册时读屏看不到画布。
static napi_value set_accessibility(napi_env env, napi_callback_info info) {
  napi_value a[1];
  if (!args(env, info, 1, a)) return NULL;
  bool active = false;
  napi_get_value_bool(env, a[0], &active);
  bool available = gpui_ohos_a11y_available();
  if (access_active_hook) {
    access_active_hook(active && available);
    call(wake, 0, NULL);
  }
  return boolean(env, available);
}

static napi_value accessibility_geometry(napi_env env, napi_callback_info info) {
  napi_value a[3];
  if (!args(env, info, 3, a)) return NULL;
  gpui_ohos_a11y_geometry(numeric(a[0]), numeric(a[1]), numeric(a[2]));
  return NULL;
}

// 系统语言偏好，标签以逗号连接。
static napi_value system_locale(napi_env env, napi_callback_info info) {
  napi_value a[1];
  if (!args(env, info, 1, a)) return NULL;
  if (locale_hook) {
    locale_hook(to_moon(a[0]));
    call(wake, 0, NULL);
  }
  return NULL;
}

// 应用目录：文件、缓存、临时，由 paths 包读取（paths/native.c）。宿主在 `start` 之前传入，
// MoonBit 的 main 里就能取到。
static char *app_directories[3];

const char *moonbow_ohos_directory(int32_t kind) { return app_directories[kind]; }

static napi_value directories(napi_env env, napi_callback_info info) {
  size_t n = 3;
  napi_value a[3];
  if (napi_get_cb_info(env, info, &n, a, NULL, NULL) != napi_ok || n != 3)
    return fail(env, "Invalid GPUI application directories");
  for (int i = 0; i < 3; i++) {
    size_t len = 0;
    if (napi_get_value_string_utf8(env, a[i], NULL, 0, &len) != napi_ok)
      return fail(env, "Invalid GPUI application directories");
    char *path = malloc(len + 1);
    if (!path) return fail(env, "Out of memory");
    napi_get_value_string_utf8(env, a[i], path, len + 1, &len);
    free(app_directories[i]);
    app_directories[i] = path;
  }
  return NULL;
}

// 系统设置里的字体大小，1 是标准大小。
static napi_value system_text_scale(napi_env env, napi_callback_info info) {
  napi_value a[1];
  if (!args(env, info, 1, a)) return NULL;
  if (text_scale_hook) {
    text_scale_hook((float)numeric(a[0]));
    call(wake, 0, NULL);
  }
  return NULL;
}

// 应用的状态：0 在前台、1 不能操作、2 在后台、3 即将结束。
static napi_value app_lifecycle(napi_env env, napi_callback_info info) {
  napi_value a[1];
  if (!args(env, info, 1, a)) return NULL;
  lifecycle_hook(numeric(a[0]));
  call(wake, 0, NULL);
  return NULL;
}

static napi_value app_open_link(napi_env env, napi_callback_info info) {
  napi_value a[1];
  if (!args(env, info, 1, a)) return NULL;
  open_link_hook(to_moon(a[0]));
  call(wake, 0, NULL);
  return NULL;
}

// `start` 之后、第一帧之前调用一次。
static napi_value restore_state(napi_env env, napi_callback_info info) {
  napi_value a[1];
  if (!args(env, info, 1, a)) return NULL;
  host_current = true;
  restore_hook(to_moon(a[0]));
  return NULL;
}

static napi_value saved_state(napi_env env, napi_callback_info info) {
  size_t n = 0;
  if (ui != env || napi_get_cb_info(env, info, &n, NULL, NULL, NULL) != napi_ok)
    return fail(env, "Invalid GPUI host call or thread");
  moonbit_string_t text = saved_state_hook();
  napi_value result = string(text);
  moonbit_decref(text);
  return result;
}

static napi_value init(napi_env env, napi_value exports) {
  const napi_property_descriptor methods[] = {
    {.utf8name = "resources", .method = resources},
    {.utf8name = "start", .method = start}, {.utf8name = "attach", .method = attach},
    {.utf8name = "detach", .method = detach}, {.utf8name = "frame", .method = draw},
    {.utf8name = "event", .method = input}, {.utf8name = "edit", .method = text_edit},
    {.utf8name = "key", .method = key_press}, {.utf8name = "deliver", .method = delivery},
    {.utf8name = "bind", .method = bind_host}, {.utf8name = "pointer", .method = touch_point},
    {.utf8name = "hitTest", .method = hit_test}, {.utf8name = "embedEvent", .method = embed_event},
    {.utf8name = "embedReset", .method = embed_reset}, {.utf8name = "accessibility", .method = set_accessibility},
    {.utf8name = "accessibilityGeometry", .method = accessibility_geometry},
    {.utf8name = "locale", .method = system_locale}, {.utf8name = "directories", .method = directories},
    {.utf8name = "textScale", .method = system_text_scale}, {.utf8name = "insets", .method = system_insets},
    {.utf8name = "edgeToEdge", .method = is_edge_to_edge}, {.utf8name = "systemBars", .method = system_bars},
    {.utf8name = "lifecycle", .method = app_lifecycle}, {.utf8name = "openLink", .method = app_open_link},
    {.utf8name = "restoreState", .method = restore_state}, {.utf8name = "savedState", .method = saved_state}
  };
  napi_define_properties(env, exports, sizeof(methods) / sizeof(methods[0]), methods);
  // ArkUI 以 libraryname 加载本模块时，exports 带着这个 XComponent 的原生对象：登记表面的原生
  // 回调（此时 XComponentController 收不到表面事件），取出无障碍 provider 并注册读屏回调。
  // 以普通 import 加载时没有这个对象，什么也不做。
  napi_value object = NULL;
  OH_NativeXComponent *component = NULL;
  ArkUI_AccessibilityProvider *provider = NULL;
  if (napi_get_named_property(env, exports, OH_NATIVE_XCOMPONENT_OBJ, &object) == napi_ok && object &&
      napi_unwrap(env, object, (void **)&component) == napi_ok && component &&
      OH_NativeXComponent_RegisterCallback(component, &surface_callbacks) == 0) {
    if (OH_NativeXComponent_GetNativeAccessibilityProvider(component, &provider) == 0 && provider)
      gpui_ohos_a11y_provide(provider);
  }
  return exports;
}
NAPI_MODULE(moonbow, init)
#endif

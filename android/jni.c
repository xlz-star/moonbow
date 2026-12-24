#if defined(__ANDROID__)
#include <android/log.h>
#include <android/looper.h>
#include <android/native_window_jni.h>
#include <errno.h>
#include <jni.h>
#include <stdint.h>
#include <sys/eventfd.h>
#include <unistd.h>
#include "moonbit.h"
#include "../background/background.h"
#include "../internal/native_gpu/waker.h"

int gpui_moon_main(int argc, char **argv);

typedef double (*Frame)(uint64_t, uint32_t, uint32_t, float, int32_t);
typedef int32_t (*Event)(int32_t, float, float, float, float);
typedef void (*Edit)(moonbit_string_t, int32_t, int32_t, int32_t, int32_t);
typedef int32_t (*Key)(moonbit_string_t, int32_t);
typedef void (*Deliver)(int32_t, int64_t, moonbit_string_t, moonbit_string_t, moonbit_bytes_t);
typedef int32_t (*Pointer)(int32_t, int32_t, float, float, double, int32_t);
typedef int32_t (*Menu)(int32_t, int32_t, int32_t);
typedef void (*Views)(int32_t, moonbit_string_t, moonbit_string_t);
typedef moonbit_string_t (*Hit)(float, float);
typedef int32_t (*Access)(int32_t, int64_t, int32_t, double, double, moonbit_string_t);
typedef void (*Locale)(moonbit_string_t);
typedef void (*TextScale)(float);
typedef void (*InsetsChanged)(float, float, float, float, float);
typedef void (*Lifecycle)(int32_t);
typedef void (*TextEvent)(moonbit_string_t);
typedef moonbit_string_t (*SavedState)(void);
static Frame frame;
static Event event;
static Edit edit;
static Key key;
static Deliver deliver;
static Pointer host_pointer;
static Menu host_menu;
static Views host_views;
static Hit host_hit;
static Access host_access;
static Locale host_locale;
static TextScale host_text_scale;
static InsetsChanged host_insets;
static jboolean edge_to_edge;
static jint status_icons, navigation_icons;
static Lifecycle host_lifecycle;
static TextEvent host_open_link, host_restore;
static SavedState host_saved_state;
static int host_current;  // GPUIActivity 会报告应用级事件，不是旧版本
static jint background;
static jboolean cupertino_scroll;

// MoonBit 和主线程 Looper 与进程同寿命，Activity 和 Surface 则可以反复重建。
static JNIEnv *main_env;
static jobject activity;
static jobject messenger;
static jmethodID receive;
static ANativeWindow *window;
static jmethodID wake, sync_editor, clipboard_text, clipboard_has_text, set_clipboard_text;
static jmethodID sync_platform_views, show_edit_menu, hide_edit_menu, show_magnifier;
static jmethodID accessibility_update, accessibility_announce, apply_background, render_unavailable;
static jmethodID apply_system_bars;
static int wake_fd;

// 后台线程只写计数器，多次完成合并为一次唤醒。只有主线程能访问 JNI 和 MoonBit。
static void wake_main(void) {
  while (eventfd_write(wake_fd, 1) < 0 && errno == EINTR) {}
}

static int on_wake(int fd, int events, void *data) {
  (void)events;
  (void)data;
  eventfd_t count;
  while (eventfd_read(fd, &count) < 0 && errno == EINTR) {}
  if (activity) (*main_env)->CallVoidMethod(main_env, activity, wake);
  return 1;
}

static uint32_t channel(float value) {
  if (value <= 0) return 0;
  if (value >= 1) return 255;
  return (uint32_t)(value * 255 + 0.5f);
}

void gpui_android_run(Frame draw, Event input, Edit text, Key press, Deliver reply,
                      Pointer touch, Menu edit_menu, Views native_views, Hit view_at,
                      Access accessibility, Locale languages, TextScale text_scale,
                      int32_t cupertino, float r, float g, float b, float a) {
  frame = draw;
  event = input;
  edit = text;
  key = press;
  deliver = reply;
  host_pointer = touch;
  host_menu = edit_menu;
  host_views = native_views;
  host_hit = view_at;
  host_access = accessibility;
  host_locale = languages;
  host_text_scale = text_scale;
  cupertino_scroll = cupertino != 0;
  background = (jint)((channel(a) << 24) | (channel(r) << 16) | (channel(g) << 8) | channel(b));
  gpui_bg_set_waker(wake_main);
  gpui_native_set_waker(wake_main);
}

// 应用级事件：生命周期、链接、状态恢复，见 internal/mobile/app_events.mbt。和 gpui_android_run 分开
// 登记，旧的 GPUIActivity 不调用它们。
void gpui_mobile_bind_app_events(Lifecycle lifecycle, TextEvent open_link, SavedState saved_state,
                                 TextEvent restore) {
  host_lifecycle = lifecycle;
  host_open_link = open_link;
  host_saved_state = saved_state;
  host_restore = restore;
}

// 画布要不要铺满屏幕，以及安全区和键盘尺寸的入口，见 internal/mobile/insets.mbt。
void gpui_mobile_bind_insets(int32_t edge, InsetsChanged insets) {
  edge_to_edge = edge != 0;
  host_insets = insets;
}

static void fail(JNIEnv *env, const char *reason) {
  (*env)->ThrowNew(env, (*env)->FindClass(env, "java/lang/IllegalStateException"), reason);
}

JNIEXPORT jint JNICALL Java_dev_gpui_GPUIActivity_nativeStart(JNIEnv *env, jclass cls, jobject bus) {
  if (frame) return background;
  main_env = env;
  messenger = (*env)->NewGlobalRef(env, bus);
  receive = (*env)->GetMethodID(env, (*env)->GetObjectClass(env, bus), "receive",
                                "(IJLjava/lang/String;Ljava/lang/String;[B)V");
  wake = (*env)->GetMethodID(env, cls, "wake", "()V");
  sync_editor = (*env)->GetMethodID(env, cls, "syncEditor", "(ILjava/lang/String;IIZIFFF)V");
  clipboard_text = (*env)->GetMethodID(env, cls, "clipboardText", "()Ljava/lang/String;");
  clipboard_has_text = (*env)->GetMethodID(env, cls, "clipboardHasText", "()Z");
  set_clipboard_text = (*env)->GetMethodID(env, cls, "setClipboardText", "(Ljava/lang/String;)V");
  sync_platform_views = (*env)->GetMethodID(env, cls, "syncPlatformViews", "(Ljava/lang/String;)V");
  show_edit_menu = (*env)->GetMethodID(env, cls, "showEditMenu", "(IFFFFI)V");
  hide_edit_menu = (*env)->GetMethodID(env, cls, "hideEditMenu", "()V");
  show_magnifier = (*env)->GetMethodID(env, cls, "showMagnifier", "(ZFFFFFFF)V");
  accessibility_update = (*env)->GetMethodID(env, cls, "accessibilityUpdate", "(Ljava/lang/String;)V");
  accessibility_announce = (*env)->GetMethodID(env, cls, "accessibilityAnnounce", "(Ljava/lang/String;Z)V");
  apply_background = (*env)->GetMethodID(env, cls, "setBackground", "(I)V");
  // 旧的 GPUIActivity 没有这个方法，那时只写日志。
  render_unavailable = (*env)->GetMethodID(env, cls, "setRenderUnavailable", "(Z)V");
  if (!render_unavailable) (*env)->ExceptionClear(env);
  // 旧的 GPUIActivity 不能指定系统栏图标的颜色，始终跟着底色。
  apply_system_bars = (*env)->GetMethodID(env, cls, "setSystemBars", "(II)V");
  if (!apply_system_bars) (*env)->ExceptionClear(env);
  ALooper *looper = ALooper_forThread();
  wake_fd = eventfd(0, EFD_CLOEXEC | EFD_NONBLOCK);
  if (!looper || wake_fd < 0 || ALooper_addFd(looper, wake_fd, ALOOPER_POLL_CALLBACK,
                                              ALOOPER_EVENT_INPUT, on_wake, NULL) < 0) {
    if (wake_fd >= 0) close(wake_fd);
    fail(env, "Unable to register GPUI with the main looper");
    return 0;
  }
  static char name[] = "gpui";
  static char *argv[] = {name, NULL};
  if (gpui_moon_main(1, argv) != 0 || !frame) {
    fail(env, "MoonBit main did not start GPUI");
    return 0;
  }
  return background;
}

// 窗口底色变了（`Window::set_background`）：在 `frame` 里、提交画面之前同步调用。更新静态的
// background，Activity 重建时 nativeStart 返回的就是最新颜色；再让 Activity 换掉画布外条带的底色
// 和系统栏图标的明暗。Java 侧只改界面，不回调框架。
void gpui_mobile_set_background(float r, float g, float b, float a) {
  background = (jint)((channel(a) << 24) | (channel(r) << 16) | (channel(g) << 8) | channel(b));
  if (!activity) return;
  (*main_env)->CallVoidMethod(main_env, activity, apply_background, background);
}

// 应用指定的系统栏图标颜色（`Window::set_system_bars`）：0 跟着底色，1 浅色，2 深色。在 `frame` 里
// 同步调用。记在静态变量里，Activity 重建时由 nativeSystemBars 取回。
void gpui_mobile_set_system_bars(int32_t status, int32_t navigation) {
  status_icons = status;
  navigation_icons = navigation;
  if (!activity || !apply_system_bars) return;
  (*main_env)->CallVoidMethod(main_env, activity, apply_system_bars, (jint)status, (jint)navigation);
}

JNIEXPORT jboolean JNICALL Java_dev_gpui_GPUIActivity_nativeEdgeToEdge(JNIEnv *env, jclass cls) {
  (void)env;
  (void)cls;
  return edge_to_edge;
}

// 状态栏的值乘 3 加导航栏的值。
JNIEXPORT jint JNICALL Java_dev_gpui_GPUIActivity_nativeSystemBars(JNIEnv *env, jclass cls) {
  (void)env;
  (void)cls;
  return status_icons * 3 + navigation_icons;
}

JNIEXPORT void JNICALL Java_dev_gpui_GPUIActivity_nativeInsets(JNIEnv *env, jclass cls, jfloat top,
    jfloat right, jfloat bottom, jfloat left, jfloat ime) {
  (void)env;
  (void)cls;
  host_insets(top, right, bottom, left, ime);
}

// 应用从来没有画出过画面，或者后来画出来了：在 `frame` 里同步调用，Java 侧等 nativeFrame 返回之后
// 再弹出或关掉提示。
void gpui_android_render_unavailable(int32_t visible) {
  if (!activity || !render_unavailable) return;
  (*main_env)->CallVoidMethod(main_env, activity, render_unavailable, (jboolean)(visible != 0));
}

JNIEXPORT void JNICALL Java_dev_gpui_GPUIActivity_nativeAttach(JNIEnv *env, jobject self,
                                                               jobject surface) {
  window = ANativeWindow_fromSurface(env, surface);
  if (!window) {
    fail(env, "Unable to acquire the GPUI surface");
    return;
  }
  activity = (*env)->NewGlobalRef(env, self);
}

JNIEXPORT void JNICALL Java_dev_gpui_GPUIActivity_nativeDetach(JNIEnv *env, jobject self) {
  (void)self;
  // Disconnect 必须先同步销毁 EGLSurface，之后才能把原生窗口还给系统。
  event(2, 0, 0, 0, 0);
  ANativeWindow_release(window);
  window = NULL;
  (*env)->DeleteGlobalRef(env, activity);
  activity = NULL;
}

JNIEXPORT jdouble JNICALL Java_dev_gpui_GPUIActivity_nativeFrame(JNIEnv *env, jclass cls,
    jint width, jint height, jfloat scale, jint traits) {
  (void)env;
  (void)cls;
  if (!host_current) {
    host_current = 1;
    __android_log_print(ANDROID_LOG_WARN, "Moonbow",
                        "工程里的 GPUIActivity 是旧版本，应用收不到生命周期和链接，也不能恢复状态。"
                        "请把宿主文件和 libmoonbow.so 一起更新，见 docs/lifecycle.md");
  }
  return frame((uintptr_t)window, width, height, scale, traits);
}

JNIEXPORT jboolean JNICALL Java_dev_gpui_GPUIActivity_nativeCupertinoScroll(JNIEnv *env, jclass cls) {
  (void)env;
  (void)cls;
  return cupertino_scroll;
}

JNIEXPORT jboolean JNICALL Java_dev_gpui_GPUIActivity_nativeEvent(JNIEnv *env, jclass cls,
    jint kind, jfloat x, jfloat y, jfloat dx, jfloat dy) {
  (void)env;
  (void)cls;
  return event(kind, x, y, dx, dy) != 0;
}

// JNI 和 MoonBit 都按 UTF-16 计数，直接拷贝码元，保留代理对和字符串内的零。
static moonbit_string_t to_moon(jstring text) {
  JNIEnv *env = main_env;
  jsize len = text ? (*env)->GetStringLength(env, text) : 0;
  if (!len) return moonbit_empty_int16_array;
  moonbit_string_t result = moonbit_make_string_raw(len);
  (*env)->GetStringRegion(env, text, 0, len, result);
  return result;
}

static jstring from_moon(moonbit_string_t text) {
  return (*main_env)->NewString(main_env, text, Moonbit_array_length(text));
}

// 业务消息与帧、触摸和输入法分开。异步使用的数据在穿过 JNI 时复制一次。
int32_t gpui_mobile_send(int32_t kind, int64_t id, moonbit_string_t name,
                         moonbit_string_t method, moonbit_bytes_t bytes) {
  if (!messenger) return 0;
  JNIEnv *env = main_env;
  jsize len = Moonbit_array_length(bytes);
  jbyteArray payload = (*env)->NewByteArray(env, len);
  if (len) (*env)->SetByteArrayRegion(env, payload, 0, len, (const jbyte *)bytes);
  jstring key = from_moon(name), action = from_moon(method);
  (*env)->CallVoidMethod(env, messenger, receive, kind, id, key, action, payload);
  (*env)->DeleteLocalRef(env, key);
  (*env)->DeleteLocalRef(env, action);
  (*env)->DeleteLocalRef(env, payload);
  return 1;
}

JNIEXPORT void JNICALL Java_dev_gpui_GPUIMessenger_nativeDeliver(JNIEnv *env, jclass cls,
    jint kind, jlong id, jstring name, jstring message, jbyteArray payload) {
  (void)cls;
  jsize len = payload ? (*env)->GetArrayLength(env, payload) : 0;
  moonbit_bytes_t bytes = len ? moonbit_make_bytes_raw(len) : moonbit_empty_int8_array;
  if (len) (*env)->GetByteArrayRegion(env, payload, 0, len, (jbyte *)bytes);
  deliver(kind, id, to_moon(name), to_moon(message), bytes);
  if (activity) (*env)->CallVoidMethod(env, activity, wake);
}

JNIEXPORT void JNICALL Java_dev_gpui_GPUIActivity_nativeEdit(JNIEnv *env, jclass cls,
    jstring text, jint start, jint end, jint mark_start, jint mark_end) {
  (void)env;
  (void)cls;
  edit(to_moon(text), start, end, mark_start, mark_end);
}

JNIEXPORT jboolean JNICALL Java_dev_gpui_GPUIActivity_nativeKey(JNIEnv *env, jclass cls,
    jstring name, jint flags) {
  (void)env;
  (void)cls;
  return key(to_moon(name), flags) != 0;
}

// 原始触点。返回 true 表示框架已接管这个触摸序列，宿主要取消自己的单指识别。
JNIEXPORT jboolean JNICALL Java_dev_gpui_GPUIActivity_nativePointer(JNIEnv *env, jclass cls,
    jint phase, jint id, jfloat x, jfloat y, jdouble time, jboolean more) {
  (void)env;
  (void)cls;
  return host_pointer(phase, id, x, y, time, more) != 0;
}

// 系统编辑菜单：op 0 选了动作，1 被系统关闭。
JNIEXPORT jboolean JNICALL Java_dev_gpui_GPUIActivity_nativeEditMenu(JNIEnv *env, jclass cls,
    jint op, jint token, jint action) {
  (void)env;
  (void)cls;
  return host_menu(op, token, action) != 0;
}

// 原生视图事件：op 0 已创建，1 创建失败，2 全部丢失。
JNIEXPORT void JNICALL Java_dev_gpui_GPUIActivity_nativePlatformView(JNIEnv *env, jclass cls,
    jint op, jstring id, jstring message) {
  (void)env;
  (void)cls;
  host_views(op, to_moon(id), to_moon(message));
}

JNIEXPORT jstring JNICALL Java_dev_gpui_GPUIActivity_nativePlatformViewHitTest(JNIEnv *env,
    jclass cls, jfloat x, jfloat y) {
  (void)env;
  (void)cls;
  moonbit_string_t id = host_hit(x, y);
  jstring result = Moonbit_array_length(id) ? from_moon(id) : NULL;
  moonbit_decref(id);
  return result;
}

JNIEXPORT jboolean JNICALL Java_dev_gpui_GPUIActivity_nativeAccessibility(JNIEnv *env, jclass cls,
    jint op, jlong node, jint action, jdouble a, jdouble b, jstring text) {
  (void)env;
  (void)cls;
  return host_access(op, node, action, a, b, to_moon(text)) != 0;
}

JNIEXPORT void JNICALL Java_dev_gpui_GPUIActivity_nativeLocale(JNIEnv *env, jclass cls,
    jstring tags) {
  (void)env;
  (void)cls;
  host_locale(to_moon(tags));
}

JNIEXPORT void JNICALL Java_dev_gpui_GPUIActivity_nativeTextScale(JNIEnv *env, jclass cls,
    jfloat scale) {
  (void)env;
  (void)cls;
  host_text_scale(scale);
}

// 每次创建 Activity 都调用，第一帧之前。应用已经在运行时框架忽略它。
JNIEXPORT void JNICALL Java_dev_gpui_GPUIActivity_nativeRestoreState(JNIEnv *env, jclass cls,
    jstring text) {
  (void)env;
  (void)cls;
  host_current = 1;
  host_restore(to_moon(text));
}

JNIEXPORT jstring JNICALL Java_dev_gpui_GPUIActivity_nativeSavedState(JNIEnv *env, jclass cls) {
  (void)env;
  (void)cls;
  moonbit_string_t text = host_saved_state();
  jstring result = Moonbit_array_length(text) ? from_moon(text) : NULL;
  moonbit_decref(text);
  return result;
}

JNIEXPORT void JNICALL Java_dev_gpui_GPUIActivity_nativeLifecycle(JNIEnv *env, jclass cls,
    jint state) {
  (void)env;
  (void)cls;
  host_lifecycle(state);
}

JNIEXPORT void JNICALL Java_dev_gpui_GPUIActivity_nativeOpenLink(JNIEnv *env, jclass cls,
    jstring url) {
  (void)env;
  (void)cls;
  host_open_link(to_moon(url));
}

void gpui_mobile_sync_editor(int32_t focus, moonbit_string_t text, int32_t changed,
                             int32_t start, int32_t end, int32_t reset, int32_t options,
                             float x, float y, float height) {
  JNIEnv *env = main_env;
  jstring value = changed ? from_moon(text) : NULL;
  (*env)->CallVoidMethod(env, activity, sync_editor, focus, value, start, end, reset, options, x, y, height);
  if (value) (*env)->DeleteLocalRef(env, value);
}

moonbit_string_t gpui_mobile_clipboard_text(void) {
  if (!activity) return moonbit_empty_int16_array;
  JNIEnv *env = main_env;
  jstring text = (*env)->CallObjectMethod(env, activity, clipboard_text);
  moonbit_string_t result = to_moon(text);
  if (text) (*env)->DeleteLocalRef(env, text);
  return result;
}

int32_t gpui_mobile_clipboard_has_text(void) {
  if (!activity) return 0;
  return (*main_env)->CallBooleanMethod(main_env, activity, clipboard_has_text);
}

void gpui_mobile_set_clipboard_text(moonbit_string_t text) {
  if (!activity) return;
  JNIEnv *env = main_env;
  jstring value = from_moon(text);
  (*env)->CallVoidMethod(env, activity, set_clipboard_text, value);
  (*env)->DeleteLocalRef(env, value);
}

// 以下出口都在 `frame` 里同步触发，调用 GPUIActivity 的主线程方法。
void gpui_mobile_sync_platform_views(moonbit_string_t json) {
  if (!activity) return;
  JNIEnv *env = main_env;
  jstring value = from_moon(json);
  (*env)->CallVoidMethod(env, activity, sync_platform_views, value);
  (*env)->DeleteLocalRef(env, value);
}

void gpui_mobile_show_edit_menu(int32_t token, float x, float y, float width, float height,
                                int32_t available) {
  if (!activity) return;
  (*main_env)->CallVoidMethod(main_env, activity, show_edit_menu, token, x, y, width, height,
                              available);
}

void gpui_mobile_hide_edit_menu(void) {
  if (!activity) return;
  (*main_env)->CallVoidMethod(main_env, activity, hide_edit_menu);
}

void gpui_mobile_magnifier(int32_t visible, float focus_x, float focus_y, float finger_x,
                           float finger_y, float center_x, float center_y, float scale) {
  if (!activity) return;
  (*main_env)->CallVoidMethod(main_env, activity, show_magnifier, (jboolean)(visible != 0),
                              focus_x, focus_y, finger_x, finger_y, center_x, center_y, scale);
}

void gpui_android_accessibility_update(moonbit_string_t json) {
  if (!activity) return;
  JNIEnv *env = main_env;
  jstring value = from_moon(json);
  (*env)->CallVoidMethod(env, activity, accessibility_update, value);
  (*env)->DeleteLocalRef(env, value);
}

void gpui_android_accessibility_announce(moonbit_string_t text, int32_t assertive) {
  if (!activity) return;
  JNIEnv *env = main_env;
  jstring value = from_moon(text);
  (*env)->CallVoidMethod(env, activity, accessibility_announce, value, (jboolean)(assertive != 0));
  (*env)->DeleteLocalRef(env, value);
}
#endif

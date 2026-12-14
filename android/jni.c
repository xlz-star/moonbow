#if defined(__ANDROID__)
#include <android/looper.h>
#include <android/log.h>
#include <android/native_window_jni.h>
#include <errno.h>
#include <jni.h>
#include <stdint.h>
#include <sys/eventfd.h>
#include <unistd.h>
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
static jint background;
static jboolean cupertino_scroll;

// MoonBit 和主线程 Looper 与进程同寿命，Activity 和 Surface 则可以反复重建。
static JNIEnv *main_env;
static jobject activity;
static jobject messenger;
static jmethodID receive;
static ANativeWindow *window;
static jmethodID wake, sync_editor, clipboard_text, set_clipboard_text;
static int wake_fd;
void gpui_android_set_frame_waker(void (*wake)(void));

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
                      int32_t cupertino, float r, float g, float b, float a) {
  frame = draw;
  event = input;
  edit = text;
  key = press;
  deliver = reply;
  cupertino_scroll = cupertino != 0;
  background = (jint)((channel(a) << 24) | (channel(r) << 16) | (channel(g) << 8) | channel(b));
  gpui_bg_set_waker(wake_main);
  gpui_android_set_frame_waker(wake_main);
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
  set_clipboard_text = (*env)->GetMethodID(env, cls, "setClipboardText", "(Ljava/lang/String;)V");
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

// 帧内只记录错误，窗口由 Java 在 nativeFrame 返回后断开。
void gpui_android_render_error(moonbit_string_t message) {
  JNIEnv *env = main_env;
  jstring reason = from_moon(message);
  const char *text = (*env)->GetStringUTFChars(env, reason, NULL);
  if (text) {
    __android_log_write(ANDROID_LOG_ERROR, "gpui-mbt GLES", text);
    (*env)->ReleaseStringUTFChars(env, reason, text);
  }
  (*env)->DeleteLocalRef(env, reason);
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

void gpui_mobile_set_clipboard_text(moonbit_string_t text) {
  if (!activity) return;
  JNIEnv *env = main_env;
  jstring value = from_moon(text);
  (*env)->CallVoidMethod(env, activity, set_clipboard_text, value);
  (*env)->DeleteLocalRef(env, value);
}
#endif

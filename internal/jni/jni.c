#if defined(__ANDROID__)
#include "../../include/moonbow/jni.h"
#include "moonbit.h"

static JavaVM *vm;
static jobject loader;
static jmethodID load_class;

// 宿主的 Activity 加载 libmoonbow.so 时调用。它和应用的代码在同一个类加载器里。
JNIEXPORT jint JNI_OnLoad(JavaVM *java_vm, void *reserved) {
  (void)reserved;
  JNIEnv *env;
  if ((*java_vm)->GetEnv(java_vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return JNI_VERSION_1_6;
  vm = java_vm;
  jclass host = (*env)->FindClass(env, "dev/gpui/GPUIActivity");
  if (host == NULL) {
    (*env)->ExceptionClear(env);
    return JNI_VERSION_1_6;
  }
  jclass class_class = (*env)->FindClass(env, "java/lang/Class");
  jmethodID get_loader =
      (*env)->GetMethodID(env, class_class, "getClassLoader", "()Ljava/lang/ClassLoader;");
  jobject local = (*env)->CallObjectMethod(env, host, get_loader);
  jclass loader_class = (*env)->FindClass(env, "java/lang/ClassLoader");
  load_class = (*env)->GetMethodID(env, loader_class, "loadClass",
                                   "(Ljava/lang/String;)Ljava/lang/Class;");
  if (local != NULL) loader = (*env)->NewGlobalRef(env, local);
  return JNI_VERSION_1_6;
}

JNIEnv *moonbow_jni_attach(int *attached) {
  *attached = 0;
  if (vm == NULL) return NULL;
  JNIEnv *env;
  jint status = (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6);
  if (status == JNI_OK) return env;
  if (status != JNI_EDETACHED) return NULL;
  JavaVMAttachArgs args = {JNI_VERSION_1_6, "moonbow-jni", NULL};
  if ((*vm)->AttachCurrentThread(vm, &env, &args) != JNI_OK) return NULL;
  *attached = 1;
  return env;
}

void moonbow_jni_detach(int attached) {
  if (attached && vm != NULL) (*vm)->DetachCurrentThread(vm);
}

jclass moonbow_jni_class(JNIEnv *env, const char *name) {
  if (loader == NULL) return NULL;
  jstring text = (*env)->NewStringUTF(env, name);
  jclass found = (jclass)(*env)->CallObjectMethod(env, loader, load_class, text);
  (*env)->DeleteLocalRef(env, text);
  if ((*env)->ExceptionCheck(env)) {
    (*env)->ExceptionClear(env);
    return NULL;
  }
  return found;
}

// 没有公开接口能在拿不到 Activity 的地方取得 Application，ActivityThread 的这个静态方法
// 各版本都有。
jobject moonbow_jni_application(JNIEnv *env) {
  jclass thread = moonbow_jni_class(env, "android.app.ActivityThread");
  if (thread == NULL) return NULL;
  jmethodID current = (*env)->GetStaticMethodID(env, thread, "currentApplication",
                                                "()Landroid/app/Application;");
  jobject app = current == NULL ? NULL : (*env)->CallStaticObjectMethod(env, thread, current);
  (*env)->DeleteLocalRef(env, thread);
  if ((*env)->ExceptionCheck(env)) {
    (*env)->ExceptionClear(env);
    return NULL;
  }
  return app;
}

MOONBIT_FFI_EXPORT int32_t moonbow_jni_ready(void) { return vm != NULL && loader != NULL; }
#else
#include "moonbit.h"
MOONBIT_FFI_EXPORT int32_t moonbow_jni_ready(void) { return 0; }
#endif

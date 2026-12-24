// Android：其他包的 C 代码从任意线程调用 Java 用。JavaVM 和应用的类加载器在
// libmoonbow.so 被加载时（JNI_OnLoad）记下。
#ifndef MOONBOW_JNI_H
#define MOONBOW_JNI_H

#if defined(__ANDROID__)
#include <jni.h>

// 当前线程的 JNIEnv，没有附加到 JVM 时附加并把 `*attached` 置 1，用完调用
// `moonbow_jni_detach`。JVM 不可用时返回 NULL。
JNIEnv *moonbow_jni_attach(int *attached);
void moonbow_jni_detach(int attached);

// 用应用的类加载器按名字（`okhttp3.OkHttpClient` 这种带点的写法）加载类，返回局部
// 引用；找不到时清掉异常返回 NULL。附加上来的线程用 FindClass 只能找到系统类，
// 找不到打进 APK 的类，所以要走这里。
jclass moonbow_jni_class(JNIEnv *env, const char *name);

// 当前进程的 Application，返回局部引用；取不到时清掉异常返回 NULL。
jobject moonbow_jni_application(JNIEnv *env);
#endif

#endif

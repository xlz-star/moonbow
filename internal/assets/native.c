// 读取安装包里的资源（moonbow_assets 目录，由 scripts/lib/assets.cjs 生成）：
// - macOS：.app 的 Contents/Resources；直接运行可执行文件时在它旁边
// - Windows、Linux：可执行文件旁边
// - iOS：应用包（或嵌入的 framework）里，和代码在同一层
// - Android：APK 的 assets，经 AAssetManager
// - 鸿蒙：rawfile，经 NativeResourceManager
// 都只在 UI 线程调用。
#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE
#endif
// MSVC 里 _wfopen 会触发 C4996 弃用警告，这里的用法是安全的
#if defined(_MSC_VER) && !defined(_CRT_SECURE_NO_WARNINGS)
#define _CRT_SECURE_NO_WARNINGS
#endif
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "moonbit.h"

#define DIRECTORY "moonbow_assets"

#if defined(__ANDROID__)
#include <android/asset_manager_jni.h>
#include "../../include/moonbow/jni.h"

// Application 的 AssetManager 和进程同寿命，第一次读取时取得并保留引用。
static AAssetManager *asset_manager(void) {
  static AAssetManager *manager;
  if (manager) return manager;
  int attached;
  JNIEnv *env = moonbow_jni_attach(&attached);
  if (!env) return NULL;
  jobject app = moonbow_jni_application(env);
  if (app) {
    jclass cls = (*env)->GetObjectClass(env, app);
    jmethodID get = (*env)->GetMethodID(env, cls, "getAssets", "()Landroid/content/res/AssetManager;");
    jobject local = get ? (*env)->CallObjectMethod(env, app, get) : NULL;
    if ((*env)->ExceptionCheck(env)) {
      (*env)->ExceptionClear(env);
      local = NULL;
    }
    // AAssetManager 随 Java 对象回收而失效，全局引用不释放
    jobject global = local ? (*env)->NewGlobalRef(env, local) : NULL;
    if (global) manager = AAssetManager_fromJava(env, global);
    if (local) (*env)->DeleteLocalRef(env, local);
    (*env)->DeleteLocalRef(env, cls);
    (*env)->DeleteLocalRef(env, app);
  }
  moonbow_jni_detach(attached);
  return manager;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t gpui_assets_read(moonbit_bytes_t path, int32_t *found) {
  AAssetManager *manager = asset_manager();
  if (!manager) return moonbit_empty_int8_array;
  char name[512];
  if (snprintf(name, sizeof(name), DIRECTORY "/%s", (const char *)path) >= (int)sizeof(name)) {
    return moonbit_empty_int8_array;
  }
  AAsset *asset = AAssetManager_open(manager, name, AASSET_MODE_STREAMING);
  if (!asset) return moonbit_empty_int8_array;
  off64_t size = AAsset_getLength64(asset);
  if (size < 0 || size >= INT32_MAX) {
    AAsset_close(asset);
    return moonbit_empty_int8_array;
  }
  moonbit_bytes_t data = moonbit_make_bytes_raw((int32_t)size);
  off64_t pos = 0;
  while (pos < size) {
    int n = AAsset_read(asset, data + pos, (size_t)(size - pos));
    if (n <= 0) break;
    pos += n;
  }
  AAsset_close(asset);
  *found = pos == size;
  return data;
}

#elif defined(__OHOS__)
#include <hilog/log.h>
#include "../../include/moonbow/ohos.h"

// 摘自 <rawfile/raw_file_manager.h> 和 <rawfile/raw_file.h>。头文件里有两个声明用了 C++ 引用，
// 不能在 C 里包含。
typedef struct NativeResourceManager NativeResourceManager;
typedef struct RawFile RawFile;
NativeResourceManager *OH_ResourceManager_InitNativeResourceManager(napi_env env, napi_value manager);
RawFile *OH_ResourceManager_OpenRawFile(const NativeResourceManager *manager, const char *name);
long OH_ResourceManager_GetRawFileSize(RawFile *file);
int OH_ResourceManager_ReadRawFile(const RawFile *file, void *buffer, size_t length);
void OH_ResourceManager_CloseRawFile(RawFile *file);

// 原生的资源管理器独立于 ArkTS 对象，第一次读取时创建，一直用到进程结束。
static NativeResourceManager *resource_manager(void) {
  static NativeResourceManager *manager;
  static int reported;
  if (manager) return manager;
  napi_env env;
  napi_value object;
  if (moonbow_ohos_resources(&env, &object)) {
    manager = OH_ResourceManager_InitNativeResourceManager(env, object);
  } else if (!reported) {
    reported = 1;
    OH_LOG_Print(LOG_APP, LOG_ERROR, 0, "Moonbow",
                 "读不到应用资源：ohos/entry/src/main/ets/gpui 里的宿主文件是旧版本，"
                 "没有在启动前调用 native.resources。请用 mb build hap 重新构建，更新这些文件");
  }
  return manager;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t gpui_assets_read(moonbit_bytes_t path, int32_t *found) {
  NativeResourceManager *manager = resource_manager();
  if (!manager) return moonbit_empty_int8_array;
  char name[512];
  if (snprintf(name, sizeof(name), DIRECTORY "/%s", (const char *)path) >= (int)sizeof(name)) {
    return moonbit_empty_int8_array;
  }
  RawFile *file = OH_ResourceManager_OpenRawFile(manager, name);
  if (!file) return moonbit_empty_int8_array;
  long size = OH_ResourceManager_GetRawFileSize(file);
  if (size < 0 || size >= INT32_MAX) {
    OH_ResourceManager_CloseRawFile(file);
    return moonbit_empty_int8_array;
  }
  moonbit_bytes_t data = moonbit_make_bytes_raw((int32_t)size);
  long pos = 0;
  while (pos < size) {
    int n = OH_ResourceManager_ReadRawFile(file, data + pos, (size_t)(size - pos));
    if (n <= 0) break;
    pos += n;
  }
  OH_ResourceManager_CloseRawFile(file);
  *found = pos == size;
  return data;
}

#else

#if defined(_WIN32)
#include <windows.h>
typedef wchar_t PathChar;
#define SEPARATOR L'\\'
#define find_last wcsrchr
#define path_length wcslen
#else
#include <limits.h>
#include <unistd.h>
typedef char PathChar;
#define SEPARATOR '/'
#define find_last strrchr
#define path_length strlen
#endif
#if defined(__APPLE__)
#include <TargetConditionals.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#endif

// 代码所在文件的路径，用完释放；取不到时返回 NULL。
static PathChar *module_path(void) {
#if defined(_WIN32)
  for (DWORD size = MAX_PATH;; size *= 2) {
    wchar_t *path = malloc(size * sizeof(wchar_t));
    if (!path) return NULL;
    DWORD n = GetModuleFileNameW(NULL, path, size);
    if (n && n < size) return path;
    free(path);
    if (!n || size > 32768) return NULL;
  }
#elif defined(__APPLE__) && TARGET_OS_IPHONE
  Dl_info info;
  return dladdr((const void *)&module_path, &info) && info.dli_fname ? strdup(info.dli_fname) : NULL;
#elif defined(__APPLE__)
  uint32_t size = 0;
  _NSGetExecutablePath(NULL, &size);
  char *path = malloc(size);
  char *real = path && _NSGetExecutablePath(path, &size) == 0 ? realpath(path, NULL) : NULL;
  free(path);
  return real;
#else
  char path[PATH_MAX];
  ssize_t n = readlink("/proc/self/exe", path, sizeof(path) - 1);
  if (n <= 0) return NULL;
  path[n] = 0;
  return strdup(path);
#endif
}

// 资源目录，以分隔符结尾。进程运行期间不变。
static const PathChar *directory(void) {
  static PathChar *root;
  if (root) return root;
  PathChar *file = module_path();
  if (!file) return NULL;
  PathChar *slash = find_last(file, SEPARATOR);
  if (slash) *slash = 0;
#if defined(_WIN32)
  const wchar_t *tail = L"\\" L"moonbow_assets" L"\\";
#else
  const char *tail = "/" DIRECTORY "/";
#endif
#if defined(__APPLE__) && !TARGET_OS_IPHONE
  size_t n = strlen(file);
  const char *bundle = "/Contents/MacOS";
  if (n > strlen(bundle) && strcmp(file + n - strlen(bundle), bundle) == 0) tail = "/../Resources/" DIRECTORY "/";
#endif
  size_t size = path_length(file) + path_length(tail) + 1;
  root = malloc(size * sizeof(PathChar));
  if (root) {
    memcpy(root, file, path_length(file) * sizeof(PathChar));
    memcpy(root + path_length(file), tail, (path_length(tail) + 1) * sizeof(PathChar));
  }
  free(file);
  return root;
}

static FILE *open_file(const char *path) {
  const PathChar *root = directory();
  if (!root) return NULL;
#if defined(_WIN32)
  // 清单里的路径只有 ASCII（见 assets.cjs 的 storedPath）
  size_t base = wcslen(root), n = strlen(path);
  wchar_t *full = malloc((base + n + 1) * sizeof(wchar_t));
  if (!full) return NULL;
  memcpy(full, root, base * sizeof(wchar_t));
  for (size_t i = 0; i <= n; i++) full[base + i] = path[i] == '/' ? L'\\' : (wchar_t)(unsigned char)path[i];
  FILE *file = _wfopen(full, L"rb");
#else
  char *full = malloc(strlen(root) + strlen(path) + 1);
  if (!full) return NULL;
  strcpy(full, root);
  strcat(full, path);
  FILE *file = fopen(full, "rb");
#endif
  free(full);
  return file;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t gpui_assets_read(moonbit_bytes_t path, int32_t *found) {
  FILE *file = open_file((const char *)path);
  if (!file) return moonbit_empty_int8_array;
  long size = fseek(file, 0, SEEK_END) == 0 ? ftell(file) : -1;
  if (size < 0 || size >= INT32_MAX || fseek(file, 0, SEEK_SET) != 0) {
    fclose(file);
    return moonbit_empty_int8_array;
  }
  moonbit_bytes_t data = moonbit_make_bytes_raw((int32_t)size);
  *found = fread(data, 1, (size_t)size, file) == (size_t)size;
  fclose(file);
  return data;
}
#endif

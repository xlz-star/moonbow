// 应用目录的系统接口：各类目录的位置、Bundle ID 和建目录。拼上应用标识等规则在
// paths_native.mbt，Linux 的位置由 xdg.mbt 推出。Apple 平台按 ObjC 和 ARC 编译（见 build.js）。

#include "os.h"

enum { DATA, CACHE, DOCUMENTS, TEMPORARY };

#ifdef _WIN32
#include <initguid.h>
#include <knownfolders.h>
#include <shlobj.h>
#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "ole32.lib")
#else
#include <sys/stat.h>
#include <unistd.h>
#endif

#if defined(__APPLE__)
#import <Foundation/Foundation.h>

MOONBIT_FFI_EXPORT moonbit_bytes_t moonbow_paths_base(int32_t kind) {
  @autoreleasepool {
    NSString *path = nil;
    if (kind == TEMPORARY) {
      path = NSTemporaryDirectory();
    } else {
      NSSearchPathDirectory directory = kind == DATA    ? NSApplicationSupportDirectory
                                        : kind == CACHE ? NSCachesDirectory
                                                        : NSDocumentDirectory;
      path = NSSearchPathForDirectoriesInDomains(directory, NSUserDomainMask, YES).firstObject;
    }
    const char *text = path.fileSystemRepresentation;
    return os_bytes(text, text ? strlen(text) : 0);
  }
}

MOONBIT_FFI_EXPORT moonbit_bytes_t moonbow_paths_bundle_id(void) {
  @autoreleasepool {
    const char *text = NSBundle.mainBundle.bundleIdentifier.UTF8String;
    return os_bytes(text, text ? strlen(text) : 0);
  }
}

#else

MOONBIT_FFI_EXPORT moonbit_bytes_t moonbow_paths_bundle_id(void) { return os_bytes(NULL, 0); }

#if defined(_WIN32)

MOONBIT_FFI_EXPORT moonbit_bytes_t moonbow_paths_base(int32_t kind) {
  if (kind == TEMPORARY) {
    wchar_t temp[MAX_PATH + 1];
    DWORD n = GetTempPathW(MAX_PATH + 1, temp);
    return os_bytes_from_wide(temp, n <= MAX_PATH ? (int)n : 0);
  }
  const KNOWNFOLDERID *id = kind == DATA    ? &FOLDERID_RoamingAppData
                            : kind == CACHE ? &FOLDERID_LocalAppData
                                            : &FOLDERID_Documents;
  wchar_t *path = NULL;
  HRESULT result = SHGetKnownFolderPath(id, KF_FLAG_CREATE, NULL, &path);
  moonbit_bytes_t bytes = os_bytes_from_wide(path, SUCCEEDED(result) ? (int)wcslen(path) : 0);
  CoTaskMemFree(path);
  return bytes;
}

#elif defined(__ANDROID__)
#include "../include/moonbow/jni.h"

// 只用到 getFilesDir 和 getCacheDir，路径由包名组成，都是 ASCII。
MOONBIT_FFI_EXPORT moonbit_bytes_t moonbow_paths_base(int32_t kind) {
  int attached;
  JNIEnv *env = moonbow_jni_attach(&attached);
  if (env == NULL) return os_bytes(NULL, 0);
  moonbit_bytes_t bytes = NULL;
  (*env)->PushLocalFrame(env, 16);
  jobject app = moonbow_jni_application(env);
  if (app != NULL) {
    jmethodID get = (*env)->GetMethodID(env, (*env)->GetObjectClass(env, app),
                                        kind == CACHE ? "getCacheDir" : "getFilesDir",
                                        "()Ljava/io/File;");
    jobject file = (*env)->CallObjectMethod(env, app, get);
    if (!(*env)->ExceptionCheck(env) && file != NULL) {
      jmethodID name = (*env)->GetMethodID(env, (*env)->GetObjectClass(env, file),
                                           "getAbsolutePath", "()Ljava/lang/String;");
      jstring path = (jstring)(*env)->CallObjectMethod(env, file, name);
      const char *text = path == NULL ? NULL : (*env)->GetStringUTFChars(env, path, NULL);
      if (text != NULL) {
        bytes = os_bytes(text, strlen(text));
        (*env)->ReleaseStringUTFChars(env, path, text);
      }
    }
    if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
  }
  (*env)->PopLocalFrame(env, NULL);
  moonbow_jni_detach(attached);
  return bytes == NULL ? os_bytes(NULL, 0) : bytes;
}

#elif defined(__OHOS__)

// ArkTS 宿主传入的目录，由 ohos/napi.c 保存。弱引用：不带鸿蒙宿主的程序也能链接这个包。
__attribute__((weak)) const char *moonbow_ohos_directory(int32_t kind);

MOONBIT_FFI_EXPORT moonbit_bytes_t moonbow_paths_base(int32_t kind) {
  const char *path = moonbow_ohos_directory
                         ? moonbow_ohos_directory(kind == TEMPORARY ? 2 : kind == CACHE ? 1 : 0)
                         : NULL;
  return os_bytes(path, path ? strlen(path) : 0);
}

#else

// Linux 不经过这里，见 xdg.mbt。
MOONBIT_FFI_EXPORT moonbit_bytes_t moonbow_paths_base(int32_t kind) {
  (void)kind;
  return os_bytes(NULL, 0);
}

#endif
#endif

#ifdef _WIN32

MOONBIT_FFI_EXPORT int32_t moonbow_paths_uid(void) { return 0; }

static DWORD make_dir(wchar_t *path) {
  DWORD attributes = GetFileAttributesW(path);
  if (attributes != INVALID_FILE_ATTRIBUTES)
    return attributes & FILE_ATTRIBUTE_DIRECTORY ? 0 : ERROR_ALREADY_EXISTS;
  if (CreateDirectoryW(path, NULL)) return 0;
  DWORD error = GetLastError();
  if (error == ERROR_ALREADY_EXISTS) return 0;  // 别的进程刚刚建好
  wchar_t *slash = wcsrchr(path, L'/');
  if (error != ERROR_PATH_NOT_FOUND || slash == NULL || slash == path) return error;
  *slash = 0;
  error = make_dir(path);
  *slash = L'/';
  if (error) return error;
  return CreateDirectoryW(path, NULL) || GetLastError() == ERROR_ALREADY_EXISTS ? 0 : GetLastError();
}

MOONBIT_FFI_EXPORT int32_t moonbow_paths_make_dir(moonbit_bytes_t bytes, int32_t owned) {
  (void)owned;  // 系统的临时目录是用户私有的
  wchar_t *path = os_path(bytes, "");
  DWORD error = make_dir(path);
  free(path);
  return (int32_t)error;
}

#else

MOONBIT_FFI_EXPORT int32_t moonbow_paths_uid(void) { return (int32_t)geteuid(); }

// 从最深的一级往上找，沙盒里不能访问的上级目录不会被碰到。
static int make_dir(char *path) {
  struct stat info;
  if (stat(path, &info) == 0) return S_ISDIR(info.st_mode) ? 0 : ENOTDIR;
  if (errno != ENOENT) return errno;
  char *slash = strrchr(path, '/');
  if (slash != NULL && slash != path) {
    *slash = 0;
    int error = make_dir(path);
    *slash = '/';
    if (error) return error;
  }
  return mkdir(path, 0700) == 0 || errno == EEXIST ? 0 : errno;
}

MOONBIT_FFI_EXPORT int32_t moonbow_paths_make_dir(moonbit_bytes_t bytes, int32_t owned) {
  char *path = os_path(bytes, "");
  int error = make_dir(path);
  struct stat info;
  if (!error && owned) {
    if (lstat(path, &info) != 0) error = errno;
    else if (!S_ISDIR(info.st_mode) || info.st_uid != geteuid() || (info.st_mode & 077)) error = EPERM;
  }
  free(path);
  return error;
}

#endif

MOONBIT_FFI_EXPORT moonbit_bytes_t moonbow_paths_error_text(int32_t error) {
  return os_error_text(error);
}

// 子进程，三个平台一份实现：macOS、Linux 用 posix_spawnp，Windows 用 CreateProcessW。
//
// 启动后标准输入、输出、错误各接一根管道。读线程按行推进两个消息流
// （`@background.Stream`）：POSIX 上一个线程用 poll 同时读输出和错误；Windows 的
// 匿名管道不能 poll，输出和错误各一个读线程，后读完的那个线程负责等子进程退出。
// 两边都读到结尾后等子进程退出，以退出状态结束两个流。第一次写标准输入时启动
// 写线程：主线程把数据放进队列就返回，写线程按顺序写进管道，子进程不读时卡住的
// 是写线程而不是主线程。这些线程都只跑 C 代码。
//
// 子进程自成一组，kill 发给整个组，连同它启动的孙进程一起结束：
// - POSIX：进程组（组号等于它的 pid），发信号。
// - Windows：作业对象，TerminateJobObject，退出码用 128 + 信号编号，和 POSIX 上
//   被信号终止时的结束码一致。放不进作业对象时（外层作业不允许嵌套）只结束子进程。
//
// 平台差异：
// - 错误码：POSIX 是 errno，Windows 是 GetLastError；gpui_proc_strerror 按各自
//   的含义转成说明文字。
// - 程序查找：POSIX 交给 posix_spawnp；Windows 自己按 PATH 查找，名字没有扩展名
//   时依次补 .com、.exe、.bat、.cmd。
// - Windows 启动 .bat/.cmd 要经过 cmd.exe，参数里的 `"`、`%`、换行没法安全转义，
//   带这些字符时拒绝启动。
// - Windows 的结束码是进程的退出码原样（崩溃时是 0xC0000005 之类的 NTSTATUS，
//   按 Int32 看是负数）。

#ifndef _WIN32
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#endif

#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <process.h>
#include <wchar.h>
#include <windows.h>
#else
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
#ifdef __APPLE__
#include <TargetConditionals.h>
#endif
#endif

#include "moonbit.h"
#include "../background/background.h"

// ---- 平台层：锁、条件变量、线程、描述符 ----

#ifdef _WIN32

typedef HANDLE gpui_proc_fd;
#define GPUI_PROC_NO_FD NULL
typedef CONDITION_VARIABLE gpui_proc_cond;
typedef unsigned gpui_proc_thread_result;
#define GPUI_PROC_THREAD_CALL __stdcall
#define GPUI_PROC_THREAD_EXIT return 0
// 标准输入已经关闭、子进程已经退出时 gpui_proc_write 返回的错误码
#define GPUI_PROC_ERR_CLOSED ((int32_t)ERROR_INVALID_HANDLE)
#define GPUI_PROC_ERR_EXITED ((int32_t)ERROR_BROKEN_PIPE)

static SRWLOCK gpui_proc_mutex = SRWLOCK_INIT;

static void gpui_proc_lock(void) { AcquireSRWLockExclusive(&gpui_proc_mutex); }
static void gpui_proc_unlock(void) { ReleaseSRWLockExclusive(&gpui_proc_mutex); }
static void gpui_proc_cond_init(gpui_proc_cond *cond) { InitializeConditionVariable(cond); }
static void gpui_proc_cond_destroy(gpui_proc_cond *cond) { (void)cond; }
static void gpui_proc_cond_signal(gpui_proc_cond *cond) { WakeConditionVariable(cond); }
// 持有 gpui_proc_mutex 时调用，等待期间释放锁
static void gpui_proc_cond_wait(gpui_proc_cond *cond) {
  SleepConditionVariableSRW(cond, &gpui_proc_mutex, INFINITE, 0);
}

static int gpui_proc_fd_valid(gpui_proc_fd fd) { return fd != NULL; }
static void gpui_proc_close_fd(gpui_proc_fd fd) { CloseHandle(fd); }

#else

typedef int gpui_proc_fd;
#define GPUI_PROC_NO_FD (-1)
typedef pthread_cond_t gpui_proc_cond;
typedef void *gpui_proc_thread_result;
#define GPUI_PROC_THREAD_CALL
#define GPUI_PROC_THREAD_EXIT return NULL
#define GPUI_PROC_ERR_CLOSED EBADF
#define GPUI_PROC_ERR_EXITED EPIPE

extern char **environ;

static pthread_mutex_t gpui_proc_mutex = PTHREAD_MUTEX_INITIALIZER;

static void gpui_proc_lock(void) { pthread_mutex_lock(&gpui_proc_mutex); }
static void gpui_proc_unlock(void) { pthread_mutex_unlock(&gpui_proc_mutex); }
static void gpui_proc_cond_init(gpui_proc_cond *cond) { pthread_cond_init(cond, NULL); }
static void gpui_proc_cond_destroy(gpui_proc_cond *cond) { pthread_cond_destroy(cond); }
static void gpui_proc_cond_signal(gpui_proc_cond *cond) { pthread_cond_signal(cond); }
static void gpui_proc_cond_wait(gpui_proc_cond *cond) {
  pthread_cond_wait(cond, &gpui_proc_mutex);
}

static int gpui_proc_fd_valid(gpui_proc_fd fd) { return fd >= 0; }
static void gpui_proc_close_fd(gpui_proc_fd fd) { close(fd); }

#endif

typedef gpui_proc_thread_result(GPUI_PROC_THREAD_CALL *gpui_proc_thread_fn)(void *);

// 启动一个不等待的线程。成功返回 0。
static int gpui_proc_thread_start(gpui_proc_thread_fn fn, void *arg) {
#ifdef _WIN32
  uintptr_t handle = _beginthreadex(NULL, 0, fn, arg, 0, NULL);
  if (handle == 0) {
    return -1;
  }
  CloseHandle((HANDLE)handle);
  return 0;
#else
  pthread_attr_t attr;
  pthread_attr_init(&attr);
  pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
  pthread_t thread;
  int rc = pthread_create(&thread, &attr, fn, arg);
  pthread_attr_destroy(&attr);
  return rc;
#endif
}

// ---- 子进程对象 ----

// 写队列里的一段数据。
typedef struct gpui_proc_chunk {
  struct gpui_proc_chunk *next;
  size_t len;
  uint8_t data[];
} gpui_proc_chunk;

typedef struct gpui_proc gpui_proc;

#ifdef _WIN32
// 读线程的参数：读哪一根管道（0 输出，1 错误）。
typedef struct {
  gpui_proc *proc;
  int index;
} gpui_proc_reader_arg;
#endif

struct gpui_proc {
  int32_t pid;
  // 标准输出按长度分帧，而不是按行，见 gpui_proc_feed_frames
  int32_t frames;
  // 启动失败时的错误码（POSIX 是 errno，Windows 是 GetLastError），成功为 0
  int32_t error;
  // 写线程启动前归主线程，之后归写线程；GPUI_PROC_NO_FD 表示已关闭
  gpui_proc_fd stdin_fd;
  // 读线程用
  gpui_proc_fd stdout_fd;
  gpui_proc_fd stderr_fd;
  gpui_bg_stream *out;
  gpui_bg_stream *err;
#ifdef _WIN32
  // 进程句柄，对象释放时关闭，所以它存在期间进程号不会被复用
  HANDLE process;
  // 作业对象，NULL 表示没能放进作业
  HANDLE job;
  gpui_proc_reader_arg readers[2];
  // 还没读到结尾的输出管道数，由 gpui_proc_mutex 保护
  int32_t readers_open;
#endif
  // 以下由 gpui_proc_mutex 保护
  // 子进程退出后置 1，之后不再发信号。POSIX 上读线程等到子进程退出（还没回收，
  // pid 不会被复用）才置 1
  int32_t exited;
  // MoonBit 对象、读线程（Windows 两个）、写线程（启动后）各一份
  int32_t refs;
  // 写队列，写线程从头取
  gpui_proc_chunk *queue_head;
  gpui_proc_chunk *queue_tail;
  gpui_proc_cond write_cond;
  // 写线程已启动
  int32_t writer;
  // 不再接受写入；写线程写完队列后关闭标准输入
  int32_t closing;
  // 写失败时的错误码，之后的写入都报这个错
  int32_t write_error;
};

static void gpui_proc_fatal(const char *message) {
  fprintf(stderr, "Moonbow process: %s\n", message);
  abort();
}

static void gpui_proc_release(gpui_proc *p) {
  gpui_proc_lock();
  p->refs -= 1;
  int32_t free_it = p->refs == 0;
  gpui_proc_unlock();
  if (free_it) {
    gpui_proc_cond_destroy(&p->write_cond);
#ifdef _WIN32
    if (p->job != NULL) {
      CloseHandle(p->job);
    }
    if (p->process != NULL) {
      CloseHandle(p->process);
    }
#endif
    free(p);
  }
}

static void gpui_proc_signal(gpui_proc *p, int sig) {
  gpui_proc_lock();
  if (p->pid > 0 && !p->exited) {
#ifdef _WIN32
    UINT code = (UINT)(128 + sig);
    if (p->job != NULL) {
      TerminateJobObject(p->job, code);
    } else {
      TerminateProcess(p->process, code);
    }
#else
    kill(-(pid_t)p->pid, sig);
#endif
  }
  gpui_proc_unlock();
}

// 不再接受写入。写线程在跑时由它写完排队的数据再关闭标准输入，否则直接关闭。
static void gpui_proc_close_input(gpui_proc *p) {
  gpui_proc_fd fd = GPUI_PROC_NO_FD;
  gpui_proc_lock();
  if (!p->closing) {
    p->closing = 1;
    if (p->writer) {
      gpui_proc_cond_signal(&p->write_cond);
    } else {
      fd = p->stdin_fd;
      p->stdin_fd = GPUI_PROC_NO_FD;
    }
  }
  gpui_proc_unlock();
  if (gpui_proc_fd_valid(fd)) {
    gpui_proc_close_fd(fd);
  }
}

// MoonBit 释放子进程对象：关闭标准输入（排队的数据照样写完），子进程读到结尾。
// 不结束子进程：调用方可能只留着输出流，继续读到子进程退出。
static void gpui_proc_finalize(void *payload) {
  gpui_proc *p = *(gpui_proc **)payload;
  gpui_proc_close_input(p);
  gpui_proc_release(p);
}

// POSIX 由 MoonBit 遍历 PATH。Windows 的查找还要处理带引号的目录和批处理后缀，
// 直接复用启动时的解析器。
#ifndef _WIN32
MOONBIT_FFI_EXPORT int32_t gpui_proc_candidate(moonbit_bytes_t bytes) {
  const char *path = (const char *)bytes;
  struct stat st;
  return stat(path, &st) == 0 && S_ISREG(st.st_mode) && access(path, X_OK) == 0;
}
#endif

#ifdef _WIN32

// ---- Windows：启动 ----

// 可增长的 UTF-16 字符串，总是以 0 结尾。
typedef struct {
  wchar_t *data;
  size_t len;
  size_t cap;
} gpui_proc_wbuf;

static void gpui_proc_wbuf_push(gpui_proc_wbuf *b, const wchar_t *src, size_t n) {
  if (b->len + n + 1 > b->cap) {
    size_t cap = b->cap == 0 ? 256 : b->cap;
    while (cap < b->len + n + 1) {
      cap *= 2;
    }
    wchar_t *data = (wchar_t *)realloc(b->data, cap * sizeof(wchar_t));
    if (data == NULL) {
      gpui_proc_fatal("out of memory");
    }
    b->data = data;
    b->cap = cap;
  }
  if (n > 0) {
    memcpy(b->data + b->len, src, n * sizeof(wchar_t));
  }
  b->len += n;
  b->data[b->len] = 0;
}

static void gpui_proc_wbuf_push_char(gpui_proc_wbuf *b, wchar_t c) {
  gpui_proc_wbuf_push(b, &c, 1);
}

// UTF-8 转 UTF-16，返回 malloc 出来的、以 0 结尾的字符串；转换失败返回 NULL。
static wchar_t *gpui_proc_widen(const char *s) {
  int n = MultiByteToWideChar(CP_UTF8, 0, s, -1, NULL, 0);
  if (n <= 0) {
    return NULL;
  }
  wchar_t *w = (wchar_t *)malloc((size_t)n * sizeof(wchar_t));
  if (w == NULL) {
    gpui_proc_fatal("out of memory");
  }
  if (MultiByteToWideChar(CP_UTF8, 0, s, -1, w, n) <= 0) {
    free(w);
    return NULL;
  }
  return w;
}

// 批处理命令的参数始终包在引号里，禁用延迟展开，调用方已拒绝引号、% 和换行。
// 其它程序按 CommandLineToArgvW / MSVCRT 的规则转义。
static void gpui_proc_quote_arg(gpui_proc_wbuf *b, const wchar_t *arg, int batch) {
  if (batch) {
    gpui_proc_wbuf_push_char(b, L'"');
    gpui_proc_wbuf_push(b, arg, wcslen(arg));
    gpui_proc_wbuf_push_char(b, L'"');
    return;
  }
  if (arg[0] != 0 && wcspbrk(arg, L" \t\n\v\"") == NULL) {
    gpui_proc_wbuf_push(b, arg, wcslen(arg));
    return;
  }
  gpui_proc_wbuf_push_char(b, L'"');
  size_t backslashes = 0;
  for (const wchar_t *c = arg; *c != 0; c++) {
    if (*c == L'\\') {
      backslashes += 1;
      continue;
    }
    if (*c == L'"') {
      // 引号前面的反斜杠要加倍，引号本身再加一个反斜杠
      for (size_t i = 0; i < backslashes * 2 + 1; i++) {
        gpui_proc_wbuf_push_char(b, L'\\');
      }
      gpui_proc_wbuf_push_char(b, L'"');
    } else {
      for (size_t i = 0; i < backslashes; i++) {
        gpui_proc_wbuf_push_char(b, L'\\');
      }
      gpui_proc_wbuf_push_char(b, *c);
    }
    backslashes = 0;
  }
  // 结尾的反斜杠后面紧跟收尾的引号，同样要加倍
  for (size_t i = 0; i < backslashes * 2; i++) {
    gpui_proc_wbuf_push_char(b, L'\\');
  }
  gpui_proc_wbuf_push_char(b, L'"');
}

static int gpui_proc_is_file(const wchar_t *path) {
  DWORD attrs = GetFileAttributesW(path);
  return attrs != INVALID_FILE_ATTRIBUTES && (attrs & FILE_ATTRIBUTE_DIRECTORY) == 0;
}

// 目录（dir_len 个字符，可以为空）、名字、后缀拼成路径，返回 malloc 出来的字符串。
static wchar_t *gpui_proc_join(const wchar_t *dir, size_t dir_len, const wchar_t *name,
                               const wchar_t *suffix) {
  size_t name_len = wcslen(name);
  size_t suffix_len = wcslen(suffix);
  int sep = dir_len > 0 && dir[dir_len - 1] != L'\\' && dir[dir_len - 1] != L'/';
  size_t total = dir_len + (sep ? 1 : 0) + name_len + suffix_len + 1;
  wchar_t *path = (wchar_t *)malloc(total * sizeof(wchar_t));
  if (path == NULL) {
    gpui_proc_fatal("out of memory");
  }
  size_t at = 0;
  if (dir_len > 0) {
    memcpy(path, dir, dir_len * sizeof(wchar_t));
    at = dir_len;
  }
  if (sep) {
    path[at++] = L'\\';
  }
  memcpy(path + at, name, name_len * sizeof(wchar_t));
  at += name_len;
  if (suffix_len > 0) {
    memcpy(path + at, suffix, suffix_len * sizeof(wchar_t));
    at += suffix_len;
  }
  path[at] = 0;
  return path;
}

// 名字最后一段里有没有扩展名。
static int gpui_proc_has_extension(const wchar_t *name) {
  int dot = 0;
  for (const wchar_t *c = name; *c != 0; c++) {
    if (*c == L'\\' || *c == L'/') {
      dot = 0;
    } else if (*c == L'.') {
      dot = 1;
    }
  }
  return dot;
}

static const wchar_t *const gpui_proc_extensions[] = {L".com", L".exe", L".bat", L".cmd"};

// 在 dir 下找名为 name 的可执行文件：自带扩展名的先按原样找，再依次补扩展名。
// 找到返回 malloc 出来的完整路径，找不到返回 NULL。
static wchar_t *gpui_proc_probe(const wchar_t *dir, size_t dir_len, const wchar_t *name) {
  if (gpui_proc_has_extension(name)) {
    wchar_t *path = gpui_proc_join(dir, dir_len, name, L"");
    if (gpui_proc_is_file(path)) {
      return path;
    }
    free(path);
  }
  for (size_t i = 0; i < sizeof(gpui_proc_extensions) / sizeof(gpui_proc_extensions[0]); i++) {
    wchar_t *path = gpui_proc_join(dir, dir_len, name, gpui_proc_extensions[i]);
    if (gpui_proc_is_file(path)) {
      return path;
    }
    free(path);
  }
  return NULL;
}

// 和 posix_spawnp 一样：名字里带路径分隔符（或盘符）就直接用，否则按 PATH 查找。
// 不像 CreateProcess 那样先找当前目录。找不到时置 *error。
static wchar_t *gpui_proc_resolve(const wchar_t *name, int32_t *error) {
  if (wcspbrk(name, L"\\/:") != NULL) {
    wchar_t *path = gpui_proc_probe(L"", 0, name);
    if (path == NULL) {
      *error = (int32_t)ERROR_FILE_NOT_FOUND;
    }
    return path;
  }
  DWORD size = GetEnvironmentVariableW(L"PATH", NULL, 0);
  if (size > 0) {
    wchar_t *paths = (wchar_t *)malloc((size_t)size * sizeof(wchar_t));
    if (paths == NULL) {
      gpui_proc_fatal("out of memory");
    }
    DWORD got = GetEnvironmentVariableW(L"PATH", paths, size);
    if (got > 0 && got < size) {
      const wchar_t *dir = paths;
      for (;;) {
        const wchar_t *end = wcschr(dir, L';');
        const wchar_t *start = dir;
        size_t len = end != NULL ? (size_t)(end - dir) : wcslen(dir);
        // PATH 里的目录可以整个加引号
        if (len >= 2 && start[0] == L'"' && start[len - 1] == L'"') {
          start += 1;
          len -= 2;
        }
        if (len > 0) {
          wchar_t *path = gpui_proc_probe(start, len, name);
          if (path != NULL) {
            free(paths);
            return path;
          }
        }
        if (end == NULL) {
          break;
        }
        dir = end + 1;
      }
    }
    free(paths);
  }
  *error = (int32_t)ERROR_FILE_NOT_FOUND;
  return NULL;
}

MOONBIT_FFI_EXPORT int32_t gpui_proc_candidate(moonbit_bytes_t bytes) {
  wchar_t *name = gpui_proc_widen((const char *)bytes);
  if (name == NULL) return 0;
  int32_t error = 0;
  wchar_t *path = gpui_proc_resolve(name, &error);
  free(name);
  if (path == NULL) return 0;
  free(path);
  return 1;
}

static int gpui_proc_is_batch(const wchar_t *path) {
  size_t n = wcslen(path);
  return n >= 4 && (_wcsicmp(path + n - 4, L".bat") == 0 || _wcsicmp(path + n - 4, L".cmd") == 0);
}

// 创建子进程。成功返回 0，并填好 p 的 pid、process、job 和三个管道；失败返回
// GetLastError 的错误码（p 里的句柄都没有占用）。
static int32_t gpui_proc_launch(gpui_proc *p, char **argv, int32_t argc, const char *cwd) {
  int32_t error = 0;
  wchar_t *program = NULL;
  wchar_t *application = NULL;
  wchar_t *directory = NULL;
  wchar_t shell[MAX_PATH + 10];
  gpui_proc_wbuf command = {NULL, 0, 0};
  HANDLE in[2] = {NULL, NULL};
  HANDLE out[2] = {NULL, NULL};
  HANDLE err[2] = {NULL, NULL};
  HANDLE job = NULL;
  LPPROC_THREAD_ATTRIBUTE_LIST attrs = NULL;
  int attrs_ready = 0;
  int batch = 0;
  int started = 0;
  SECURITY_ATTRIBUTES sa;
  STARTUPINFOEXW si;
  PROCESS_INFORMATION pi;
  SIZE_T attrs_size = 0;
  HANDLE inherit[3];

  ZeroMemory(&pi, sizeof(pi));
  ZeroMemory(&si, sizeof(si));

  program = gpui_proc_widen(argv[0]);
  if (program == NULL) {
    error = (int32_t)ERROR_NO_UNICODE_TRANSLATION;
    goto done;
  }
  application = gpui_proc_resolve(program, &error);
  if (application == NULL) {
    goto done;
  }
  batch = gpui_proc_is_batch(application);

  // 显式调用系统 cmd.exe。/s /c 去掉最外层引号，保留脚本名和每个参数的引号。
  if (batch) {
    if (wcspbrk(application, L"\"%\r\n") != NULL) {
      error = (int32_t)ERROR_BAD_ARGUMENTS;
      goto done;
    }
    UINT len = GetSystemDirectoryW(shell, MAX_PATH);
    if (len == 0 || len >= MAX_PATH) {
      error = len == 0 ? (int32_t)GetLastError() : ERROR_INSUFFICIENT_BUFFER;
      goto done;
    }
    memcpy(shell + len, L"\\cmd.exe", sizeof(L"\\cmd.exe"));
    const wchar_t prefix[] = L"cmd.exe /d /v:off /s /c \"";
    gpui_proc_wbuf_push(&command, prefix, sizeof(prefix) / sizeof(wchar_t) - 1);
  }
  gpui_proc_quote_arg(&command, batch ? application : program, batch);
  for (int32_t i = 1; i < argc; i++) {
    wchar_t *arg = gpui_proc_widen(argv[i]);
    if (arg == NULL) {
      error = (int32_t)ERROR_NO_UNICODE_TRANSLATION;
      goto done;
    }
    if (batch && wcspbrk(arg, L"\"%\r\n") != NULL) {
      free(arg);
      error = (int32_t)ERROR_BAD_ARGUMENTS;
      goto done;
    }
    gpui_proc_wbuf_push_char(&command, L' ');
    gpui_proc_quote_arg(&command, arg, batch);
    free(arg);
  }
  if (batch) gpui_proc_wbuf_push_char(&command, L'"');
  if (cwd != NULL) {
    directory = gpui_proc_widen(cwd);
    if (directory == NULL) {
      error = (int32_t)ERROR_NO_UNICODE_TRANSLATION;
      goto done;
    }
  }

  // 管道：子进程那一端可继承，本进程这一端不可继承
  sa.nLength = sizeof(sa);
  sa.lpSecurityDescriptor = NULL;
  sa.bInheritHandle = TRUE;
  if (!CreatePipe(&in[0], &in[1], &sa, 64 * 1024) ||
      !SetHandleInformation(in[1], HANDLE_FLAG_INHERIT, 0) ||
      !CreatePipe(&out[0], &out[1], &sa, 64 * 1024) ||
      !SetHandleInformation(out[0], HANDLE_FLAG_INHERIT, 0) ||
      !CreatePipe(&err[0], &err[1], &sa, 64 * 1024) ||
      !SetHandleInformation(err[0], HANDLE_FLAG_INHERIT, 0)) {
    error = (int32_t)GetLastError();
    goto done;
  }

  // 只让子进程继承这三个句柄，不会带上本进程里的其他可继承句柄
  InitializeProcThreadAttributeList(NULL, 1, 0, &attrs_size);
  attrs = (LPPROC_THREAD_ATTRIBUTE_LIST)malloc(attrs_size);
  if (attrs == NULL) {
    gpui_proc_fatal("out of memory");
  }
  if (!InitializeProcThreadAttributeList(attrs, 1, 0, &attrs_size)) {
    error = (int32_t)GetLastError();
    free(attrs);
    attrs = NULL;
    goto done;
  }
  attrs_ready = 1;
  inherit[0] = in[0];
  inherit[1] = out[1];
  inherit[2] = err[1];
  if (!UpdateProcThreadAttribute(attrs, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST, inherit,
                                 sizeof(inherit), NULL, NULL)) {
    error = (int32_t)GetLastError();
    goto done;
  }

  si.StartupInfo.cb = sizeof(si);
  si.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
  si.StartupInfo.hStdInput = in[0];
  si.StartupInfo.hStdOutput = out[1];
  si.StartupInfo.hStdError = err[1];
  si.lpAttributeList = attrs;

  // 放不进作业对象不算失败：之后 kill 只结束子进程
  job = CreateJobObjectW(NULL, NULL);

  // 挂起启动：放进作业对象之前子进程不能跑，不然它启动的孙进程会漏出作业。
  // CREATE_NO_WINDOW：窗口程序启动控制台程序时不弹控制台窗口
  if (!CreateProcessW(batch ? shell : application, command.data, NULL, NULL, TRUE,
                      EXTENDED_STARTUPINFO_PRESENT | CREATE_SUSPENDED | CREATE_NO_WINDOW, NULL,
                      directory, &si.StartupInfo, &pi)) {
    error = (int32_t)GetLastError();
    goto done;
  }
  started = 1;
  if (job != NULL && !AssignProcessToJobObject(job, pi.hProcess)) {
    CloseHandle(job);
    job = NULL;
  }
  if (ResumeThread(pi.hThread) == (DWORD)-1) {
    error = (int32_t)GetLastError();
    TerminateProcess(pi.hProcess, 1);
    goto done;
  }

  p->pid = (int32_t)pi.dwProcessId;
  p->process = pi.hProcess;
  pi.hProcess = NULL;
  p->job = job;
  job = NULL;
  p->stdin_fd = in[1];
  in[1] = NULL;
  p->stdout_fd = out[0];
  out[0] = NULL;
  p->stderr_fd = err[0];
  err[0] = NULL;

done:
  if (started) {
    CloseHandle(pi.hThread);
    if (pi.hProcess != NULL) {
      CloseHandle(pi.hProcess);
    }
  }
  if (job != NULL) {
    CloseHandle(job);
  }
  if (attrs_ready) {
    DeleteProcThreadAttributeList(attrs);
  }
  free(attrs);
  // 子进程那三端本进程用不着了；失败时本进程这三端也要关掉
  if (in[0] != NULL) CloseHandle(in[0]);
  if (in[1] != NULL) CloseHandle(in[1]);
  if (out[0] != NULL) CloseHandle(out[0]);
  if (out[1] != NULL) CloseHandle(out[1]);
  if (err[0] != NULL) CloseHandle(err[0]);
  if (err[1] != NULL) CloseHandle(err[1]);
  free(command.data);
  free(directory);
  free(application);
  free(program);
  return error;
}

#else

// ---- POSIX：启动 ----

// 创建管道，两端都不会被 exec 继承（dup2 到子进程 0、1、2 号描述符时这个标记会被
// 清掉），不然同时启动的其他子进程会拿着这些管道，本进程的读端永远等不到结尾。
static int gpui_proc_pipe(int fds[2]) {
#ifdef __linux__
  return pipe2(fds, O_CLOEXEC);
#else
  if (pipe(fds) != 0) {
    return -1;
  }
  fcntl(fds[0], F_SETFD, FD_CLOEXEC);
  fcntl(fds[1], F_SETFD, FD_CLOEXEC);
  return 0;
#endif
}

static void gpui_proc_close_pair(int fds[2]) {
  if (fds[0] >= 0) {
    close(fds[0]);
  }
  if (fds[1] >= 0) {
    close(fds[1]);
  }
}

// 创建子进程。成功返回 0，并填好 p 的 pid 和三个管道；失败返回 errno。
static int32_t gpui_proc_launch(gpui_proc *p, char **argv, int32_t argc, const char *cwd) {
  (void)argc;
  int in[2] = {-1, -1}, out[2] = {-1, -1}, err[2] = {-1, -1};
  if (gpui_proc_pipe(in) != 0 || gpui_proc_pipe(out) != 0 || gpui_proc_pipe(err) != 0) {
    int32_t error = errno;
    gpui_proc_close_pair(in);
    gpui_proc_close_pair(out);
    gpui_proc_close_pair(err);
    return error;
  }

  posix_spawn_file_actions_t actions;
  posix_spawn_file_actions_init(&actions);
  posix_spawn_file_actions_adddup2(&actions, in[0], 0);
  posix_spawn_file_actions_adddup2(&actions, out[1], 1);
  posix_spawn_file_actions_adddup2(&actions, err[1], 2);
  int rc = 0;
  if (cwd != NULL) {
#if defined(__ANDROID__) || defined(__OHOS__) || TARGET_OS_IPHONE
    // kit 的桌面菜单依赖进程包。移动 SDK 不提供切换子进程工作目录的扩展。
    rc = ENOTSUP;
#else
    rc = posix_spawn_file_actions_addchdir_np(&actions, cwd);
#endif
  }
  posix_spawnattr_t attr;
  posix_spawnattr_init(&attr);
  short flags = POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF;
#ifdef POSIX_SPAWN_CLOEXEC_DEFAULT
  flags |= POSIX_SPAWN_CLOEXEC_DEFAULT;
#endif
  posix_spawnattr_setflags(&attr, flags);
  posix_spawnattr_setpgroup(&attr, 0);
  sigset_t mask;
  sigemptyset(&mask);
  posix_spawnattr_setsigmask(&attr, &mask);
  sigset_t defaults;
  sigemptyset(&defaults);
  sigaddset(&defaults, SIGPIPE);
  posix_spawnattr_setsigdefault(&attr, &defaults);

  pid_t pid = -1;
  if (rc == 0) rc = posix_spawnp(&pid, argv[0], &actions, &attr, argv, environ);
  posix_spawn_file_actions_destroy(&actions);
  posix_spawnattr_destroy(&attr);
  close(in[0]);
  close(out[1]);
  close(err[1]);
  if (rc != 0) {
    close(in[1]);
    close(out[0]);
    close(err[0]);
    return rc;
  }
  // 子进程退出后再写标准输入，不要让 SIGPIPE 结束本进程
#ifdef F_SETNOSIGPIPE
  fcntl(in[1], F_SETNOSIGPIPE, 1);
#else
  signal(SIGPIPE, SIG_IGN);
#endif
  p->pid = (int32_t)pid;
  p->stdin_fd = in[1];
  p->stdout_fd = out[0];
  p->stderr_fd = err[0];
  return 0;
}

#endif

// `argv` 是 `argc` 个以 0 结尾的 UTF-8 字符串首尾相接；`cwd` 为空表示不切换
// 目录，否则同样以 0 结尾；`frames` 表示标准输出按长度分帧。总是返回对象，失败时 gpui_proc_errno
// 不为 0。
MOONBIT_FFI_EXPORT void *gpui_proc_spawn(moonbit_bytes_t argv_bytes, int32_t argc,
                                         moonbit_bytes_t cwd, int32_t frames) {
  gpui_proc **payload =
      (gpui_proc **)moonbit_make_external_object(gpui_proc_finalize, sizeof(gpui_proc *));
  gpui_proc *p = (gpui_proc *)calloc(1, sizeof(gpui_proc));
  if (p == NULL) {
    gpui_proc_fatal("out of memory");
  }
  p->pid = -1;
  p->stdin_fd = GPUI_PROC_NO_FD;
  p->stdout_fd = GPUI_PROC_NO_FD;
  p->stderr_fd = GPUI_PROC_NO_FD;
  p->refs = 1;
  p->frames = frames;
  gpui_proc_cond_init(&p->write_cond);
  *payload = p;

  char **argv = (char **)calloc((size_t)argc + 1, sizeof(char *));
  if (argv == NULL) {
    gpui_proc_fatal("out of memory");
  }
  char *cursor = (char *)argv_bytes;
  for (int32_t i = 0; i < argc; i++) {
    argv[i] = cursor;
    cursor += strlen(cursor) + 1;
  }

  int32_t error =
      gpui_proc_launch(p, argv, argc, Moonbit_array_length(cwd) > 0 ? (const char *)cwd : NULL);
  free(argv);
  if (error != 0) {
    p->error = error;
    return payload;
  }
  p->out = gpui_bg_stream_create();
  p->err = gpui_bg_stream_create();
  return payload;
}

MOONBIT_FFI_EXPORT int32_t gpui_proc_errno(void *object) {
  return (*(gpui_proc **)object)->error;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t gpui_proc_strerror(int32_t error) {
#ifdef _WIN32
  wchar_t *message = NULL;
  DWORD n = FormatMessageW(
      FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS,
      NULL, (DWORD)error, 0, (LPWSTR)&message, 0, NULL);
  while (n > 0 && (message[n - 1] == L'\r' || message[n - 1] == L'\n' || message[n - 1] == L' ')) {
    n -= 1;
  }
  int len = n > 0 ? WideCharToMultiByte(CP_UTF8, 0, message, (int)n, NULL, 0, NULL, NULL) : 0;
  moonbit_bytes_t bytes;
  if (len > 0) {
    bytes = moonbit_make_bytes(len, 0);
    WideCharToMultiByte(CP_UTF8, 0, message, (int)n, (char *)bytes, len, NULL, NULL);
  } else {
    char fallback[48];
    int fallback_len = snprintf(fallback, sizeof(fallback), "error %lu", (unsigned long)error);
    bytes = moonbit_make_bytes(fallback_len, 0);
    memcpy(bytes, fallback, (size_t)fallback_len);
  }
  if (message != NULL) {
    LocalFree(message);
  }
  return bytes;
#else
  const char *message = strerror(error);
  size_t len = strlen(message);
  moonbit_bytes_t bytes = moonbit_make_bytes((int32_t)len, 0);
  memcpy(bytes, message, len);
  return bytes;
#endif
}

MOONBIT_FFI_EXPORT void *gpui_proc_stdout(void *object) {
  return gpui_bg_stream_object((*(gpui_proc **)object)->out);
}

MOONBIT_FFI_EXPORT void *gpui_proc_stderr(void *object) {
  return gpui_bg_stream_object((*(gpui_proc **)object)->err);
}

MOONBIT_FFI_EXPORT int32_t gpui_proc_pid(void *object) {
  return (*(gpui_proc **)object)->pid;
}

// ---- 读线程 ----

typedef struct {
  uint8_t *data;
  size_t len;
  size_t cap;
  // [0, scanned) 里没有换行符
  size_t scanned;
  // 按帧读时用：正在收的帧、下一个字节写到哪里、还差多少；没有正在收的帧时，已经读到的长度
  gpui_bg_message *frame;
  uint8_t *write;
  size_t rest;
  uint8_t header[4];
  int header_len;
  // 帧的长度无效，之后的输出丢弃
  int broken;
} gpui_proc_buffer;

static void gpui_proc_buffer_append(gpui_proc_buffer *b, const uint8_t *src, size_t n) {
  if (b->len + n > b->cap) {
    size_t cap = b->cap == 0 ? 4096 : b->cap;
    while (cap < b->len + n) {
      cap *= 2;
    }
    uint8_t *data = (uint8_t *)realloc(b->data, cap);
    if (data == NULL) {
      gpui_proc_fatal("out of memory");
    }
    b->data = data;
    b->cap = cap;
  }
  memcpy(b->data + b->len, src, n);
  b->len += n;
}

// 推送一行，去掉行尾的 \r（\r\n 换行）。
static void gpui_proc_push_line(gpui_bg_stream *stream, const uint8_t *line, size_t len) {
  if (len > 0 && line[len - 1] == '\r') {
    len -= 1;
  }
  gpui_bg_stream_push(stream, line, len);
}

// 推送缓冲区里所有完整的行，剩下不完整的一行移到开头。
static void gpui_proc_emit_lines(gpui_bg_stream *stream, gpui_proc_buffer *b) {
  size_t start = 0;
  for (size_t i = b->scanned; i < b->len; i++) {
    if (b->data[i] == '\n') {
      gpui_proc_push_line(stream, b->data + start, i - start);
      start = i + 1;
    }
  }
  if (start > 0) {
    memmove(b->data, b->data + start, b->len - start);
    b->len -= start;
  }
  b->scanned = b->len;
}

// 读到 n 个字节：拼成帧（四个字节的小端长度，后面是内容），收满一帧就推送。内容按长度一次分配好，
// 不走上面逐步变大的缓冲区：macOS 上反复 realloc 大块内存，占用会一直涨。
static void gpui_proc_feed_frames(gpui_bg_stream *stream, gpui_proc_buffer *b, const uint8_t *src,
                                  size_t n) {
  while (n > 0 && !b->broken) {
    if (b->frame == NULL) {
      b->header[b->header_len++] = *src++;
      n -= 1;
      if (b->header_len < 4) {
        continue;
      }
      b->header_len = 0;
      b->rest = (size_t)b->header[0] | ((size_t)b->header[1] << 8) | ((size_t)b->header[2] << 16) |
                ((size_t)b->header[3] << 24);
      if (b->rest > INT32_MAX) {
        // 放不进 `Bytes`，后面的内容也对不上了
        b->broken = 1;
        return;
      }
      b->frame = gpui_bg_message_new(b->rest);
      b->write = gpui_bg_message_data(b->frame);
    } else {
      size_t take = n < b->rest ? n : b->rest;
      memcpy(b->write, src, take);
      b->write += take;
      b->rest -= take;
      src += take;
      n -= take;
    }
    if (b->rest == 0) {
      gpui_bg_stream_push_message(stream, b->frame);
      b->frame = NULL;
    }
  }
}

// 读到 n 个字节：加进缓冲区，推送其中完整的行或帧。
static void gpui_proc_feed(gpui_bg_stream *stream, gpui_proc_buffer *b, int frames,
                           const uint8_t *src, size_t n) {
  if (frames) {
    gpui_proc_feed_frames(stream, b, src, n);
    return;
  }
  gpui_proc_buffer_append(b, src, n);
  gpui_proc_emit_lines(stream, b);
}

// 管道读到结尾：结尾没有换行的最后一行也送出，不完整的帧丢掉，释放缓冲区。
static void gpui_proc_feed_end(gpui_bg_stream *stream, gpui_proc_buffer *b, int frames) {
  if (b->len > 0 && !frames) {
    gpui_proc_push_line(stream, b->data, b->len);
  }
  if (b->frame != NULL) {
    gpui_bg_message_free(b->frame);
    b->frame = NULL;
  }
  free(b->data);
  b->data = NULL;
}

#define GPUI_PROC_CHUNK_SIZE (64 * 1024)

// 两个管道都读到结尾之后：等子进程退出，以退出状态结束两个流。
static void gpui_proc_finish(gpui_proc *p) {
  int32_t code = -1;
#ifdef _WIN32
  WaitForSingleObject(p->process, INFINITE);
  gpui_proc_lock();
  p->exited = 1;
  gpui_proc_unlock();
  DWORD status = 0;
  if (GetExitCodeProcess(p->process, &status)) {
    code = (int32_t)status;
  }
#else
  // 先等子进程退出但不回收：标记之前它的 pid 不会被复用，kill 不会发错进程
  siginfo_t info;
  while (waitid(P_PID, (id_t)p->pid, &info, WEXITED | WNOWAIT) < 0 && errno == EINTR) {
  }
  gpui_proc_lock();
  p->exited = 1;
  gpui_proc_unlock();
  int status = 0;
  pid_t r;
  do {
    r = waitpid((pid_t)p->pid, &status, 0);
  } while (r < 0 && errno == EINTR);
  if (r >= 0) {
    if (WIFEXITED(status)) {
      code = WEXITSTATUS(status);
    } else if (WIFSIGNALED(status)) {
      code = 128 + WTERMSIG(status);
    }
  }
#endif
  gpui_bg_stream_finish(p->out, code);
  gpui_bg_stream_finish(p->err, code);
}

#ifdef _WIN32

// 读一根管道（输出或错误）到结尾。后读完的那个线程等子进程退出并结束两个流。
static gpui_proc_thread_result GPUI_PROC_THREAD_CALL gpui_proc_reader(void *arg) {
  gpui_proc_reader_arg *reader = (gpui_proc_reader_arg *)arg;
  gpui_proc *p = reader->proc;
  HANDLE pipe = reader->index == 0 ? p->stdout_fd : p->stderr_fd;
  gpui_bg_stream *stream = reader->index == 0 ? p->out : p->err;
  int frames = reader->index == 0 && p->frames;
  gpui_proc_buffer buffer;
  memset(&buffer, 0, sizeof(buffer));
  uint8_t *chunk = (uint8_t *)malloc(GPUI_PROC_CHUNK_SIZE);
  if (chunk == NULL) {
    gpui_proc_fatal("out of memory");
  }
  for (;;) {
    DWORD n = 0;
    // 写端全部关闭后 ReadFile 失败（ERROR_BROKEN_PIPE），就是读到了结尾
    if (!ReadFile(pipe, chunk, GPUI_PROC_CHUNK_SIZE, &n, NULL)) {
      break;
    }
    // 对端写了 0 字节也会让 ReadFile 返回，不是结尾
    if (n > 0) {
      gpui_proc_feed(stream, &buffer, frames, chunk, (size_t)n);
    }
  }
  gpui_proc_feed_end(stream, &buffer, frames);
  free(chunk);
  CloseHandle(pipe);

  gpui_proc_lock();
  p->readers_open -= 1;
  int32_t last = p->readers_open == 0;
  gpui_proc_unlock();
  if (last) {
    gpui_proc_finish(p);
  }
  gpui_proc_release(p);
  GPUI_PROC_THREAD_EXIT;
}

#else

static gpui_proc_thread_result GPUI_PROC_THREAD_CALL gpui_proc_reader(void *arg) {
  gpui_proc *p = (gpui_proc *)arg;
  gpui_bg_stream *streams[2] = {p->out, p->err};
  gpui_proc_buffer buffers[2];
  memset(buffers, 0, sizeof(buffers));
  struct pollfd fds[2] = {{p->stdout_fd, POLLIN, 0}, {p->stderr_fd, POLLIN, 0}};
  int open = 2;
  uint8_t *chunk = (uint8_t *)malloc(GPUI_PROC_CHUNK_SIZE);
  if (chunk == NULL) {
    gpui_proc_fatal("out of memory");
  }
  while (open > 0) {
    if (poll(fds, 2, -1) < 0) {
      if (errno == EINTR) {
        continue;
      }
      break;
    }
    for (int i = 0; i < 2; i++) {
      if (fds[i].fd < 0 || fds[i].revents == 0) {
        continue;
      }
      ssize_t n = read(fds[i].fd, chunk, GPUI_PROC_CHUNK_SIZE);
      if (n > 0) {
        gpui_proc_feed(streams[i], &buffers[i], i == 0 && p->frames, chunk, (size_t)n);
      } else if (n == 0 || (errno != EINTR && errno != EAGAIN)) {
        gpui_proc_feed_end(streams[i], &buffers[i], i == 0 && p->frames);
        close(fds[i].fd);
        fds[i].fd = -1;
        open -= 1;
      }
    }
  }
  for (int i = 0; i < 2; i++) {
    if (fds[i].fd >= 0) {
      close(fds[i].fd);
    }
    gpui_bg_message_free(buffers[i].frame);
    free(buffers[i].data);
  }
  free(chunk);

  gpui_proc_finish(p);
  gpui_proc_release(p);
  GPUI_PROC_THREAD_EXIT;
}

#endif

// 启动读线程。只能在 gpui_proc_stdout / gpui_proc_stderr 之后调用一次。
MOONBIT_FFI_EXPORT void gpui_proc_start(void *object) {
  gpui_proc *p = *(gpui_proc **)object;
#ifdef _WIN32
  p->readers[0].proc = p;
  p->readers[0].index = 0;
  p->readers[1].proc = p;
  p->readers[1].index = 1;
  gpui_proc_lock();
  p->refs += 2;
  p->readers_open = 2;
  gpui_proc_unlock();
  for (int i = 0; i < 2; i++) {
    if (gpui_proc_thread_start(gpui_proc_reader, &p->readers[i]) != 0) {
      gpui_proc_fatal("thread creation failed");
    }
  }
#else
  gpui_proc_lock();
  p->refs += 1;
  gpui_proc_unlock();
  if (gpui_proc_thread_start(gpui_proc_reader, p) != 0) {
    gpui_proc_fatal("thread creation failed");
  }
#endif
}

// ---- 写线程 ----

// 把 `data` 全部写进 `fd`，阻塞到写完。成功返回 0，否则返回错误码。
static int32_t gpui_proc_write_all(gpui_proc_fd fd, const uint8_t *data, size_t len) {
  size_t done = 0;
  while (done < len) {
#ifdef _WIN32
    size_t rest = len - done;
    DWORD want = rest > 0x10000000 ? 0x10000000 : (DWORD)rest;
    DWORD n = 0;
    if (!WriteFile(fd, data + done, want, &n, NULL)) {
      return (int32_t)GetLastError();
    }
    done += (size_t)n;
#else
    ssize_t n = write(fd, data + done, len - done);
    if (n < 0) {
      if (errno == EINTR) {
        continue;
      }
      return errno;
    }
    done += (size_t)n;
#endif
  }
  return 0;
}

// 按顺序写队列里的数据，直到关闭标准输入（队列写完后）或写失败（丢掉剩下的）。
static gpui_proc_thread_result GPUI_PROC_THREAD_CALL gpui_proc_writer(void *arg) {
  gpui_proc *p = (gpui_proc *)arg;
  gpui_proc_lock();
  gpui_proc_fd fd = p->stdin_fd;
  for (;;) {
    while (p->queue_head == NULL && !p->closing) {
      gpui_proc_cond_wait(&p->write_cond);
    }
    gpui_proc_chunk *chunk = p->queue_head;
    if (chunk == NULL) {
      break;
    }
    p->queue_head = chunk->next;
    if (p->queue_head == NULL) {
      p->queue_tail = NULL;
    }
    gpui_proc_unlock();
    int32_t error = gpui_proc_write_all(fd, chunk->data, chunk->len);
    free(chunk);
    gpui_proc_lock();
    if (error != 0) {
      p->write_error = error;
      while (p->queue_head != NULL) {
        gpui_proc_chunk *next = p->queue_head->next;
        free(p->queue_head);
        p->queue_head = next;
      }
      p->queue_tail = NULL;
      break;
    }
  }
  p->stdin_fd = GPUI_PROC_NO_FD;
  gpui_proc_unlock();
  gpui_proc_close_fd(fd);
  gpui_proc_release(p);
  GPUI_PROC_THREAD_EXIT;
}

// ---- 主线程上的操作 ----

// 把 `data` 复制进写队列，由写线程按顺序写进标准输入，不等待。标准输入已经
// 关闭、之前的写入失败或子进程已经退出时不写，返回错误码；否则返回 0。
MOONBIT_FFI_EXPORT int32_t gpui_proc_write(void *object, moonbit_bytes_t data) {
  gpui_proc *p = *(gpui_proc **)object;
  size_t len = (size_t)Moonbit_array_length(data);
  gpui_proc_chunk *chunk = (gpui_proc_chunk *)malloc(sizeof(gpui_proc_chunk) + len);
  if (chunk == NULL) {
    gpui_proc_fatal("out of memory");
  }
  chunk->next = NULL;
  chunk->len = len;
  memcpy(chunk->data, data, len);
  gpui_proc_lock();
  int32_t error = p->write_error != 0 ? p->write_error
                  : p->closing        ? GPUI_PROC_ERR_CLOSED
                  : p->exited         ? GPUI_PROC_ERR_EXITED
                                      : 0;
  if (error == 0) {
    if (p->queue_tail != NULL) {
      p->queue_tail->next = chunk;
    } else {
      p->queue_head = chunk;
    }
    p->queue_tail = chunk;
    chunk = NULL;
    if (p->writer) {
      gpui_proc_cond_signal(&p->write_cond);
    } else {
      p->writer = 1;
      p->refs += 1;
      if (gpui_proc_thread_start(gpui_proc_writer, p) != 0) {
        gpui_proc_fatal("thread creation failed");
      }
    }
  }
  gpui_proc_unlock();
  free(chunk);
  return error;
}

MOONBIT_FFI_EXPORT void gpui_proc_close_stdin(void *object) {
  gpui_proc_close_input(*(gpui_proc **)object);
}

// 向子进程所在的进程组（Windows 是作业对象）发送 `sig`。Windows 没有信号，
// 用 128 + `sig` 当退出码结束整个作业。
MOONBIT_FFI_EXPORT void gpui_proc_kill(void *object, int32_t sig) {
  gpui_proc_signal(*(gpui_proc **)object, sig);
}

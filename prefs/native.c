// 设置文件的读写。
//
// 主线程把整份内容的快照交给 store->pending，后面的快照替换还没写的，写盘任务每次只写最新
// 的一份。先写临时文件，刷到磁盘后再改名，断电或崩溃时留下的要么是旧内容要么是新内容。写
// 失败的快照放回 pending，下次再试。进程正常退出时（atexit）在主线程上写完剩下的。
//
// 几个进程同时写同一个文件时各写各的临时文件，最后改名的那份生效。

#include "../paths/os.h"
#include "../background/background.h"

#ifdef _WIN32

typedef SRWLOCK prefs_lock;
#define PREFS_LOCK_INIT SRWLOCK_INIT
static void lock_init(prefs_lock *lock) { InitializeSRWLock(lock); }
static void lock(prefs_lock *lock) { AcquireSRWLockExclusive(lock); }
static void unlock(prefs_lock *lock) { ReleaseSRWLockExclusive(lock); }

#else

#include <dirent.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <sys/stat.h>
#include <unistd.h>

typedef pthread_mutex_t prefs_lock;
#define PREFS_LOCK_INIT PTHREAD_MUTEX_INITIALIZER
static void lock_init(prefs_lock *lock) { pthread_mutex_init(lock, NULL); }
static void lock(prefs_lock *lock) { pthread_mutex_lock(lock); }
static void unlock(prefs_lock *lock) { pthread_mutex_unlock(lock); }

#endif

typedef struct store {
  struct store *next;
  // 写盘期间持有，同一个文件的写入排队进行
  prefs_lock writing;
  os_char *path, *backup, *temp;
  // 以下由 state_lock 保护，主线程不会因为等写盘而卡住
  uint8_t *pending;
  size_t len;
  // 有还没开始的写盘任务
  int32_t queued;
} store;

static prefs_lock state_lock = PREFS_LOCK_INIT;
// 只在主线程上增加，不释放
static store *stores;
// 测试用：实际写了几次文件
static int32_t write_count;

// ---- 文件操作，返回系统错误码，0 是成功 ----

#ifdef _WIN32

static int32_t read_file(const wchar_t *path, uint8_t **data, size_t *len) {
  HANDLE file = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                            NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
  if (file == INVALID_HANDLE_VALUE) {
    DWORD error = GetLastError();
    return error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND ? -1 : (int32_t)error;
  }
  LARGE_INTEGER size;
  DWORD error = GetFileSizeEx(file, &size) ? 0 : GetLastError();
  if (!error && size.QuadPart > INT32_MAX) error = ERROR_FILE_TOO_LARGE;
  if (!error) {
    *data = os_alloc((size_t)size.QuadPart + 1);
    DWORD n = 0;
    if (!ReadFile(file, *data, (DWORD)size.QuadPart, &n, NULL)) error = GetLastError();
    *len = n;
  }
  CloseHandle(file);
  return (int32_t)error;
}

static int32_t rename_file(const wchar_t *from, const wchar_t *to) {
  return MoveFileExW(from, to, MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH) ? 0 : (int32_t)GetLastError();
}

static int32_t write_file(store *s, const uint8_t *data, size_t len) {
  HANDLE file = CreateFileW(s->temp, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
  if (file == INVALID_HANDLE_VALUE) return (int32_t)GetLastError();
  DWORD error = 0, n = 0;
  // 快照来自 MoonBit 的 Bytes，长度不超过 INT32_MAX；磁盘文件的同步写入不会只写一部分
  if (!WriteFile(file, data, (DWORD)len, &n, NULL) || !FlushFileBuffers(file)) error = GetLastError();
  CloseHandle(file);
  if (!error) error = (DWORD)rename_file(s->temp, s->path);
  if (error) DeleteFileW(s->temp);
  return (int32_t)error;
}

// 名字是 `<文件名>.<进程号>.tmp`。别的进程正在写的文件是独占打开的，删不掉。
static void remove_stale_temps(store *s) {
  size_t len = wcslen(s->path);
  wchar_t *pattern = os_alloc((len + 7) * sizeof(wchar_t));
  memcpy(pattern, s->path, len * sizeof(wchar_t));
  memcpy(pattern + len, L".*.tmp", 7 * sizeof(wchar_t));
  const wchar_t *slash = wcsrchr(s->path, L'/');
  size_t dir = slash ? (size_t)(slash - s->path) + 1 : 0;
  WIN32_FIND_DATAW entry;
  HANDLE find = FindFirstFileW(pattern, &entry);
  if (find != INVALID_HANDLE_VALUE) {
    do {
      size_t name = wcslen(entry.cFileName);
      wchar_t *path = os_alloc((dir + name + 1) * sizeof(wchar_t));
      memcpy(path, s->path, dir * sizeof(wchar_t));
      memcpy(path + dir, entry.cFileName, name * sizeof(wchar_t));
      DeleteFileW(path);
      free(path);
    } while (FindNextFileW(find, &entry));
    FindClose(find);
  }
  free(pattern);
}

static unsigned long process_id(void) { return GetCurrentProcessId(); }

#else

static int32_t read_file(const char *path, uint8_t **data, size_t *len) {
  int file = open(path, O_RDONLY | O_CLOEXEC);
  if (file < 0) return errno == ENOENT ? -1 : errno;
  struct stat info;
  int error = fstat(file, &info) == 0 ? 0 : errno;
  if (!error && info.st_size > INT32_MAX) error = EFBIG;
  if (!error) {
    *data = os_alloc((size_t)info.st_size + 1);
    while (*len < (size_t)info.st_size) {
      ssize_t n = read(file, *data + *len, (size_t)info.st_size - *len);
      if (n < 0 && errno == EINTR) continue;
      if (n < 0) error = errno;
      if (n <= 0) break;
      *len += (size_t)n;
    }
    // 目录的大小可能是 0，读一次才知道不是文件
    if (!error && !S_ISREG(info.st_mode)) error = S_ISDIR(info.st_mode) ? EISDIR : EINVAL;
  }
  close(file);
  return error;
}

static int32_t rename_file(const char *from, const char *to) { return rename(from, to) == 0 ? 0 : errno; }

static int sync_file(int file) {
#ifdef __APPLE__
  // Apple 平台的 fsync 不等磁盘自己的缓存写完。文件系统不支持时退回 fsync
  if (fcntl(file, F_FULLFSYNC) == 0) return 0;
#endif
  return fsync(file);
}

static int32_t write_file(store *s, const uint8_t *data, size_t len) {
  int file = open(s->temp, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
  if (file < 0) return errno;
  int error = 0;
  while (len > 0 && !error) {
    ssize_t n = write(file, data, len);
    if (n >= 0) {
      data += n;
      len -= (size_t)n;
    } else if (errno != EINTR) {
      error = errno;
    }
  }
  if (!error && sync_file(file) != 0) error = errno;
  if (close(file) != 0 && !error) error = errno;
  if (!error) error = rename_file(s->temp, s->path);
  if (error) {
    unlink(s->temp);
    return error;
  }
  // 改名记在目录里，也要刷下去。这时新内容已经生效，刷目录失败不算写入失败
  char *slash = strrchr(s->temp, '/');
  if (slash != NULL) {
    *slash = 0;
    int dir = open(slash == s->temp ? "/" : s->temp, O_RDONLY | O_CLOEXEC);
    *slash = '/';
    if (dir >= 0) {
      fsync(dir);
      close(dir);
    }
  }
  return 0;
}

// 名字是 `<文件名>.<进程号>.tmp`，进程已经不在的才删。
static void remove_stale_temps(store *s) {
  char *slash = strrchr(s->path, '/');
  if (slash == NULL) return;
  const char *name = slash + 1;
  size_t len = strlen(name);
  *slash = 0;
  DIR *dir = opendir(slash == s->path ? "/" : s->path);
  *slash = '/';
  if (dir == NULL) return;
  struct dirent *entry;
  while ((entry = readdir(dir)) != NULL) {
    if (strncmp(entry->d_name, name, len) != 0 || entry->d_name[len] != '.') continue;
    char *end;
    long pid = strtol(entry->d_name + len + 1, &end, 10);
    if (pid <= 0 || strcmp(end, ".tmp") != 0) continue;
    if (pid == (long)getpid() || (kill((pid_t)pid, 0) != 0 && errno == ESRCH)) unlinkat(dirfd(dir), entry->d_name, 0);
  }
  closedir(dir);
}

static unsigned long process_id(void) { return (unsigned long)getpid(); }

#endif

// ---- 写盘 ----

static int32_t write_pending(store *s) {
  lock(&s->writing);
  lock(&state_lock);
  uint8_t *data = s->pending;
  size_t len = s->len;
  s->pending = NULL;
  s->queued = 0;
  unlock(&state_lock);
  int32_t error = 0;
  if (data != NULL) {
    error = write_file(s, data, len);
    lock(&state_lock);
    if (!error) {
      write_count++;
    } else if (s->pending == NULL) {
      s->pending = data;
      s->len = len;
      data = NULL;
    }
    unlock(&state_lock);
    free(data);
  }
  unlock(&s->writing);
  return error;
}

static void write_all(void) {
  for (store *s = stores; s != NULL; s = s->next) write_pending(s);
}

typedef struct {
  store *store;
  int32_t done, error;
} write_job;

static void run_job(void *data) {
  write_job *job = data;
  job->error = write_pending(job->store);
  job->done = 1;
}

static void destroy_job(void *data) {
  write_job *job = data;
  // 任务没执行就被丢弃（App 已释放），之后的改动要重新提交
  if (!job->done) {
    lock(&state_lock);
    job->store->queued = 0;
    unlock(&state_lock);
  }
  free(job);
}

// ---- MoonBit 接口，都在主线程上调用 ----

MOONBIT_FFI_EXPORT store *moonbow_prefs_store_new(moonbit_bytes_t path) {
  if (stores == NULL) atexit(write_all);
  store *s = os_alloc(sizeof(store));
  char temp[40];
  snprintf(temp, sizeof(temp), ".%lu.tmp", process_id());
  lock_init(&s->writing);
  s->path = os_path(path, "");
  s->backup = os_path(path, ".corrupt");
  s->temp = os_path(path, temp);
  s->next = stores;
  stores = s;
  remove_stale_temps(s);
  return s;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t moonbow_prefs_read(store *s, int32_t *error) {
  uint8_t *data = NULL;
  size_t len = 0;
  error[0] = read_file(s->path, &data, &len);
  moonbit_bytes_t bytes = os_bytes(data, error[0] ? 0 : len);
  free(data);
  return bytes;
}

MOONBIT_FFI_EXPORT int32_t moonbow_prefs_back_up(store *s) { return rename_file(s->path, s->backup); }

MOONBIT_FFI_EXPORT int32_t moonbow_prefs_put(store *s, moonbit_bytes_t bytes) {
  size_t len = (size_t)Moonbit_array_length(bytes);
  uint8_t *data = os_alloc(len);
  memcpy(data, bytes, len);
  lock(&state_lock);
  uint8_t *old = s->pending;
  int32_t submit = !s->queued;
  s->pending = data;
  s->len = len;
  s->queued = 1;
  unlock(&state_lock);
  free(old);
  return submit;
}

MOONBIT_FFI_EXPORT void *moonbow_prefs_job(store *s) {
  write_job *job = os_alloc(sizeof(write_job));
  job->store = s;
  return gpui_bg_job_new(run_job, destroy_job, job);
}

MOONBIT_FFI_EXPORT int32_t moonbow_prefs_job_error(void *job) {
  return ((write_job *)gpui_bg_job_data(job))->error;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t moonbow_prefs_error_text(int32_t error) { return os_error_text(error); }

// ---- 测试用 ----

MOONBIT_FFI_EXPORT int32_t moonbow_prefs_test_write_count(void) {
  lock(&state_lock);
  int32_t count = write_count;
  unlock(&state_lock);
  return count;
}

// 把目录改成只读或改回可写，返回现在是不是写不进去。
MOONBIT_FFI_EXPORT int32_t moonbow_prefs_test_read_only(moonbit_bytes_t bytes, int32_t on) {
#ifdef _WIN32
  (void)bytes;
  (void)on;
  return 0;
#else
  char *path = os_path(bytes, "");
  chmod(path, on ? 0500 : 0700);
  int32_t blocked = access(path, W_OK) != 0;
  free(path);
  return blocked;
#endif
}

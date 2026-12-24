// Windows、Linux：用链接打开应用。系统按注册信息（注册表、.desktop）用链接作参数启动可执行文件，
// 应用已经在运行时，新进程把链接交给它然后退出。Windows 用只收消息的窗口和 WM_COPYDATA，Linux 用
// 只有本人能访问的 Unix 套接字。收到的链接投递成宿主事件 `open_link`。整体说明见 docs/links.md。

#define LINK_LIMIT (1u << 20)

// 可执行文件旁边的 moonbow_links/links.json，由 scripts/lib/links.cjs 生成。没有声明链接时没有这个文件。
moonbit_bytes_t gpui_host_links_manifest(void) {
  const char *base = SDL_GetBasePath();
  char *path = NULL;
  if (!base || SDL_asprintf(&path, "%smoonbow_links/links.json", base) < 0) return moonbit_empty_int8_array;
  size_t size = 0;
  void *data = SDL_LoadFile(path, &size);
  SDL_free(path);
  moonbit_bytes_t result = copy_bytes(data, size);
  SDL_free(data);
  return result;
}

int32_t gpui_sdl_minimized(int32_t id) {
  SDL_Window *target = SDL_GetWindowFromID((SDL_WindowID)id);
  return target && (SDL_GetWindowFlags(target) & (SDL_WINDOW_MINIMIZED | SDL_WINDOW_HIDDEN)) != 0;
}

// 把窗口带到前台，最小化的先还原。
void gpui_sdl_present(int32_t id) {
  SDL_Window *target = SDL_GetWindowFromID((SDL_WindowID)id);
  if (!target) return;
  if (SDL_GetWindowFlags(target) & SDL_WINDOW_MINIMIZED) SDL_RestoreWindow(target);
  SDL_RaiseWindow(target);
}

#ifdef _WIN32
#define LINK_MAGIC 0x4B4C424DUL  // "MBLK"

static HANDLE link_mutex;
static HWND link_window;

// 命令行参数，UTF-8，以 NUL 分隔。C 运行时给的 argv 是当前代码页，会丢字符。
moonbit_bytes_t gpui_host_arguments(void) {
  int count = 0;
  LPWSTR *list = CommandLineToArgvW(GetCommandLineW(), &count);
  if (!list) return moonbit_empty_int8_array;
  SDL_IOStream *stream = SDL_IOFromDynamicMem();
  for (int i = 0; stream && i < count; i++) {
    char *text = SDL_iconv_string("UTF-8", "UTF-16LE", (char *)list[i], (wcslen(list[i]) + 1) * sizeof(WCHAR));
    SDL_WriteIO(stream, text ? text : "", text ? strlen(text) + 1 : 1);
    SDL_free(text);
  }
  LocalFree(list);
  if (!stream) return moonbit_empty_int8_array;
  moonbit_bytes_t result = copy_bytes(SDL_GetPointerProperty(SDL_GetIOProperties(stream),
      SDL_PROP_IOSTREAM_DYNAMIC_MEMORY_POINTER, NULL), (size_t)SDL_GetIOSize(stream));
  SDL_CloseIO(stream);
  return result;
}

static LRESULT CALLBACK link_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  if (msg != WM_COPYDATA) return DefWindowProcW(hwnd, msg, wp, lp);
  const COPYDATASTRUCT *data = (const COPYDATASTRUCT *)lp;
  if (data->dwData != LINK_MAGIC || !data->cbData || data->cbData > LINK_LIMIT) return FALSE;
  char *url = SDL_malloc((size_t)data->cbData + 1);
  if (!url) return FALSE;
  memcpy(url, data->lpData, data->cbData);
  url[data->cbData] = 0;
  host_post("open_link", url);
  SDL_free(url);
  return TRUE;
}

// 没有别的进程在收链接时由这个进程收，返回 1。返回 0 表示已经有了，-1 是出错。
static int link_listen(const char *id) {
  WCHAR name[160];
  // 协议名只有 ASCII（见 links.cjs）
  if (swprintf(name, SDL_arraysize(name), L"Local\\MoonbowLinks.%hs", id) < 0) return -1;
  HANDLE mutex = CreateMutexW(NULL, FALSE, name);
  if (!mutex) return -1;
  if (GetLastError() == ERROR_ALREADY_EXISTS) {
    CloseHandle(mutex);
    return 0;
  }
  host_init();
  WNDCLASSEXW cls;
  memset(&cls, 0, sizeof(cls));
  cls.cbSize = sizeof(cls);
  cls.lpfnWndProc = link_proc;
  cls.hInstance = GetModuleHandleW(NULL);
  cls.lpszClassName = L"MoonbowLinks";
  RegisterClassExW(&cls);
  link_window = CreateWindowExW(0, L"MoonbowLinks", name, 0, 0, 0, 0, 0, HWND_MESSAGE, NULL, cls.hInstance, NULL);
  link_mutex = mutex;
  return 1;
}

// 返回 1 表示对方收下了，0 是没有收，-1 是还没有在听。
static int link_send(const char *id, const char *url, size_t length) {
  WCHAR name[160];
  if (swprintf(name, SDL_arraysize(name), L"Local\\MoonbowLinks.%hs", id) < 0) return 0;
  HWND target = FindWindowExW(HWND_MESSAGE, NULL, L"MoonbowLinks", name);
  if (!target) return -1;
  DWORD process = 0;
  GetWindowThreadProcessId(target, &process);
  // 用户点链接启动的是这个进程，由它把前台让给对方
  AllowSetForegroundWindow(process);
  COPYDATASTRUCT data = {LINK_MAGIC, (DWORD)length, (void *)url};
  DWORD_PTR accepted = 0;
  return SendMessageTimeoutW(target, WM_COPYDATA, 0, (LPARAM)&data, SMTO_ABORTIFHUNG, 5000, &accepted) && accepted;
}

void gpui_host_links_release(void) {
  if (link_window) DestroyWindow(link_window);
  if (link_mutex) CloseHandle(link_mutex);
  link_window = NULL;
  link_mutex = NULL;
}
#else
#include <errno.h>
#include <fcntl.h>
#include <sys/file.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

static int link_lock = -1, link_socket = -1;
static SDL_Thread *link_thread;
static struct sockaddr_un link_address;

moonbit_bytes_t gpui_host_arguments(void) {
  SDL_IOStream *file = SDL_IOFromFile("/proc/self/cmdline", "rb");
  if (!file) return moonbit_empty_int8_array;
  size_t size = 0;
  void *data = SDL_LoadFile_IO(file, &size, true);
  moonbit_bytes_t result = copy_bytes(data, size);
  SDL_free(data);
  return result;
}

static int link_open(void) {
  int fd = socket(AF_UNIX, SOCK_STREAM, 0);
  if (fd >= 0) fcntl(fd, F_SETFD, FD_CLOEXEC);
  return fd;
}

// 设好超时，确认对方是同一个用户。
static int link_accepts(int fd) {
  struct timeval limit = {5, 0};
  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, sizeof(limit));
  setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, sizeof(limit));
#ifdef __linux__
  struct { pid_t pid; uid_t uid; gid_t gid; } peer;
  socklen_t size = sizeof(peer);
  return getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &peer, &size) == 0 && peer.uid == getuid();
#else
  uid_t uid;
  gid_t gid;
  return getpeereid(fd, &uid, &gid) == 0 && uid == getuid();
#endif
}

// 读到对方关闭写端为止。
static void link_receive(int fd) {
  char *text = NULL;
  size_t used = 0, room = 0;
  for (;;) {
    if (used + 1 >= room) {
      char *more = room > LINK_LIMIT ? NULL : SDL_realloc(text, room ? room * 2 : 4096);
      if (!more) break;
      text = more;
      room = room ? room * 2 : 4096;
    }
    ssize_t n = recv(fd, text + used, room - used - 1, 0);
    if (n < 0 && errno == EINTR) continue;
    if (n > 0) { used += (size_t)n; continue; }
    if (n == 0 && used && used <= LINK_LIMIT) {
      text[used] = 0;
      host_post("open_link", text);
      (void)send(fd, "1", 1, MSG_NOSIGNAL);
    }
    break;
  }
  SDL_free(text);
}

static int link_serve(void *data) {
  (void)data;
  for (;;) {
    int fd = accept(link_socket, NULL, NULL);
    if (fd < 0) {
      if (errno == EINTR || errno == ECONNABORTED) continue;
      return 0;
    }
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    if (link_accepts(fd)) link_receive(fd);
    close(fd);
  }
}

// 返回 1 表示对方收下了，0 是没有收，-1 是还没有在听。
static int link_send(const char *id, const char *url, size_t length) {
  (void)id;
  int fd = link_open();
  if (fd < 0) return -1;
  int result = -1;
  if (connect(fd, (struct sockaddr *)&link_address, sizeof(link_address)) == 0 && link_accepts(fd)) {
    result = 0;
    while (length) {
      ssize_t n = send(fd, url, length, MSG_NOSIGNAL);
      if (n < 0 && errno == EINTR) continue;
      if (n <= 0) break;
      url += n;
      length -= (size_t)n;
    }
    char reply = 0;
    if (!length && shutdown(fd, SHUT_WR) == 0) {
      ssize_t n;
      do n = recv(fd, &reply, 1, 0); while (n < 0 && errno == EINTR);
      result = n == 1 && reply == '1';
    }
  }
  close(fd);
  return result;
}

// 没有别的进程在收链接时由这个进程收，返回 1。返回 0 表示已经有了，-1 是出错。
static int link_listen(const char *id) {
  // 套接字放在本次登录的私有目录，没有时放 /tmp（文件名带用户编号，连上后核对用户）
  const char *runtime = SDL_getenv("XDG_RUNTIME_DIR");
  char base[sizeof(link_address.sun_path)];
  int n = runtime && runtime[0] == '/'
      ? SDL_snprintf(base, sizeof(base), "%s/moonbow-%s", runtime, id)
      : SDL_snprintf(base, sizeof(base), "/tmp/moonbow-%u-%s", (unsigned)getuid(), id);
  char lock[sizeof(base) + 8];
  if (n < 0 || (size_t)n + 6 > sizeof(link_address.sun_path)) return -1;
  SDL_snprintf(lock, sizeof(lock), "%s.lock", base);
  link_address.sun_family = AF_UNIX;
  SDL_snprintf(link_address.sun_path, sizeof(link_address.sun_path), "%s.sock", base);

  // 锁由收链接的进程一直拿着，进程异常退出时系统会放开
  int fd = open(lock, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0600);
  if (fd < 0) return -1;
  if (flock(fd, LOCK_EX | LOCK_NB) != 0) {
    close(fd);
    return 0;
  }
  host_init();
  unlink(link_address.sun_path);
  link_socket = link_open();
  if (link_socket >= 0 && bind(link_socket, (struct sockaddr *)&link_address, sizeof(link_address)) == 0 &&
      chmod(link_address.sun_path, 0600) == 0 && listen(link_socket, 8) == 0) {
    link_lock = fd;
    link_thread = SDL_CreateThread(link_serve, "moonbow-links", NULL);
    return 1;
  }
  SDL_Log("Moonbow: 无法接收链接：%s", strerror(errno));
  if (link_socket >= 0) close(link_socket);
  link_socket = -1;
  close(fd);
  return -1;
}

void gpui_host_links_release(void) {
  if (link_socket < 0) return;
  unlink(link_address.sun_path);
  shutdown(link_socket, SHUT_RDWR);   // 让 accept 返回
  if (link_thread) SDL_WaitThread(link_thread, NULL);
  close(link_socket);
  close(link_lock);
  link_socket = link_lock = -1;
  link_thread = NULL;
}
#endif

// 返回 1 表示链接已经交给正在运行的进程。否则由这个进程处理，没有别的进程在收链接时之后的都交到
// 这里。
int32_t gpui_host_links_claim(moonbit_bytes_t id, moonbit_bytes_t url) {
  const char *name = (const char *)id, *text = (const char *)url;
  size_t length = strlen(text);
  // 对方可能刚启动还没开始听，也可能正在退出：隔一会儿再试，它退出了就由这个进程接手
  for (int i = 0; i < 50; i++) {
    if (link_listen(name) != 0 || !length || length > LINK_LIMIT) return 0;
    int result = link_send(name, text, length);
    if (result >= 0) return result;
    SDL_Delay(100);
  }
  return 0;
}

// Linux：D-Bus 接入（运行时 dlopen `libdbus-1.so.3`，不在链接时依赖它，桌面没有 D-Bus 时系统通知、
// 托盘、读屏都关闭，其它功能不受影响）。
//
// 一个后台线程负责收发：会话总线（通知、托盘、系统设置变化、辅助技术开关）和无障碍总线
// （AT-SPI，辅助技术要求时才连）。线程里不执行 MoonBit 代码，用户的操作都投递到宿主事件队列
// （`host_post`）。其它线程发消息直接调用 `lx_send`（libdbus 在 `dbus_threads_init_default`
// 之后是线程安全的）。

#include <dlfcn.h>
#include <poll.h>
#include <stdarg.h>
#include <unistd.h>

typedef struct { void *p[6]; } LxError;   // DBusError（32 字节，这里留够）
typedef struct { void *p[16]; } LxIter;   // DBusMessageIter（72 字节，这里留够）
typedef struct DBusConnection DBusConnection;
typedef struct DBusMessage DBusMessage;
typedef uint32_t lx_bool;

#define LX_METHOD_CALL 1
#define LX_METHOD_RETURN 2
#define LX_ERROR 3
#define LX_SIGNAL 4

static struct LxDBus {
  void *lib;
  int (*threads_init_default)(void);
  void (*error_init)(LxError *);
  void (*error_free)(LxError *);
  lx_bool (*error_is_set)(const LxError *);
  DBusConnection *(*bus_get_private)(int, LxError *);
  DBusConnection *(*connection_open_private)(const char *, LxError *);
  lx_bool (*bus_register)(DBusConnection *, LxError *);
  const char *(*bus_get_unique_name)(DBusConnection *);
  int (*bus_request_name)(DBusConnection *, const char *, unsigned, LxError *);
  void (*bus_add_match)(DBusConnection *, const char *, LxError *);
  lx_bool (*bus_name_has_owner)(DBusConnection *, const char *, LxError *);
  void (*connection_set_exit_on_disconnect)(DBusConnection *, lx_bool);
  lx_bool (*connection_read_write)(DBusConnection *, int);
  DBusMessage *(*connection_pop_message)(DBusConnection *);
  lx_bool (*connection_send)(DBusConnection *, DBusMessage *, uint32_t *);
  DBusMessage *(*connection_send_with_reply_and_block)(DBusConnection *, DBusMessage *, int, LxError *);
  void (*connection_flush)(DBusConnection *);
  void (*connection_close)(DBusConnection *);
  void (*connection_unref)(DBusConnection *);
  lx_bool (*connection_get_is_connected)(DBusConnection *);
  lx_bool (*connection_get_unix_fd)(DBusConnection *, int *);
  DBusMessage *(*message_new_method_call)(const char *, const char *, const char *, const char *);
  DBusMessage *(*message_new_method_return)(DBusMessage *);
  DBusMessage *(*message_new_error)(DBusMessage *, const char *, const char *);
  DBusMessage *(*message_new_signal)(const char *, const char *, const char *);
  int (*message_get_type)(DBusMessage *);
  const char *(*message_get_path)(DBusMessage *);
  const char *(*message_get_interface)(DBusMessage *);
  const char *(*message_get_member)(DBusMessage *);
  const char *(*message_get_sender)(DBusMessage *);
  const char *(*message_get_signature)(DBusMessage *);
  uint32_t (*message_get_reply_serial)(DBusMessage *);
  lx_bool (*message_set_destination)(DBusMessage *, const char *);
  void (*message_set_no_reply)(DBusMessage *, lx_bool);
  void (*message_unref)(DBusMessage *);
  lx_bool (*iter_init)(DBusMessage *, LxIter *);
  lx_bool (*iter_next)(LxIter *);
  int (*iter_arg_type)(LxIter *);
  int (*iter_element_type)(LxIter *);
  void (*iter_get_basic)(LxIter *, void *);
  void (*iter_recurse)(LxIter *, LxIter *);
  void (*iter_init_append)(DBusMessage *, LxIter *);
  lx_bool (*iter_append_basic)(LxIter *, int, const void *);
  lx_bool (*iter_open_container)(LxIter *, int, const char *, LxIter *);
  lx_bool (*iter_close_container)(LxIter *, LxIter *);
  lx_bool (*iter_append_fixed_array)(LxIter *, int, const void *, int);
} dbus;

static int lx_dbus_loaded;   // 0 没试过，1 成功，-1 失败

static int lx_dbus_load(void) {
  if (lx_dbus_loaded) return lx_dbus_loaded > 0;
  lx_dbus_loaded = -1;
  void *lib = dlopen("libdbus-1.so.3", RTLD_LAZY | RTLD_LOCAL);
  if (!lib) return 0;
  #define LX_SYM(field, name) do { *(void **)&dbus.field = dlsym(lib, name); if (!dbus.field) { dlclose(lib); return 0; } } while (0)
  LX_SYM(threads_init_default, "dbus_threads_init_default");
  LX_SYM(error_init, "dbus_error_init");
  LX_SYM(error_free, "dbus_error_free");
  LX_SYM(error_is_set, "dbus_error_is_set");
  LX_SYM(bus_get_private, "dbus_bus_get_private");
  LX_SYM(connection_open_private, "dbus_connection_open_private");
  LX_SYM(bus_register, "dbus_bus_register");
  LX_SYM(bus_get_unique_name, "dbus_bus_get_unique_name");
  LX_SYM(bus_request_name, "dbus_bus_request_name");
  LX_SYM(bus_add_match, "dbus_bus_add_match");
  LX_SYM(bus_name_has_owner, "dbus_bus_name_has_owner");
  LX_SYM(connection_set_exit_on_disconnect, "dbus_connection_set_exit_on_disconnect");
  LX_SYM(connection_read_write, "dbus_connection_read_write");
  LX_SYM(connection_pop_message, "dbus_connection_pop_message");
  LX_SYM(connection_send, "dbus_connection_send");
  LX_SYM(connection_send_with_reply_and_block, "dbus_connection_send_with_reply_and_block");
  LX_SYM(connection_flush, "dbus_connection_flush");
  LX_SYM(connection_close, "dbus_connection_close");
  LX_SYM(connection_unref, "dbus_connection_unref");
  LX_SYM(connection_get_is_connected, "dbus_connection_get_is_connected");
  LX_SYM(connection_get_unix_fd, "dbus_connection_get_unix_fd");
  LX_SYM(message_new_method_call, "dbus_message_new_method_call");
  LX_SYM(message_new_method_return, "dbus_message_new_method_return");
  LX_SYM(message_new_error, "dbus_message_new_error");
  LX_SYM(message_new_signal, "dbus_message_new_signal");
  LX_SYM(message_get_type, "dbus_message_get_type");
  LX_SYM(message_get_path, "dbus_message_get_path");
  LX_SYM(message_get_interface, "dbus_message_get_interface");
  LX_SYM(message_get_member, "dbus_message_get_member");
  LX_SYM(message_get_sender, "dbus_message_get_sender");
  LX_SYM(message_get_signature, "dbus_message_get_signature");
  LX_SYM(message_get_reply_serial, "dbus_message_get_reply_serial");
  LX_SYM(message_set_destination, "dbus_message_set_destination");
  LX_SYM(message_set_no_reply, "dbus_message_set_no_reply");
  LX_SYM(message_unref, "dbus_message_unref");
  LX_SYM(iter_init, "dbus_message_iter_init");
  LX_SYM(iter_next, "dbus_message_iter_next");
  LX_SYM(iter_arg_type, "dbus_message_iter_get_arg_type");
  LX_SYM(iter_element_type, "dbus_message_iter_get_element_type");
  LX_SYM(iter_get_basic, "dbus_message_iter_get_basic");
  LX_SYM(iter_recurse, "dbus_message_iter_recurse");
  LX_SYM(iter_init_append, "dbus_message_iter_init_append");
  LX_SYM(iter_append_basic, "dbus_message_iter_append_basic");
  LX_SYM(iter_open_container, "dbus_message_iter_open_container");
  LX_SYM(iter_close_container, "dbus_message_iter_close_container");
  LX_SYM(iter_append_fixed_array, "dbus_message_iter_append_fixed_array");
  #undef LX_SYM
  // 必须在其它 libdbus 调用之前、多线程使用之前调用；SDL 自己用 D-Bus 时也调用它，重复调用无害
  dbus.threads_init_default();
  dbus.lib = lib;
  lx_dbus_loaded = 1;
  return 1;
}

// ---- 消息构造和解析的小工具 ----

static void ap_str(LxIter *it, const char *s) { const char *v = s ? s : ""; dbus.iter_append_basic(it, 's', &v); }
static void ap_path(LxIter *it, const char *s) { const char *v = s ? s : "/"; dbus.iter_append_basic(it, 'o', &v); }
static void ap_i32(LxIter *it, int32_t v) { dbus.iter_append_basic(it, 'i', &v); }
static void ap_u32(LxIter *it, uint32_t v) { dbus.iter_append_basic(it, 'u', &v); }
static void ap_i16(LxIter *it, int16_t v) { dbus.iter_append_basic(it, 'n', &v); }
static void ap_bool(LxIter *it, int b) { lx_bool v = b ? 1 : 0; dbus.iter_append_basic(it, 'b', &v); }
static void ap_dbl(LxIter *it, double v) { dbus.iter_append_basic(it, 'd', &v); }
static void ap_open(LxIter *it, int type, const char *sig, LxIter *sub) { dbus.iter_open_container(it, type, sig, sub); }
static void ap_close(LxIter *it, LxIter *sub) { dbus.iter_close_container(it, sub); }

// 变体：`sig` 是内容的签名；调用者往 `sub` 里追加内容，然后 `ap_close`
static void ap_variant(LxIter *it, const char *sig, LxIter *sub) { ap_open(it, 'v', sig, sub); }
static void ap_var_str(LxIter *it, const char *s) { LxIter v; ap_variant(it, "s", &v); ap_str(&v, s); ap_close(it, &v); }
static void ap_var_i32(LxIter *it, int32_t n) { LxIter v; ap_variant(it, "i", &v); ap_i32(&v, n); ap_close(it, &v); }
static void ap_var_u32(LxIter *it, uint32_t n) { LxIter v; ap_variant(it, "u", &v); ap_u32(&v, n); ap_close(it, &v); }
static void ap_var_bool(LxIter *it, int b) { LxIter v; ap_variant(it, "b", &v); ap_bool(&v, b); ap_close(it, &v); }
static void ap_var_dbl(LxIter *it, double d) { LxIter v; ap_variant(it, "d", &v); ap_dbl(&v, d); ap_close(it, &v); }
static void ap_var_path(LxIter *it, const char *s) { LxIter v; ap_variant(it, "o", &v); ap_path(&v, s); ap_close(it, &v); }

static int rd_type(LxIter *it) { return dbus.iter_arg_type(it); }
static const char *rd_str(LxIter *it) {
  int t = rd_type(it);
  if (t != 's' && t != 'o' && t != 'g') return NULL;
  const char *v = NULL;
  dbus.iter_get_basic(it, &v);
  dbus.iter_next(it);
  return v;
}
static int rd_int(LxIter *it, int fallback) {
  int t = rd_type(it);
  if (t != 'i' && t != 'u' && t != 'n' && t != 'q' && t != 'y') return fallback;
  int64_t v = 0;
  // 按各类型的宽度取：get_basic 只写对应宽度的字节
  switch (t) {
    case 'i': { int32_t x = 0; dbus.iter_get_basic(it, &x); v = x; break; }
    case 'u': { uint32_t x = 0; dbus.iter_get_basic(it, &x); v = x; break; }
    case 'n': { int16_t x = 0; dbus.iter_get_basic(it, &x); v = x; break; }
    case 'q': { uint16_t x = 0; dbus.iter_get_basic(it, &x); v = x; break; }
    default: { uint8_t x = 0; dbus.iter_get_basic(it, &x); v = x; break; }
  }
  dbus.iter_next(it);
  return (int)v;
}
static double rd_dbl(LxIter *it, double fallback) {
  if (rd_type(it) != 'd') return fallback;
  double v = 0;
  dbus.iter_get_basic(it, &v);
  dbus.iter_next(it);
  return v;
}

// ---- 连接 ----

static DBusConnection *lx_session;    // 会话总线
static DBusConnection *lx_atspi;      // 无障碍总线（辅助技术要求时才有）
static SDL_Thread *lx_thread;
static SDL_AtomicInt lx_stop;
static SDL_Mutex *lx_lock;            // 保护托盘、菜单、通知的共享状态

static void lx_send(DBusConnection *conn, DBusMessage *msg) {
  if (!conn || !msg) return;
  dbus.connection_send(conn, msg, NULL);
  dbus.connection_flush(conn);
}

static void lx_reply_error(DBusConnection *conn, DBusMessage *call, const char *name, const char *text) {
  DBusMessage *err = dbus.message_new_error(call, name, text);
  lx_send(conn, err);
  if (err) dbus.message_unref(err);
}

static void lx_reply_unknown(DBusConnection *conn, DBusMessage *call) {
  lx_reply_error(conn, call, "org.freedesktop.DBus.Error.UnknownMethod", "unknown method");
}

// 开始一个方法返回；调用者往 `out` 里追加返回值，之后 `lx_finish`
static DBusMessage *lx_begin_reply(DBusMessage *call, LxIter *out) {
  DBusMessage *ret = dbus.message_new_method_return(call);
  if (ret) dbus.iter_init_append(ret, out);
  return ret;
}

static void lx_finish(DBusConnection *conn, DBusMessage *msg) {
  lx_send(conn, msg);
  if (msg) dbus.message_unref(msg);
}

static void lx_reply_empty(DBusConnection *conn, DBusMessage *call) {
  DBusMessage *ret = dbus.message_new_method_return(call);
  lx_finish(conn, ret);
}

// 同步调用（短超时）。成功返回应答，失败返回 NULL。
static DBusMessage *lx_call(DBusConnection *conn, DBusMessage *msg, int timeout_ms) {
  if (!conn || !msg) return NULL;
  LxError err;
  dbus.error_init(&err);
  DBusMessage *reply = dbus.connection_send_with_reply_and_block(conn, msg, timeout_ms, &err);
  dbus.error_free(&err);
  return reply;
}

static const char *lx_member(DBusMessage *m) {
  const char *n = dbus.message_get_member(m);
  return n ? n : "";
}

static const char *lx_iface(DBusMessage *m) {
  const char *n = dbus.message_get_interface(m);
  return n ? n : "";
}

// 会话总线、无障碍总线的消息处理（在其它 .h.inc 里）
static void lx_handle_session(DBusMessage *m);
static void lx_handle_atspi(DBusMessage *m);
static void lx_atspi_poll(void);       // 辅助技术开关变化时连接、断开无障碍总线
static void lx_session_ready(void);    // 会话总线连上之后订阅信号

static void lx_drain(DBusConnection *conn, void (*handler)(DBusMessage *)) {
  dbus.connection_read_write(conn, 0);
  DBusMessage *m;
  while ((m = dbus.connection_pop_message(conn)) != NULL) {
    handler(m);
    dbus.message_unref(m);
  }
}

static int SDLCALL lx_thread_main(void *unused) {
  (void)unused;
  while (!SDL_GetAtomicInt(&lx_stop)) {
    struct pollfd fds[2];
    int n = 0, session_slot = -1, atspi_slot = -1;
    int fd;
    if (lx_session && dbus.connection_get_is_connected(lx_session) && dbus.connection_get_unix_fd(lx_session, &fd)) {
      fds[n].fd = fd; fds[n].events = POLLIN; fds[n].revents = 0; session_slot = n++;
    }
    if (lx_atspi && dbus.connection_get_is_connected(lx_atspi) && dbus.connection_get_unix_fd(lx_atspi, &fd)) {
      fds[n].fd = fd; fds[n].events = POLLIN; fds[n].revents = 0; atspi_slot = n++;
    }
    if (n == 0) { SDL_Delay(200); lx_atspi_poll(); continue; }
    // libdbus 可能已经缓冲了没取走的消息，先取一遍；然后最多等 250ms，让停止标志和辅助技术的开关生效
    if (session_slot >= 0) lx_drain(lx_session, lx_handle_session);
    if (atspi_slot >= 0) lx_drain(lx_atspi, lx_handle_atspi);
    int ready = poll(fds, (nfds_t)n, 250);
    if (ready > 0) {
      if (session_slot >= 0 && (fds[session_slot].revents & (POLLIN | POLLHUP | POLLERR))) lx_drain(lx_session, lx_handle_session);
      if (atspi_slot >= 0 && (fds[atspi_slot].revents & (POLLIN | POLLHUP | POLLERR))) lx_drain(lx_atspi, lx_handle_atspi);
    }
    lx_atspi_poll();
  }
  return 0;
}

// 第一个窗口创建时调用：连上会话总线，启动线程。没有 D-Bus 时什么也不做。
static void lx_dbus_start(void) {
  if (lx_thread || !lx_dbus_load()) return;
  LxError err;
  dbus.error_init(&err);
  DBusConnection *conn = dbus.bus_get_private(0 /* DBUS_BUS_SESSION */, &err);
  if (!conn) {
    // DBusError 的第二个字段是 message
    SDL_Log("Moonbow: 连不上 D-Bus 会话总线（通知、托盘、读屏不可用）：%s", ((const char **)&err)[1] ? ((const char **)&err)[1] : "?");
    dbus.error_free(&err);
    return;
  }
  dbus.error_free(&err);
  dbus.connection_set_exit_on_disconnect(conn, 0);
  lx_session = conn;
  lx_lock = SDL_CreateMutex();
  lx_session_ready();
  lx_thread = SDL_CreateThread(lx_thread_main, "moonbow-dbus", NULL);
}

static void lx_dbus_stop(void) {
  if (!lx_thread) return;
  SDL_SetAtomicInt(&lx_stop, 1);
  SDL_WaitThread(lx_thread, NULL);
  lx_thread = NULL;
  if (lx_atspi) { dbus.connection_close(lx_atspi); dbus.connection_unref(lx_atspi); lx_atspi = NULL; }
  if (lx_session) { dbus.connection_close(lx_session); dbus.connection_unref(lx_session); lx_session = NULL; }
  SDL_SetAtomicInt(&lx_stop, 0);
}

static void lx_add_match(DBusConnection *conn, const char *rule) {
  LxError err;
  dbus.error_init(&err);
  dbus.bus_add_match(conn, rule, &err);
  dbus.error_free(&err);
}

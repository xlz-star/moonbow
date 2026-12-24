// GNOME 的桌面设置（减少动画、滚动条样式、文字大小）。SDL 本身没有这些接口，通过可选的 GSettings 读取。
#include <dlfcn.h>

static void *gio_symbol(const char *name) {
  // GSettings 能启动进程级的 D-Bus 工作线程，不能在读取完后卸载它。
  static void *gio;
  if (!gio) gio = dlopen("libgio-2.0.so.0", RTLD_LAZY | RTLD_LOCAL);
  return gio ? dlsym(gio, name) : NULL;
}

// 打开界面设置，读完用 `gio_release` 释放。库、方案或键不存在时返回 NULL。
static void *gio_interface_settings(const char *key) {
  void *(*get_source)(void) = gio_symbol("g_settings_schema_source_get_default");
  void *(*lookup)(void *, const char *, int) = gio_symbol("g_settings_schema_source_lookup");
  int (*has_key)(void *, const char *) = gio_symbol("g_settings_schema_has_key");
  void (*release_schema)(void *) = gio_symbol("g_settings_schema_unref");
  void *(*create)(void *, void *, const char *) = gio_symbol("g_settings_new_full");
  if (!get_source || !lookup || !has_key || !release_schema || !create || !gio_symbol("g_object_unref")) return NULL;
  void *source = get_source();
  void *schema = source ? lookup(source, "org.gnome.desktop.interface", 1) : NULL;
  if (!schema) return NULL;
  void *settings = has_key(schema, key) ? create(schema, NULL, NULL) : NULL;
  release_schema(schema);
  return settings;
}

static void gio_release(void *settings) {
  void (*release)(void *) = gio_symbol("g_object_unref");
  release(settings);
}

// 读布尔项，读不到时返回 `fallback`。
static int gio_boolean(const char *key, int fallback) {
  int (*read)(void *, const char *) = gio_symbol("g_settings_get_boolean");
  void *settings = read ? gio_interface_settings(key) : NULL;
  if (!settings) return fallback;
  int value = read(settings, key) != 0;
  gio_release(settings);
  return value;
}

int32_t gpui_sdl_reduce_motion(void) { return !gio_boolean("enable-animations", 1); }

// GNOME 和 KDE 都没有“降低透明度”的设置。
int32_t gpui_sdl_reduce_transparency(void) { return 0; }

// “显示滚动条”：GNOME 的 overlay-scrolling 关闭时滚动条一直显示。读不到时按覆盖式（滚动时显示）。
int32_t gpui_host_scrollbar_always(void) { return !gio_boolean("overlay-scrolling", 1); }

// 文字大小：GNOME 的 text-scaling-factor。X11（包括 XWayland）上桌面已经把它乘进 Xft.dpi，SDL 的
// 显示缩放取自那里，整个界面都跟着放大，这里再报一次就放大两遍。
float gpui_host_text_scale(void) {
  const char *driver = SDL_GetCurrentVideoDriver();
  if (driver && !strcmp(driver, "x11")) return 1;
  double (*read)(void *, const char *) = gio_symbol("g_settings_get_double");
  void *settings = read ? gio_interface_settings("text-scaling-factor") : NULL;
  if (!settings) return 1;
  double value = read(settings, "text-scaling-factor");
  gio_release(settings);
  return (float)value;
}

moonbit_bytes_t gpui_mbt_clipboard_png(void) {
  size_t size = 0;
  void *data = SDL_GetClipboardData("image/png", &size);
  moonbit_bytes_t result = copy_bytes(data, size);
  SDL_free(data);
  return result;
}

static int hex_digit(char c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'f') return c - 'a' + 10;
  if (c >= 'A' && c <= 'F') return c - 'A' + 10;
  return -1;
}

// text/uri-list 可以混入注释、远程地址和 CRLF。只接受本机路径，原地解码转义。
moonbit_bytes_t gpui_mbt_clipboard_files(void) {
  size_t n = 0, used = 0;
  char *data = SDL_GetClipboardData("text/uri-list", &n);
  if (!data) return moonbit_empty_int8_array;
  for (size_t pos = 0; pos < n;) {
    size_t start = pos;
    while (pos < n && data[pos] != '\n' && data[pos] != '\r' && data[pos]) ++pos;
    size_t end = pos++;
    if (end - start < 8 || memcmp(data + start, "file://", 7)) continue;
    start += 7;
    if (end - start >= 10 && !memcmp(data + start, "localhost/", 10)) start += 9;
    if (data[start] != '/') continue;
    size_t mark = used;
    for (; start < end; ++start) {
      char c = data[start];
      if (c == '%') {
        int a = start + 2 < end ? hex_digit(data[start + 1]) : -1;
        int b = start + 2 < end ? hex_digit(data[start + 2]) : -1;
        if (a < 0 || b < 0 || !(a | b)) { used = mark; break; }
        c = (char)(a * 16 + b);
        start += 2;
      }
      data[used++] = c;
    }
    if (used > mark) data[used++] = 0;
  }
  moonbit_bytes_t result = copy_bytes(data, used);
  SDL_free(data);
  return result;
}

void gpui_mbt_notify(moonbit_bytes_t title, moonbit_bytes_t body) {
  const char *args[] = { "notify-send", "--", (char *)title, (char *)body, NULL };
  SDL_PropertiesID props = SDL_CreateProperties();
  SDL_SetPointerProperty(props, SDL_PROP_PROCESS_CREATE_ARGS_POINTER, args);
  SDL_SetBooleanProperty(props, SDL_PROP_PROCESS_CREATE_BACKGROUND_BOOLEAN, true);
  SDL_Process *process = SDL_CreateProcessWithProperties(props);
  SDL_DestroyProperties(props);
  if (process) SDL_DestroyProcess(process);
  else SDL_Log("Moonbow: notify-send: %s", SDL_GetError());
}

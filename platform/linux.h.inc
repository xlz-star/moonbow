// GNOME 的桌面设置（减少动画、滚动条样式）。SDL 本身没有这些接口，通过可选的 GSettings 读取。
#include <dlfcn.h>

// 读 GSettings 的布尔项。库、方案或键不存在时返回 0（`*value` 不改）。
static int gio_boolean(const char *schema_id, const char *key, int *value) {
  // GSettings 能启动进程级的 D-Bus 工作线程，不能在读取完后卸载它。
  static void *gio;
  if (!gio) gio = dlopen("libgio-2.0.so.0", RTLD_LAZY | RTLD_LOCAL);
  if (!gio) return 0;
  void *(*get_source)(void) = dlsym(gio, "g_settings_schema_source_get_default");
  void *(*lookup)(void *, const char *, int) = dlsym(gio, "g_settings_schema_source_lookup");
  int (*has_key)(void *, const char *) = dlsym(gio, "g_settings_schema_has_key");
  void (*release_schema)(void *) = dlsym(gio, "g_settings_schema_unref");
  void *(*create)(void *, void *, const char *) = dlsym(gio, "g_settings_new_full");
  int (*read_bool)(void *, const char *) = dlsym(gio, "g_settings_get_boolean");
  void (*release)(void *) = dlsym(gio, "g_object_unref");
  int found = 0;
  if (get_source && lookup && has_key && create && read_bool && release && release_schema) {
    void *source = get_source();
    void *schema = source ? lookup(source, schema_id, 1) : NULL;
    if (schema) {
      if (has_key(schema, key)) {
        void *settings = create(schema, NULL, NULL);
        *value = read_bool(settings, key) != 0;
        release(settings);
        found = 1;
      }
      release_schema(schema);
    }
  }
  return found;
}

int32_t gpui_sdl_reduce_motion(void) {
  int enabled = 1;
  return gio_boolean("org.gnome.desktop.interface", "enable-animations", &enabled) && !enabled;
}

// “显示滚动条”：GNOME 的 overlay-scrolling 关闭时滚动条一直显示。读不到时按覆盖式（滚动时显示）。
int32_t gpui_host_scrollbar_always(void) {
  int overlay = 1;
  return gio_boolean("org.gnome.desktop.interface", "overlay-scrolling", &overlay) && !overlay;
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

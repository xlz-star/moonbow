#ifndef __APPLE__
#include <SDL3/SDL.h>
#include <stdint.h>
#include <string.h>
#include "moonbit.h"
#include "../background/background.h"
#include "../internal/native_gpu/waker.h"

// 仅在事件分发和更新对应窗口时选中。原生窗口的生命周期由 MoonBit 宿主管理。
static SDL_Window *window;
static int live_windows;
static const char title_key[] = "moonbow.title";
static SDL_Cursor *cursors[5];
#ifndef _WIN32
static SDL_FPoint left_press;  // 左键按下处（窗口坐标），X11 上拖动标题栏的起点
#endif
#ifdef _WIN32
static void remove_icon(void);
#endif
static SDL_SpinLock wake_lock;
static bool listening;
static bool queued;

// 窗口外壳、读屏、宿主事件队列在 sdl_host.h.inc 和各平台的 .h.inc 里，下面的函数要先声明
static void host_init(void);
static void host_shutdown(void);
static void host_post(const char *kind, const char *payload);
static void ax_cache_geometry(SDL_Window *target);
static void os_window_focus(int id, int gained);
static SDL_HitTestResult SDLCALL frame_hit_test(SDL_Window *win, const SDL_Point *area, void *data);
// 拖到别的应用（desktop_io.h.inc、windows_io.h.inc、linux_io.h.inc）
static int io_filter_event(const SDL_Event *e, int32_t *i, float *p);
static void io_drag_tick(void);
// 窗口的创建、位置和弹层窗口在 sdl_windows.h.inc 里
static SDL_Window *create_window(const char *title, float width, float height, int options, SDL_Window *parent);
static SDL_Window *surface_owner(SDL_Window *target);
static float window_unit(SDL_Window *target);
static void drag_area_event(const SDL_Event *e);

static moonbit_bytes_t copy_bytes(const void *src, size_t size) {
  if (!src || !size || size > INT32_MAX) return moonbit_empty_int8_array;
  moonbit_bytes_t result = moonbit_make_bytes_raw((int32_t)size);
  memcpy(result, src, size);
  return result;
}

static moonbit_bytes_t copy_text(const char *text) {
  return copy_bytes(text, text ? strlen(text) : 0);
}

// 工作线程只投递唤醒信号，流里的消息由主线程统一领取。退出时和最后一次投递同步。
static void wake_main(void) {
  SDL_LockSpinlock(&wake_lock);
  if (listening && !queued) {
    SDL_Event e = {0};
    e.type = SDL_EVENT_USER;
    queued = SDL_PushEvent(&e);
  }
  SDL_UnlockSpinlock(&wake_lock);
}

// Windows 插件宿主的工作线程通过它唤醒 SDL 事件循环。
void gpui_sdl_wake(void) { wake_main(); }

// 建好的窗口还没显示。`options` 的各位见 sdl_windows.h.inc 的 `OPEN_*`，`parent` 是父窗口的编号，没有时
// 是 0。`OPEN_CUSTOM` 时窗口没有系统标题栏和边框（应用自己画标题栏，见 `TitlebarStyle::Custom`），四周的
// 缩放边由命中测试提供。
moonbit_bytes_t gpui_sdl_open(moonbit_bytes_t title, float width, float height, int32_t options, int32_t parent) {
  if (!SDL_Init(SDL_INIT_VIDEO)) return copy_text(SDL_GetError());
  host_init();
  SDL_Window *created = create_window((const char *)title, width, height, options,
      parent ? SDL_GetWindowFromID((SDL_WindowID)parent) : NULL);
  if (!created) {
    moonbit_bytes_t error = copy_text(SDL_GetError());
    SDL_QuitSubSystem(SDL_INIT_VIDEO);
    return error;
  }
  if (SDL_GetWindowFlags(created) & SDL_WINDOW_BORDERLESS) SDL_SetWindowHitTest(created, frame_hit_test, NULL);
  window = created;
  SDL_SetStringProperty(SDL_GetWindowProperties(window), title_key, (const char *)title);
  if (++live_windows > 1) return moonbit_empty_int8_array;
  SDL_LockSpinlock(&wake_lock);
  listening = true;
  queued = false;
  SDL_UnlockSpinlock(&wake_lock);
  gpui_bg_set_waker(wake_main);
#ifdef _WIN32
  // Linux 用 wgpu 画图，用不到 native_gpu：引用它会让 GNU ld 报找不到符号
  gpui_native_set_waker(wake_main);
#endif
  return moonbit_empty_int8_array;
}

int32_t gpui_sdl_id(void) { return (int32_t)SDL_GetWindowID(window); }
void gpui_sdl_select(int32_t id) { window = SDL_GetWindowFromID((SDL_WindowID)id); }
void gpui_sdl_raise(void) { SDL_RaiseWindow(window); }
void gpui_sdl_title(moonbit_bytes_t title) {
  SDL_SetStringProperty(SDL_GetWindowProperties(window), title_key, (const char *)title);
  SDL_SetWindowTitle(window, (const char *)title);
}

void gpui_sdl_close(void) {
#ifdef _WIN32
  remove_icon();
#endif
  SDL_DestroyWindow(window);
  window = SDL_GetKeyboardFocus();
  if (--live_windows) { SDL_QuitSubSystem(SDL_INIT_VIDEO); return; }
  gpui_bg_set_waker(NULL);
  SDL_LockSpinlock(&wake_lock);
  listening = false;
  SDL_UnlockSpinlock(&wake_lock);
  for (int i = 0; i < 5; ++i) {
    if (cursors[i]) SDL_DestroyCursor(cursors[i]);
    cursors[i] = NULL;
  }
  host_shutdown();
  SDL_QuitSubSystem(SDL_INIT_VIDEO);
}

// [窗口类型，原生窗口，显示连接或 HINSTANCE，X11 屏幕号]
void gpui_sdl_handles(uint64_t *out) {
  SDL_PropertiesID props = SDL_GetWindowProperties(window);
#ifdef _WIN32
  out[0] = 1;
  out[1] = (uintptr_t)SDL_GetPointerProperty(props, SDL_PROP_WINDOW_WIN32_HWND_POINTER, NULL);
  out[2] = (uintptr_t)SDL_GetPointerProperty(props, SDL_PROP_WINDOW_WIN32_INSTANCE_POINTER, NULL);
#else
  void *surface = SDL_GetPointerProperty(props, SDL_PROP_WINDOW_WAYLAND_SURFACE_POINTER, NULL);
  if (surface) {
    out[0] = 2;
    out[1] = (uintptr_t)surface;
    out[2] = (uintptr_t)SDL_GetPointerProperty(props, SDL_PROP_WINDOW_WAYLAND_DISPLAY_POINTER, NULL);
  } else {
    out[0] = 3;
    out[1] = SDL_GetNumberProperty(props, SDL_PROP_WINDOW_X11_WINDOW_NUMBER, 0);
    out[2] = (uintptr_t)SDL_GetPointerProperty(props, SDL_PROP_WINDOW_X11_DISPLAY_POINTER, NULL);
    out[3] = SDL_GetNumberProperty(props, SDL_PROP_WINDOW_X11_SCREEN_NUMBER, 0);
  }
#endif
}

double gpui_sdl_now(void) { return (double)SDL_GetTicksNS() / 1000000.0; }
int32_t gpui_sdl_dark(void) { return SDL_GetSystemTheme() == SDL_SYSTEM_THEME_DARK; }
int32_t gpui_sdl_focused(void) { return SDL_GetKeyboardFocus() == window; }

static float display_scale(void) {
  float scale = SDL_GetWindowDisplayScale(window);
  return scale > 0 ? scale : 1;
}

float gpui_sdl_size(int32_t *size) {
  if (SDL_GetWindowFlags(window) & SDL_WINDOW_MINIMIZED) {
    size[0] = size[1] = 0;
  } else {
    SDL_GetWindowSizeInPixels(window, &size[0], &size[1]);
  }
  return display_scale();
}

// 一个桌面坐标单位是多少逻辑像素。弹层窗口的内容按它所属窗口的缩放画。
static float logical_units(void) { return 1 / window_unit(surface_owner(window)); }

void gpui_sdl_cursor(int32_t icon) {
  if (surface_owner(SDL_GetMouseFocus()) != window) return;
  static const SDL_SystemCursor styles[] = { SDL_SYSTEM_CURSOR_DEFAULT,
    SDL_SYSTEM_CURSOR_POINTER, SDL_SYSTEM_CURSOR_TEXT,
    SDL_SYSTEM_CURSOR_EW_RESIZE, SDL_SYSTEM_CURSOR_NS_RESIZE };
  if (!cursors[icon]) cursors[icon] = SDL_CreateSystemCursor(styles[icon]);
  if (cursors[icon] && SDL_GetCursor() != cursors[icon]) SDL_SetCursor(cursors[icon]);
}

void gpui_sdl_ime(int32_t enabled) {
  if (enabled) SDL_StartTextInput(window);
  else SDL_StopTextInput(window);
}

void gpui_sdl_ime_area(float x, float y, float w, float h) {
  float unit = logical_units();
  SDL_Rect area = { (int)SDL_roundf(x / unit), (int)SDL_roundf(y / unit),
    SDL_max(1, (int)SDL_roundf(w / unit)), SDL_max(1, (int)SDL_roundf(h / unit)) };
  SDL_SetTextInputArea(window, &area, 0);
}

// SDL 的事件文字只在下一次抽取事件前有效。仅在需要文字的分支复制。
static const char *event_text;
moonbit_bytes_t gpui_sdl_text(void) { return copy_text(event_text); }

static const char *key_name(SDL_KeyboardEvent *key) {
  SDL_Keycode code = SDL_GetKeyFromScancode(key->scancode, SDL_KMOD_NONE, true);
  switch (code) {
    case SDLK_RETURN: case SDLK_KP_ENTER: return "enter";
    case SDLK_TAB: return "tab";
    case SDLK_BACKSPACE: return "backspace";
    case SDLK_ESCAPE: return "escape";
    case SDLK_DELETE: return "delete";
    case SDLK_SPACE: return "space";
    case SDLK_PAGEUP: return "pageup";
    case SDLK_PAGEDOWN: return "pagedown";
    case SDLK_LCTRL: case SDLK_RCTRL: case SDLK_LSHIFT: case SDLK_RSHIFT:
    case SDLK_LALT: case SDLK_RALT: case SDLK_LGUI: case SDLK_RGUI:
    case SDLK_UNKNOWN: return NULL;
    default: return SDL_GetKeyName(code);
  }
}

// 按着 Ctrl 或 Super 时这个键在当前布局下连同 Shift、AltGr 打出的字符，给 `ctrl-/`（德语键盘上是
// Ctrl+Shift+7）这样的绑定匹配。不按它们时文字从 SDL_EVENT_TEXT_INPUT 来，这里为空
static char key_char[8];
moonbit_bytes_t gpui_sdl_key_char(void) { return copy_text(key_char); }

static void set_key_char(const SDL_KeyboardEvent *key) {
  key_char[0] = 0;
  if (!(key->mod & (SDL_KMOD_CTRL | SDL_KMOD_GUI))) return;
  SDL_Keycode code = SDL_GetKeyFromScancode(key->scancode, key->mod & (SDL_KMOD_SHIFT | SDL_KMOD_MODE), false);
  // 控制字符和没有字符的键（带扫描码标志）不算
  if (code < 0x20 || code == 0x7F || code > 0x10FFFF) return;
  *SDL_UCS4ToUTF8(code, key_char) = 0;
}

static int modifiers(SDL_Keymod m) {
  return ((m & SDL_KMOD_CTRL) ? 1 : 0) | ((m & SDL_KMOD_ALT) ? 2 : 0) |
      ((m & SDL_KMOD_SHIFT) ? 4 : 0) | ((m & SDL_KMOD_GUI) ? 8 : 0);
}

// 返回值与 sdl.mbt 的事件分发对应。-1 无限等待，0 只取已排队的事件，-2 只取 SDL 队列里的、不向系统
// 要新的（在系统的模态循环里，系统消息由它分发）。
// i[0] 是修饰键，i[1..2] 是按钮、重复标志和扫描码，或预编辑选区。p 是位置和滚动量。
int32_t gpui_sdl_event(int32_t timeout, int32_t *i, float *p) {
  SDL_Event e;
  if (timeout == -2) {
    if (SDL_PeepEvents(&e, 1, SDL_GETEVENT, SDL_EVENT_FIRST, SDL_EVENT_LAST) <= 0) return 0;
  } else if (!(timeout == 0 ? SDL_PollEvent(&e) : SDL_WaitEventTimeout(&e, timeout))) return 0;
  i[3] = 0;
  if (e.type >= SDL_EVENT_DISPLAY_FIRST && e.type <= SDL_EVENT_DISPLAY_LAST) return 27;
  drag_area_event(&e);
  if (e.type != SDL_EVENT_USER && e.type != SDL_EVENT_SYSTEM_THEME_CHANGED && e.type != SDL_EVENT_QUIT &&
      e.type != SDL_EVENT_LOCALE_CHANGED && e.type != SDL_EVENT_KEYMAP_CHANGED) {
    SDL_Window *target = SDL_GetWindowFromEvent(&e);
    if (!target) return 1;
    window = target;
    i[3] = (int32_t)SDL_GetWindowID(target);
  }
  int drag = io_filter_event(&e, i, p);
  if (drag) return drag;
  switch (e.type) {
    case SDL_EVENT_USER:
      SDL_LockSpinlock(&wake_lock);
      queued = false;
      SDL_UnlockSpinlock(&wake_lock);
      io_drag_tick();
      return 1;
    case SDL_EVENT_QUIT: return 20;
    case SDL_EVENT_KEYMAP_CHANGED: return 26;
    case SDL_EVENT_WINDOW_CLOSE_REQUESTED: return 2;
    case SDL_EVENT_LOCALE_CHANGED: return 21;
#if SDL_VERSION_ATLEAST(3, 4, 0)
    case SDL_EVENT_PINCH_BEGIN: return 22;
    case SDL_EVENT_PINCH_UPDATE: p[2] = e.pinch.scale; return 23;
    case SDL_EVENT_PINCH_END: return 24;
#endif
    case SDL_EVENT_WINDOW_MOVED: ax_cache_geometry(window); return 1;
    case SDL_EVENT_WINDOW_EXPOSED: case SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED:
    case SDL_EVENT_WINDOW_DISPLAY_SCALE_CHANGED: case SDL_EVENT_WINDOW_MINIMIZED:
    case SDL_EVENT_WINDOW_RESTORED: ax_cache_geometry(window); return 3;
    case SDL_EVENT_WINDOW_FOCUS_GAINED: os_window_focus(i[3], 1); return 4;
    case SDL_EVENT_WINDOW_FOCUS_LOST: os_window_focus(i[3], 0); return 5;
    case SDL_EVENT_SYSTEM_THEME_CHANGED: return 6;
    case SDL_EVENT_WINDOW_MOUSE_LEAVE: return 7;
    case SDL_EVENT_MOUSE_MOTION:
      p[0] = e.motion.x * logical_units(); p[1] = e.motion.y * logical_units();
      return 8;
    case SDL_EVENT_MOUSE_BUTTON_DOWN: case SDL_EVENT_MOUSE_BUTTON_UP:
#ifndef _WIN32
      if (e.button.down && e.button.button == SDL_BUTTON_LEFT) left_press = (SDL_FPoint){e.button.x, e.button.y};
#endif
      p[0] = e.button.x * logical_units(); p[1] = e.button.y * logical_units();
      i[1] = e.button.button;
      return e.button.down ? 9 : 10;
    case SDL_EVENT_MOUSE_WHEEL: {
      float factor = e.wheel.direction == SDL_MOUSEWHEEL_FLIPPED ? -20 : 20;
      p[0] = e.wheel.mouse_x * logical_units(); p[1] = e.wheel.mouse_y * logical_units();
      p[2] = e.wheel.x * factor; p[3] = e.wheel.y * factor;
      return 11;
    }
    case SDL_EVENT_KEY_DOWN: case SDL_EVENT_KEY_UP:
      i[0] = modifiers(e.key.mod);
      i[1] = e.key.repeat;
      i[2] = e.key.scancode;
      event_text = key_name(&e.key);
      set_key_char(&e.key);
      return !event_text ? 13 : e.key.down ? 12 : 25;
    case SDL_EVENT_TEXT_INPUT:
      event_text = e.text.text;
      return 14;
    case SDL_EVENT_TEXT_EDITING:
      event_text = e.edit.text;
      i[1] = e.edit.start; i[2] = e.edit.length;
      return 15;
    case SDL_EVENT_DROP_BEGIN: case SDL_EVENT_DROP_POSITION:
    case SDL_EVENT_DROP_FILE: case SDL_EVENT_DROP_COMPLETE:
      p[0] = e.drop.x * logical_units(); p[1] = e.drop.y * logical_units();
      if (e.type == SDL_EVENT_DROP_BEGIN) return 16;
      if (e.type == SDL_EVENT_DROP_POSITION) return 17;
      if (e.type == SDL_EVENT_DROP_COMPLETE) { i[1] = 0; return 19; }
      event_text = e.drop.data;
      return 18;
    default: return 1;
  }
}

moonbit_bytes_t gpui_sdl_clipboard(void) {
  char *text = SDL_GetClipboardText();
  moonbit_bytes_t bytes = copy_text(text);
  SDL_free(text);
  return bytes;
}

void gpui_sdl_copy(moonbit_bytes_t text) { SDL_SetClipboardText((const char *)text); }

// 系统的全部语言偏好（`zh-CN`、`en-US` 这样的标签，从高到低），UTF-8，换行分隔；
// 读不到时返回长度为 0 的 Bytes。
moonbit_bytes_t gpui_mbt_preferred_languages(void) {
  int count = 0;
  SDL_Locale **locales = SDL_GetPreferredLocales(&count);
  char tags[1024] = {0};
  size_t used = 0;
  for (int i = 0; locales && i < count; i++) {
    const SDL_Locale *locale = locales[i];
    int written = SDL_snprintf(tags + used, sizeof(tags) - used, "%s%s%s%s",
        used ? "\n" : "", locale->language, locale->country ? "-" : "",
        locale->country ? locale->country : "");
    if (written < 0 || (size_t)written >= sizeof(tags) - used) {
      // 装不下：丢掉写了一半的这一项
      tags[used] = 0;
      break;
    }
    used += (size_t)written;
  }
  SDL_free(locales);
  return copy_text(tags);
}

void gpui_mbt_attention(int32_t critical) {
  if (window) SDL_FlashWindow(window, critical ? SDL_FLASH_UNTIL_FOCUSED : SDL_FLASH_BRIEFLY);
}

void gpui_mbt_badge(moonbit_bytes_t text) {
  if (!window) return;
  const char *window_title = SDL_GetStringProperty(SDL_GetWindowProperties(window), title_key, "");
  if (!text[0]) { SDL_SetWindowTitle(window, window_title); return; }
  char *label;
  if (SDL_asprintf(&label, "(%s) %s", (char *)text, window_title) >= 0) {
    SDL_SetWindowTitle(window, label);
    SDL_free(label);
  }
}

#include "sdl_host.h.inc"
#include "desktop_io.h.inc"
#include "sdl_windows.h.inc"
#ifdef _WIN32
#include "windows.h.inc"
#include "windows_host.h.inc"
#include "windows_io.h.inc"
#else
#include "linux.h.inc"
#include "linux_host.h.inc"
#include "linux_io.h.inc"
#endif
#include "links.h.inc"
#endif

#define COBJMACROS
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <shellapi.h>
#include <wincodec.h>

int32_t gpui_sdl_reduce_motion(void) {
  BOOL enabled = TRUE;
  return SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &enabled, 0) && !enabled;
}

static HWND native_hwnd(void) {
  return window ? (HWND)SDL_GetPointerProperty(SDL_GetWindowProperties(window),
      SDL_PROP_WINDOW_WIN32_HWND_POINTER, NULL) : NULL;
}

// 复制 Explorer 的 CF_HDROP，每个路径以 NUL 分隔，保留文件名中的换行。
moonbit_bytes_t gpui_mbt_clipboard_files(void) {
  if (!OpenClipboard(native_hwnd())) return moonbit_empty_int8_array;
  HDROP files = (HDROP)GetClipboardData(CF_HDROP);
  UINT count = files ? DragQueryFileW(files, 0xffffffff, NULL, 0) : 0;
  SDL_IOStream *stream = SDL_IOFromDynamicMem();
  for (UINT i = 0; stream && i < count; ++i) {
    UINT n = DragQueryFileW(files, i, NULL, 0) + 1;
    WCHAR *path = SDL_malloc((size_t)n * sizeof(WCHAR));
    if (path && DragQueryFileW(files, i, path, n)) {
      char *utf8 = SDL_iconv_string("UTF-8", "UTF-16LE", (char *)path, n * sizeof(WCHAR));
      if (utf8) SDL_WriteIO(stream, utf8, strlen(utf8) + 1);
      SDL_free(utf8);
    }
    SDL_free(path);
  }
  CloseClipboard();
  if (!stream) return moonbit_empty_int8_array;
  moonbit_bytes_t result = copy_bytes(SDL_GetPointerProperty(SDL_GetIOProperties(stream),
      SDL_PROP_IOSTREAM_DYNAMIC_MEMORY_POINTER, NULL), (size_t)SDL_GetIOSize(stream));
  SDL_CloseIO(stream);
  return result;
}

// 截图通常只提供 DIB。让系统合成 CF_BITMAP，再由 Windows Imaging Component 编码。
static moonbit_bytes_t encode_bitmap(HBITMAP bitmap) {
  moonbit_bytes_t result = moonbit_empty_int8_array;
  HRESULT init = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
  IWICImagingFactory *factory = NULL;
  IWICBitmap *source = NULL;
  IWICBitmapEncoder *encoder = NULL;
  IWICBitmapFrameEncode *frame = NULL;
  IStream *stream = NULL;
  UINT w, h;
  WICPixelFormatGUID format = GUID_WICPixelFormat24bppBGR;
  HGLOBAL data;
  STATSTG stat;
  if (FAILED(CoCreateInstance(&CLSID_WICImagingFactory, NULL, CLSCTX_INPROC_SERVER,
          &IID_IWICImagingFactory, (void **)&factory)) ||
      FAILED(IWICImagingFactory_CreateBitmapFromHBITMAP(factory, bitmap, NULL, WICBitmapIgnoreAlpha, &source)) ||
      FAILED(IWICBitmap_GetSize(source, &w, &h)) ||
      FAILED(CreateStreamOnHGlobal(NULL, TRUE, &stream)) ||
      FAILED(IWICImagingFactory_CreateEncoder(factory, &GUID_ContainerFormatPng, NULL, &encoder)) ||
      FAILED(IWICBitmapEncoder_Initialize(encoder, stream, WICBitmapEncoderNoCache)) ||
      FAILED(IWICBitmapEncoder_CreateNewFrame(encoder, &frame, NULL)) ||
      FAILED(IWICBitmapFrameEncode_Initialize(frame, NULL)) ||
      FAILED(IWICBitmapFrameEncode_SetSize(frame, w, h)) ||
      FAILED(IWICBitmapFrameEncode_SetPixelFormat(frame, &format)) ||
      FAILED(IWICBitmapFrameEncode_WriteSource(frame, (IWICBitmapSource *)source, NULL)) ||
      FAILED(IWICBitmapFrameEncode_Commit(frame)) || FAILED(IWICBitmapEncoder_Commit(encoder)) ||
      FAILED(IStream_Stat(stream, &stat, STATFLAG_NONAME)) || FAILED(GetHGlobalFromStream(stream, &data))) goto cleanup;
  const void *bytes = GlobalLock(data);
  if (bytes) {
    result = copy_bytes(bytes, (size_t)stat.cbSize.QuadPart);
    GlobalUnlock(data);
  }
cleanup:
  if (frame) IWICBitmapFrameEncode_Release(frame);
  if (encoder) IWICBitmapEncoder_Release(encoder);
  if (stream) IStream_Release(stream);
  if (source) IWICBitmap_Release(source);
  if (factory) IWICImagingFactory_Release(factory);
  if (SUCCEEDED(init)) CoUninitialize();
  return result;
}

moonbit_bytes_t gpui_mbt_clipboard_png(void) {
  if (!OpenClipboard(native_hwnd())) return moonbit_empty_int8_array;
  moonbit_bytes_t result = moonbit_empty_int8_array;
  HANDLE png = GetClipboardData(RegisterClipboardFormatW(L"PNG"));
  const void *bytes = png ? GlobalLock(png) : NULL;
  if (bytes) {
    result = copy_bytes(bytes, GlobalSize(png));
    GlobalUnlock(png);
  } else {
    HBITMAP image = (HBITMAP)GetClipboardData(CF_BITMAP);
    if (image) result = encode_bitmap(image);
  }
  CloseClipboard();
  return result;
}

static NOTIFYICONDATAW tray;
static void remove_icon(void) {
  if (tray.hWnd) Shell_NotifyIconW(NIM_DELETE, &tray);
  tray.hWnd = NULL;
}

static void notification_text(WCHAR *dest, int cap, moonbit_bytes_t src) {
  WCHAR *text = (WCHAR *)SDL_iconv_string("UTF-16LE", "UTF-8", (const char *)src, strlen((char *)src) + 1);
  if (text) SDL_wcslcpy(dest, text, cap);
  SDL_free(text);
}

void gpui_mbt_notify(moonbit_bytes_t title, moonbit_bytes_t body) {
  if (!tray.hWnd) {
    tray.cbSize = sizeof(tray);
    tray.hWnd = native_hwnd();
    tray.uID = 1;
    tray.uFlags = NIF_ICON;
    tray.hIcon = LoadIconW(NULL, MAKEINTRESOURCEW(32512));
    if (!tray.hWnd || !Shell_NotifyIconW(NIM_ADD, &tray)) {
      tray.hWnd = NULL;
      SDL_Log("Moonbow: notification icon unavailable");
      return;
    }
  }
  tray.uFlags = NIF_INFO;
  tray.dwInfoFlags = NIIF_INFO;
  notification_text(tray.szInfoTitle, SDL_arraysize(tray.szInfoTitle), title);
  notification_text(tray.szInfo, SDL_arraysize(tray.szInfo), body);
  if (!Shell_NotifyIconW(NIM_MODIFY, &tray)) SDL_Log("Moonbow: notification failed");
}

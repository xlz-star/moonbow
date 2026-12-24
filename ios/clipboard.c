#ifdef __APPLE__
#include <TargetConditionals.h>
#if TARGET_OS_IOS
// 多格式剪贴板，和 MoonBit 的接口见 `clipboard.mbt`。都在主线程调用。
#import "GPUIInternal.h"
#include "moonbit.h"

static NSMutableDictionary<NSString *, id> *outgoing;

static moonbit_bytes_t bytes_of(NSData *data) {
  moonbit_bytes_t bytes = moonbit_make_bytes_raw((int32_t)data.length + 1);
  bytes[0] = 1;
  memcpy(bytes + 1, data.bytes, data.length);
  return bytes;
}

void gpui_ios_clipboard_put(moonbit_string_t type, moonbit_bytes_t data) {
  if (!outgoing) outgoing = [NSMutableDictionary dictionary];
  NSString *name = gpui_from_moon(type);
  NSData *value = [NSData dataWithBytes:data length:Moonbit_array_length(data)];
  // 文字要给 NSString，`UIPasteboard.string` 才读得到
  if ([name isEqualToString:@"public.utf8-plain-text"]) {
    outgoing[name] = [[NSString alloc] initWithData:value encoding:NSUTF8StringEncoding] ?: @"";
  } else {
    outgoing[name] = value;
  }
}

void gpui_ios_clipboard_commit(void) {
  UIPasteboard.generalPasteboard.items = outgoing ? @[ outgoing ] : @[];
  outgoing = nil;
}

// 有哪些类型，一行一个；只问类型，不会触发“允许粘贴”的提示
moonbit_string_t gpui_ios_clipboard_types(void) {
  return gpui_to_moon([UIPasteboard.generalPasteboard.pasteboardTypes componentsJoinedByString:@"\n"]);
}

// 没有时为空；有时第一个字节之后是内容。图片不是 PNG 时转成 PNG
moonbit_bytes_t gpui_ios_clipboard_data(moonbit_string_t type) {
  NSString *name = gpui_from_moon(type);
  UIPasteboard *board = UIPasteboard.generalPasteboard;
  NSData *data = [board dataForPasteboardType:name];
  if (!data && [name isEqualToString:@"public.png"] && board.hasImages) data = UIImagePNGRepresentation(board.image);
  return data ? bytes_of(data) : moonbit_empty_int8_array;
}

int32_t gpui_ios_clipboard_has_image(void) { return UIPasteboard.generalPasteboard.hasImages; }
#endif
#endif

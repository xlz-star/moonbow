#ifdef __APPLE__
// 用链接打开应用：系统把自定义协议的链接作为 `kAEGetURL` 事件发来，投递成宿主事件 `open_link`。
// 协议写在 .app 的 Info.plist 里（scripts/app/macos.sh 按 moonbow.json 生成）。
#import <AppKit/AppKit.h>

#include "macos_host.h"

@interface MBLinkHandler : NSObject
@end

@implementation MBLinkHandler
- (void)handle:(NSAppleEventDescriptor *)event reply:(NSAppleEventDescriptor *)reply {
  NSString *url = [event paramDescriptorForKeyword:keyDirectObject].stringValue;
  if (url.length) gpui_mbt_host_post(@"open_link", url);
}
@end

// 启动应用的链接在 `finishLaunching` 期间送到，要在事件循环开始之前登记。
void gpui_mbt_macos_observe_links(void) {
  static MBLinkHandler *handler;
  if (handler) return;
  handler = [[MBLinkHandler alloc] init];
  [[NSAppleEventManager sharedAppleEventManager] setEventHandler:handler
                                                     andSelector:@selector(handle:reply:)
                                                   forEventClass:kInternetEventClass
                                                      andEventID:kAEGetURL];
}

// 应用整个隐藏了（⌘H）。
int32_t gpui_mbt_macos_hidden(void) { return NSApp.hidden; }
#endif

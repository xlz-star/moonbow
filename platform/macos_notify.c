#ifdef __APPLE__
// 系统通知：`UNUserNotificationCenter`。通知显示在应用自己的名字和图标下，点击会回到应用
// （投递宿主事件 `notification`，payload 是通知编号）。
//
// `UNUserNotificationCenter` 要求进程有 bundle：从 `.app` 里启动（`Contents/Info.plist`
// 里有 `CFBundleIdentifier`）。直接运行裸可执行文件时没有 bundle，调用它会抛异常，所以
// `gpui_mbt_un_init` 先判断，不可用时返回 0，MoonBit 一侧保留 osascript 的回退（通知显示
// 在“脚本编辑器”名下，没有点击回调）。
#import <AppKit/AppKit.h>
#import <UserNotifications/UserNotifications.h>

#include "macos_host.h"

@interface MBNotificationDelegate : NSObject <UNUserNotificationCenterDelegate>
@end

@implementation MBNotificationDelegate
// 应用在前台时系统默认不显示通知；应用主动发的通知照样显示。
- (void)userNotificationCenter:(UNUserNotificationCenter *)center
       willPresentNotification:(UNNotification *)notification
         withCompletionHandler:(void (^)(UNNotificationPresentationOptions))handler {
  handler(UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionList |
          UNNotificationPresentationOptionSound);
}

// 回调不在主线程；投递事件是线程安全的。
- (void)userNotificationCenter:(UNUserNotificationCenter *)center
    didReceiveNotificationResponse:(UNNotificationResponse *)response
             withCompletionHandler:(void (^)(void))handler {
  if ([response.actionIdentifier isEqualToString:UNNotificationDefaultActionIdentifier]) {
    gpui_mbt_host_post(@"notification", response.notification.request.identifier);
  }
  handler();
}
@end

static MBNotificationDelegate *mb_notification_delegate;

// 有 bundle 才能用通知中心。
static BOOL mb_un_usable(void) {
  NSBundle *bundle = [NSBundle mainBundle];
  return bundle.bundleIdentifier.length > 0 &&
         [bundle.bundlePath.pathExtension isEqualToString:@"app"];
}

// 装上代理（应用被点击通知启动时，响应在代理装上后立刻交付）。返回 1 表示通知中心可用。
// 必须在主线程、窗口创建之前调用。
int32_t gpui_mbt_un_init(void) {
  if (!mb_un_usable()) {
    return 0;
  }
  @autoreleasepool {
    if (mb_notification_delegate == nil) {
      mb_notification_delegate = [[MBNotificationDelegate alloc] init];
    }
    [UNUserNotificationCenter currentNotificationCenter].delegate = mb_notification_delegate;
  }
  return 1;
}

// 发一条通知。JSON：{id, title, subtitle, body, silent}。第一次发时系统弹授权询问，
// 授权之前的通知在授权后补发；被拒绝时在日志里说明，通知丢弃。
void gpui_mbt_un_post(moonbit_bytes_t json) {
  @autoreleasepool {
    NSDictionary *d = gpui_mbt_parse_json(json);
    if (![d isKindOfClass:[NSDictionary class]] || !mb_un_usable()) {
      return;
    }
    UNMutableNotificationContent *content = [[[UNMutableNotificationContent alloc] init] autorelease];
    content.title = d[@"title"] ?: @"";
    content.subtitle = d[@"subtitle"] ?: @"";
    content.body = d[@"body"] ?: @"";
    if (![d[@"silent"] boolValue]) {
      content.sound = [UNNotificationSound defaultSound];
    }
    NSString *identifier = d[@"id"] ?: [[NSUUID UUID] UUIDString];
    UNNotificationRequest *request =
        [UNNotificationRequest requestWithIdentifier:identifier content:content trigger:nil];
    UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
    [center requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound |
                                            UNAuthorizationOptionBadge
                          completionHandler:^(BOOL granted, NSError *error) {
                            if (!granted) {
                              NSLog(@"Moonbow: 没有通知权限，通知被丢弃：%@", error);
                              return;
                            }
                            [center addNotificationRequest:request
                                     withCompletionHandler:^(NSError *add_error) {
                                       if (add_error != nil) {
                                         NSLog(@"Moonbow: 发通知失败：%@", add_error);
                                       }
                                     }];
                          }];
  }
}
#endif

#ifdef __APPLE__
#include <TargetConditionals.h>
#if TARGET_OS_IOS
// 应用级事件：生命周期、链接、状态恢复，见 internal/mobile/app_events.mbt。都在主线程调用。
#import "GPUIInternal.h"

// 和 @ui.Lifecycle 的顺序一致
enum { Active, Inactive, Background, Terminating };

static void (*lifecycle)(int32_t);
static void (*openLink)(moonbit_string_t);
static moonbit_string_t (*savedState)(void);
static void (*restoreState)(moonbit_string_t);

// 场景连接时 MoonBit 还没启动，收到的链接和系统保存的状态先放在这里。
static NSMutableArray<NSString *> *waitingLinks;
static NSString *waitingState;
static BOOL connected;

static NSString *const StateKey = @"moonbow.state";

static NSString *activityType(void) {
  return [NSBundle.mainBundle.bundleIdentifier ?: @"moonbow" stringByAppendingString:@".moonbow.state"];
}

static void report(int32_t state) {
  lifecycle(state);
  gpui_ios_wake();
}

void gpui_mobile_bind_app_events(void (*life)(int32_t), void (*open)(moonbit_string_t),
                                 moonbit_string_t (*saved)(void), void (*restore)(moonbit_string_t)) {
  lifecycle = life;
  openLink = open;
  savedState = saved;
  restoreState = restore;
  // 应用级的通知在只有一个场景时和场景的状态一致，嵌在别的界面里、没有显示画布时也照常收到
  NSDictionary<NSNotificationName, NSNumber *> *states = @{
    UIApplicationDidBecomeActiveNotification: @(Active),
    UIApplicationWillResignActiveNotification: @(Inactive),
    UIApplicationWillEnterForegroundNotification: @(Inactive),
    UIApplicationDidEnterBackgroundNotification: @(Background),
    UIApplicationWillTerminateNotification: @(Terminating),
  };
  [states enumerateKeysAndObjectsUsingBlock:^(NSNotificationName name, NSNumber *state, BOOL *stop) {
    [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) {
      report(state.intValue);
    }];
  }];
  // 应用运行了一阵才启动 MoonBit（嵌在 Swift 界面里）。UIApplicationMain 之前还没有应用对象
  UIApplication *app = UIApplication.sharedApplication;
  if (app && app.applicationState == UIApplicationStateActive) report(Active);
  if (waitingState) restoreState(gpui_to_moon(waitingState));
  waitingState = nil;
  for (NSString *url in waitingLinks) openLink(gpui_to_moon(url));
  waitingLinks = nil;
}

void gpui_ios_open_link(NSURL *url) {
  NSString *text = url.absoluteString;
  if (!text.length) return;
  if (!openLink) {
    if (!waitingLinks) waitingLinks = [NSMutableArray array];
    [waitingLinks addObject:text];
    return;
  }
  openLink(gpui_to_moon(text));
  gpui_ios_wake();
}

void gpui_ios_restore_state(NSUserActivity *activity) {
  connected = YES;
  NSString *text = [activity.activityType isEqualToString:activityType()] ? activity.userInfo[StateKey] : nil;
  if (![text isKindOfClass:NSString.class]) return;
  // 场景断开后又连上而进程还在时，框架自己忽略旧状态
  if (restoreState) restoreState(gpui_to_moon(text));
  else waitingState = text;
}

NSUserActivity *gpui_ios_saved_state(void) {
  if (!savedState) return nil;
  NSString *text = gpui_take_moon(savedState());
  if (!text.length) return nil;
  NSUserActivity *activity = [[NSUserActivity alloc] initWithActivityType:activityType()];
  [activity addUserInfoEntriesFromDictionary:@{StateKey: text}];
  return activity;
}

BOOL gpui_ios_scene_connected(void) { return connected; }
#endif
#endif

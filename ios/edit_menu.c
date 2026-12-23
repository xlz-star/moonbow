#ifdef __APPLE__
#include <TargetConditionals.h>
#if TARGET_OS_IOS
// 触屏文字选择的系统编辑菜单（UIEditMenuInteraction）和放大镜（UITextLoupeSession）。
// 协议见 docs/touch-and-platform-views.md 第 2 节。
#import "GPUIInternal.h"

// 与 `@ui.EditAction::code` 对应：剪切 0、复制 1、粘贴 2、选择 3、全选 4。
// 菜单项的文字取自 UIKit 自己的本地化表，和系统文本框的菜单一致。App 没有声明本地化时
// NSBundle 默认只给英文，所以这里按系统首选语言自己找 UIKit 的 lproj。
static NSString *system_title(NSString *key) {
  static NSBundle *bundle;
  static NSString *languages;
  NSArray<NSString *> *preferred = NSLocale.preferredLanguages;
  NSString *joined = [preferred componentsJoinedByString:@","];
  if (!bundle || ![languages isEqualToString:joined]) {
    NSBundle *base = [NSBundle bundleForClass:UIView.class];
    NSString *language = [NSBundle preferredLocalizationsFromArray:base.localizations forPreferences:preferred].firstObject;
    NSString *path = language ? [base pathForResource:language ofType:@"lproj"] : nil;
    bundle = path ? [NSBundle bundleWithPath:path] : base;
    languages = joined;
  }
  return [bundle localizedStringForKey:key value:key table:@"Localizable"];
}

@interface GPUIEditMenu () <UIEditMenuInteractionDelegate>
@end

@implementation GPUIEditMenu {
  __weak UIView *_view;
  UIEditMenuInteraction *_interaction;
  void (^_wake)(void);
  int32_t _token;
  int32_t _available;
  CGRect _rect;
  BOOL _visible;
  // 我们自己关闭或重新弹出菜单时，系统也会回调 willDismiss，那不是用户收起了菜单。
  NSInteger _ignoreDismiss;
  // 选了菜单项：UIKit 先报告菜单关闭、再执行动作，关闭通知要等动作先到。
  BOOL _acted;
  id _loupe;
}

- (instancetype)initWithView:(UIView *)view wake:(void (^)(void))wake {
  if ((self = [super init])) {
    _view = view;
    _wake = [wake copy];
    _interaction = [[UIEditMenuInteraction alloc] initWithDelegate:self];
    [view addInteraction:_interaction];
  }
  return self;
}

- (void)dealloc {
  [_view removeInteraction:_interaction];
}

- (void)showToken:(int32_t)token rect:(CGRect)rect available:(int32_t)available {
  BOOL sameMenu = _visible && token == _token;
  _token = token;
  _rect = rect;
  _available = available;
  _acted = NO;
  if (sameMenu) {
    // 选区或可用动作变了，菜单留在原地更新。
    [_interaction reloadVisibleMenu];
    [_interaction updateVisibleMenuPositionAnimated:NO];
    return;
  }
  if (_visible) {
    _ignoreDismiss++;
    [_interaction dismissMenu];
  }
  _visible = YES;
  CGPoint source = CGPointMake(CGRectGetMidX(rect), CGRectGetMidY(rect));
  UIEditMenuConfiguration *configuration = [UIEditMenuConfiguration configurationWithIdentifier:nil sourcePoint:source];
  [_interaction presentEditMenuWithConfiguration:configuration];
}

- (void)hide {
  if (!_visible) return;
  _visible = NO;
  _ignoreDismiss++;
  [_interaction dismissMenu];
}

- (UIMenu *)editMenuInteraction:(UIEditMenuInteraction *)interaction
           menuForConfiguration:(UIEditMenuConfiguration *)configuration
               suggestedActions:(NSArray<UIMenuElement *> *)suggestedActions {
  NSArray<NSString *> *keys = @[@"Cut", @"Copy", @"Paste", @"Select", @"Select All"];
  NSMutableArray<UIMenuElement *> *items = [NSMutableArray array];
  int32_t token = _token;
  for (int32_t code = 0; code < (int32_t)keys.count; code++) {
    if (!(_available & (1 << code))) continue;
    [items addObject:[UIAction actionWithTitle:system_title(keys[code]) image:nil identifier:nil
                                       handler:^(__kindof UIAction *action) {
      self->_acted = YES;
      if (gpui_host_edit_menu_action) gpui_host_edit_menu_action(token, code);
      if (self->_wake) self->_wake();
    }]];
  }
  // 没有可用动作时不弹空菜单。
  return items.count ? [UIMenu menuWithChildren:items] : nil;
}

- (CGRect)editMenuInteraction:(UIEditMenuInteraction *)interaction
   targetRectForConfiguration:(UIEditMenuConfiguration *)configuration {
  return _rect;
}

- (void)editMenuInteraction:(UIEditMenuInteraction *)interaction
willDismissMenuForConfiguration:(UIEditMenuConfiguration *)configuration
                   animator:(id<UIEditMenuInteractionAnimating>)animator {
  if (_ignoreDismiss > 0) {
    _ignoreDismiss--;
    return;
  }
  int32_t token = _token;
  _visible = NO;
  // 用户点到别处或菜单被系统收起。等运行循环转一圈：选了菜单项时动作会先执行（_acted），
  // 此时框架自己会决定菜单去留，不能再把令牌作废。
  dispatch_async(dispatch_get_main_queue(), ^{
    if (self->_acted || self->_visible || token != self->_token) return;
    if (gpui_host_edit_menu_dismissed) gpui_host_edit_menu_dismissed(token);
    if (self->_wake) self->_wake();
  });
}

// ── 放大镜 ──
// 系统放大镜只有 iOS 17 起的 UITextLoupeSession；iOS 16 没有公开的放大镜接口，不显示放大镜，
// 拖动手柄时仍可以看到手柄和选区。

- (void)showMagnifierFocus:(CGPoint)focus finger:(CGPoint)finger {
  if (@available(iOS 17.0, *)) {
    UIView *view = _view;
    if (!view) return;
    // 放大镜跟着插入点（框架给的被放大的点）走，不是手指：手指在手柄下面，会挡住文字。
    CGRect caret = CGRectMake(focus.x - 1, focus.y - 10, 2, 20);
    UITextLoupeSession *session = _loupe;
    if (!session) {
      session = [UITextLoupeSession beginLoupeSessionAtPoint:focus fromSelectionWidgetView:nil inView:view];
      _loupe = session;
    }
    [session moveToPoint:finger withCaretRect:caret trackingCaret:YES];
  }
}

- (void)hideMagnifier {
  if (@available(iOS 17.0, *)) {
    [(UITextLoupeSession *)_loupe invalidate];
    _loupe = nil;
  }
}
@end
#endif
#endif

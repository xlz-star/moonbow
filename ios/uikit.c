#ifdef __APPLE__
#include <TargetConditionals.h>
#if TARGET_OS_IOS
#import "GPUIInternal.h"
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <QuartzCore/QuartzCore.h>
#include "moonbit.h"
#include "../background/background.h"
#include "../internal/native_gpu/waker.h"

// 与 internal/mobile/run.mbt 的 event 对应。所有 MoonBit 回调都在主线程执行。
enum { Active, Inactive, Disconnect, Tap, ScrollStart, ScrollMove, ScrollEnd, MemoryWarning, LongPress };
enum { BackStart = 14, BackMove, BackCancel, PanStart = 18, PanMove, PanEnd, PanCancel, BackRelease = 23 };
enum { TouchDown = 24, TouchMove, TouchUp, TouchCancel };
typedef double (*Frame)(uint64_t, uint32_t, uint32_t, float, int32_t);
typedef int32_t (*Event)(int32_t, float, float, float, float);
typedef void (*Edit)(moonbit_string_t, int32_t, int32_t, int32_t, int32_t);
typedef int32_t (*Key)(moonbit_string_t, int32_t);
typedef void (*Deliver)(int32_t, int64_t, moonbit_string_t, moonbit_string_t, moonbit_bytes_t);
static Deliver deliver;
static void (^sendMessage)(GPUIRequest, int64_t, NSString *, NSString *, NSData *);
static void (^activeChanged)(BOOL);
static Frame frame;
static Event event;
static Edit edit;
static Key key;
static UIColor *background;

// MoonBit 入口，由 ios/run.mbt 在启动时登记（gpui_ios_bind_host）。
typedef int32_t (*HostPointer)(int32_t, int32_t, float, float, double, int32_t);
typedef int32_t (*HostMenuAction)(int32_t, int32_t);
typedef void (*HostMenuDismissed)(int32_t);
typedef void (*HostViewEvent)(moonbit_string_t, int32_t, moonbit_string_t);
typedef moonbit_string_t (*HostViewHitTest)(float, float);
typedef void (*HostViewsReset)(void);
typedef void (*HostAccessibilityActive)(int32_t);
typedef int32_t (*HostAccessibilityAction)(moonbit_string_t, int32_t, int32_t, moonbit_string_t);
typedef int32_t (*HostAccessibilityDismiss)(void);
typedef void (*HostLocales)(moonbit_string_t);
typedef void (*HostTextScale)(float);
typedef void (*HostInsets)(float, float, float, float, float);
int32_t (*gpui_host_pointer)(int32_t, int32_t, float, float, double, int32_t);
int32_t (*gpui_host_edit_menu_action)(int32_t, int32_t);
void (*gpui_host_edit_menu_dismissed)(int32_t);
void (*gpui_host_view_event)(moonbit_string_t, int32_t, moonbit_string_t);
moonbit_string_t (*gpui_host_view_hit_test)(float, float);
void (*gpui_host_views_reset)(void);
void (*gpui_host_accessibility_active)(int32_t);
int32_t (*gpui_host_accessibility_action)(moonbit_string_t, int32_t, int32_t, moonbit_string_t);
int32_t (*gpui_host_accessibility_dismiss)(void);
void (*gpui_host_locales)(moonbit_string_t);
static HostTextScale host_text_scale;
static HostInsets host_insets;
static BOOL edge_to_edge;
static int32_t status_icons;

// 画布要不要铺满屏幕，以及安全区和键盘尺寸的入口，见 internal/mobile/insets.mbt。
void gpui_mobile_bind_insets(int32_t edge, HostInsets insets) {
  edge_to_edge = edge != 0;
  host_insets = insets;
}

void gpui_ios_bind_host(HostPointer pointer, HostMenuAction menuAction, HostMenuDismissed menuDismissed,
                        HostViewEvent viewEvent, HostViewHitTest viewHitTest, HostViewsReset viewsReset,
                        HostAccessibilityActive accessibilityActive, HostAccessibilityAction accessibilityAction,
                        HostAccessibilityDismiss accessibilityDismiss, HostLocales locales,
                        HostTextScale textScale) {
  gpui_host_pointer = pointer;
  gpui_host_edit_menu_action = menuAction;
  gpui_host_edit_menu_dismissed = menuDismissed;
  gpui_host_view_event = viewEvent;
  gpui_host_view_hit_test = viewHitTest;
  gpui_host_views_reset = viewsReset;
  gpui_host_accessibility_active = accessibilityActive;
  gpui_host_accessibility_action = accessibilityAction;
  gpui_host_accessibility_dismiss = accessibilityDismiss;
  gpui_host_locales = locales;
  host_text_scale = textScale;
}

static moonbit_string_t to_moon(NSString *text) { return gpui_to_moon(text); }

static NSString *from_moon(moonbit_string_t text) { return gpui_from_moon(text); }

moonbit_string_t gpui_mobile_clipboard_text(void) {
  return to_moon(UIPasteboard.generalPasteboard.string ?: @"");
}

// 只问类型，不会触发“允许粘贴”的提示。
int32_t gpui_mobile_clipboard_has_text(void) {
  return UIPasteboard.generalPasteboard.hasStrings;
}

void gpui_mobile_set_clipboard_text(moonbit_string_t text) {
  UIPasteboard.generalPasteboard.string = from_moon(text);
}

@interface GPUIEditor : UITextView
@property(nonatomic) BOOL syncing;
@property(nonatomic) BOOL changed;
@property(nonatomic) int32_t keyboardOptions;
- (void)configureKeyboard:(int32_t)options;
- (void)flushEdits;
@end

@interface GPUIViewController () <UITextViewDelegate, UIGestureRecognizerDelegate>
@property(nonatomic, strong) GPUIEditor *editor;
@property(nonatomic, readonly) UIView *surface;
@property(nonatomic, readonly) GPUIPlatformViewContainer *platformViews;
@property(nonatomic, readonly) GPUIEditMenu *editMenu;
@property(nonatomic, readonly) GPUIAccessibility *a11y;
- (void)applyBackground;
- (void)wake;
- (void)activate;
- (void)deactivate;
- (void)disconnect;
- (void)updateAccessibility;
- (void)pushLocales;
- (void)relayDown:(UITouch *)touch;
- (void)relayPhase:(int32_t)phase touches:(NSSet<UITouch *> *)touches;
- (void)endClaim;
@end

@interface GPUITouchRelay : UIGestureRecognizer
@property(nonatomic, copy) void (^phase)(int32_t phase, NSSet<UITouch *> *touches);
@end

static __weak GPUIViewController *current;

void gpui_ios_bind(void (^send)(GPUIRequest, int64_t, NSString *, NSString *, NSData *),
                   void (^active)(BOOL)) {
  sendMessage = [send copy];
  activeChanged = [active copy];
}

int32_t gpui_mobile_send(int32_t kind, int64_t token, moonbit_string_t name,
                         moonbit_string_t method, moonbit_bytes_t bytes) {
  if (!sendMessage) return 0;
  // Swift 可以跨 await 持有参数。借用的 MoonBit 内存只在本次调用期间有效。
  sendMessage(kind, token, from_moon(name), from_moon(method),
              [NSData dataWithBytes:bytes length:Moonbit_array_length(bytes)]);
  return 1;
}

void gpui_ios_deliver(GPUIDelivery kind, int64_t token, NSString *name, NSString *message, NSData *payload) {
  NSCAssert(NSThread.isMainThread && deliver, @"GPUI engine must be running on the main thread");
  moonbit_bytes_t bytes = moonbit_empty_int8_array;
  if (payload.length) {
    bytes = moonbit_make_bytes_raw((int32_t)payload.length);
    memcpy(bytes, payload.bytes, payload.length);
  }
  deliver(kind, token, to_moon(name), to_moon(message), bytes);
  [current wake];
}

// 系统输入法需要真正的 UITextInput（组字、联想、听写和选区）。将 UITextView 放在
// 不透明的 Metal 视图背后，定位在实际光标处，所有可见的文字仍由框架绘制。
@implementation GPUIEditor
- (void)flushEdits {
  if (!self.changed || self.syncing) return;
  self.changed = NO;
  NSRange selection = self.selectedRange;
  UITextRange *mark = self.markedTextRange;
  int32_t start = -1, end = -1;
  if (mark) {
    start = (int32_t)[self offsetFromPosition:self.beginningOfDocument toPosition:mark.start];
    end = (int32_t)[self offsetFromPosition:self.beginningOfDocument toPosition:mark.end];
  }
  edit(to_moon(self.text), (int32_t)selection.location, (int32_t)NSMaxRange(selection), start, end);
}

- (void)unmarkText {
  [super unmarkText];
  // 接受原样的组字不会触发 textViewDidChange。
  if (!self.syncing) {
    self.changed = YES;
    [current wake];
  }
}

- (void)deleteBackward {
  if (self.hasText || self.markedTextRange) {
    [super deleteBackward];
  } else {
    key(to_moon(@"backspace"), 0);
    [current wake];
  }
}

- (void)finishInput {
  if (!self.isFirstResponder || self != current.editor) return;
  if (self.markedTextRange) [self unmarkText];
  [self flushEdits];
  key(to_moon(@"enter"), 0);
  [current wake];
}

// 选区和手柄都由画布画。这个编辑器藏在画布下面，但系统的选区手柄放在窗口层的容器里，会盖到
// 画布上（插入点处的两个黑色圆点）；不给选区矩形，系统就不画。
- (NSArray<UITextSelectionRect *> *)selectionRectsForRange:(UITextRange *)range {
  return @[];
}

- (BOOL)canPerformAction:(SEL)action withSender:(id)sender {
  if (self.secureTextEntry && (action == @selector(copy:) || action == @selector(cut:))) return NO;
  return [super canPerformAction:action withSender:sender];
}

- (void)copy:(id)sender {
  if (!self.secureTextEntry) [super copy:sender];
}

- (void)cut:(id)sender {
  if (!self.secureTextEntry) [super cut:sender];
}

- (NSUndoManager *)undoManager {
  return self.secureTextEntry ? nil : super.undoManager;
}

- (void)configureKeyboard:(int32_t)options {
  // 与 internal/mobile/input.mbt 的 keyboard_flags 对应。系统数字键盘没有回车键。
  enum { Number = 1, Done = 2, OneTimeCode = 4, Email = 8, Password = 16, Next = 32,
         Url = 128, Decimal = 256 };
  if (options == _keyboardOptions) return;
  _keyboardOptions = options;
  BOOL secure = (options & Password) != 0;
  if (secure != self.secureTextEntry) {
    // 编辑器由所有字段共享，先清空旧内容，再切换安全模式。
    self.text = @"";
    self.secureTextEntry = secure;
    self.spellCheckingType = secure ? UITextSpellCheckingTypeNo : UITextSpellCheckingTypeDefault;
    if (@available(iOS 17.0, *)) {
      self.inlinePredictionType = secure ? UITextInlinePredictionTypeNo : UITextInlinePredictionTypeDefault;
    }
    if (@available(iOS 18.0, *)) {
      self.writingToolsBehavior = secure ? UIWritingToolsBehaviorNone : UIWritingToolsBehaviorDefault;
    }
  }
  self.keyboardType = (options & Number) ? UIKeyboardTypeNumberPad :
                      (options & Decimal) ? UIKeyboardTypeDecimalPad :
                      (options & Url) ? UIKeyboardTypeURL :
                      (options & Email) ? UIKeyboardTypeEmailAddress : UIKeyboardTypeDefault;
  self.returnKeyType = (options & Next) ? UIReturnKeyNext :
                       (options & Done) ? UIReturnKeyDone : UIReturnKeyDefault;
  self.textContentType = secure ? UITextContentTypePassword :
                         (options & OneTimeCode) ? UITextContentTypeOneTimeCode :
                         (options & Email) ? UITextContentTypeEmailAddress : nil;
  if ((options & (Number | Decimal)) && (options & (Done | Next))) {
    UIToolbar *bar = [[UIToolbar alloc] init];
    UIBarButtonItem *button;
    if (options & Next) {
      button = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"chevron.forward"]
                                             style:UIBarButtonItemStylePlain target:self action:@selector(finishInput)];
      button.accessibilityLabel = @"Next";
    } else {
      button = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                          target:self action:@selector(finishInput)];
    }
    bar.items = @[[UIBarButtonItem flexibleSpaceItem], button];
    [bar sizeToFit];
    self.inputAccessoryView = bar;
  } else {
    self.inputAccessoryView = nil;
  }
  if (self.isFirstResponder) [self reloadInputViews];
}
@end

void gpui_mobile_sync_editor(int32_t focus, moonbit_string_t text, int32_t changed,
                             int32_t start, int32_t end, int32_t reset, int32_t options,
                             float x, float y, float height) {
  GPUIEditor *editor = current.editor;
  editor.syncing = YES;
  if (reset && editor.markedTextRange) [editor unmarkText];
  if (focus < 0) {
    [editor resignFirstResponder];
    editor.text = @"";
    [editor configureKeyboard:0];
  } else {
    BOOL wasSecure = editor.secureTextEntry;
    [editor configureKeyboard:options];
    if (changed || wasSecure != editor.secureTextEntry) editor.text = from_moon(text);
    NSRange selection = NSMakeRange(start, end - start);
    if (!NSEqualRanges(editor.selectedRange, selection)) editor.selectedRange = selection;
    editor.frame = [current.surface convertRect:CGRectMake(x, y, 2, MAX(1, height)) toView:editor.superview];
    if (!editor.isFirstResponder) [editor becomeFirstResponder];
  }
  editor.syncing = NO;
}

@implementation GPUIViewController {
  GPUISurfaceView *_surface;
  CADisplayLink *_link;
  NSTimer *_timer;
  BOOL _active;
  CGSize _viewport;
  CGPoint _anchor, _velocity;
  CGPoint _pressOrigin;
  BOOL _suppressPress;
  BOOL _pressed;
  int _panKind;
  CGFloat _backDirection;
  CFTimeInterval _lastTick;
  // 触点最后一次真的挪了位置、最后一次抬起的时刻（`UITouch.timestamp`），定松手速度用。
  NSTimeInterval _movedAt, _liftedAt;
  // 键盘动画在这个时刻之前结束，期间画布高度按呈现层逐帧跟随
  CFTimeInterval _keyboardUntil;
  // 原始触点：UITouch 到触点编号的对应，以及框架接管序列后被临时关掉的单指识别器。
  NSMutableArray *_touchSlots;
  BOOL _claimed;
  UITapGestureRecognizer *_tap;
  UIPanGestureRecognizer *_pan;
  UILongPressGestureRecognizer *_press;
  // 读屏：读屏或其它无障碍服务开着，或有客户端查询过元素时订阅语义树。
  BOOL _a11yOn;
  BOOL _a11yQueried;
  NSString *_locales;
  // 上次交给框架的系统文字大小档位
  UIContentSizeCategory _contentSize;
  // 画布铺满屏幕时量键盘用：从键盘上沿到屏幕底边
  UIView *_keyboard;
  // 键盘开着时接键盘参考线的约束；铺满屏幕时另有一条在键盘收起后接安全区底边，见 setKeyboardHidden:
  NSLayoutConstraint *_docked, *_resting;
  BOOL _keyboardHidden;
}

- (UIView *)surface { return _surface; }

- (UIStatusBarStyle)preferredStatusBarStyle {
  // 应用用 `Window::set_system_bars` 指定过：1 浅色，2 深色
  if (status_icons) return status_icons == 1 ? UIStatusBarStyleLightContent : UIStatusBarStyleDarkContent;
  CGFloat r, g, b;
  [background getRed:&r green:&g blue:&b alpha:NULL];
  return 0.299 * r + 0.587 * g + 0.114 * b > 0.5 ? UIStatusBarStyleDarkContent : UIStatusBarStyleLightContent;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  if (@available(iOS 17.0, *)) {
    [self registerForTraitChanges:@[UITraitUserInterfaceStyle.class, UITraitLayoutDirection.class,
                                    UITraitDisplayScale.class, UITraitPreferredContentSizeCategory.class]
                       withAction:@selector(wake)];
  }
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboardWillChange:)
                                             name:UIKeyboardWillChangeFrameNotification object:nil];
  self.view.backgroundColor = background;
  _surface = [[GPUISurfaceView alloc] init];
  _surface.backgroundColor = background;
  _surface.translatesAutoresizingMaskIntoConstraints = NO;
  // 多指手势需要一次收到所有触点
  _surface.multipleTouchEnabled = YES;
  [self.view addSubview:_surface];
  if (edge_to_edge) {
    _keyboard = [[UIView alloc] init];
    _keyboard.userInteractionEnabled = NO;
    _keyboard.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view insertSubview:_keyboard belowSubview:_surface];
    _docked = [_keyboard.topAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor];
    _resting = [_keyboard.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor];
    [NSLayoutConstraint activateConstraints:@[
      [_surface.topAnchor constraintEqualToAnchor:self.view.topAnchor],
      [_surface.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
      [_surface.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
      [_surface.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
      _docked,
      [_keyboard.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
      [_keyboard.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
      [_keyboard.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];
  } else {
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *bottom = [_surface.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor];
    bottom.priority = UILayoutPriorityDefaultHigh;
    _docked = [_surface.bottomAnchor constraintLessThanOrEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor];
    [NSLayoutConstraint activateConstraints:@[
      [_surface.topAnchor constraintEqualToAnchor:safe.topAnchor],
      [_surface.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
      [_surface.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
      _docked,
      bottom,
    ]];
  }
  __weak GPUIViewController *weak = self;
  void (^wake)(void) = ^{ [weak wake]; };
  _editMenu = [[GPUIEditMenu alloc] initWithView:_surface wake:wake];
  _a11y = [[GPUIAccessibility alloc] initWithSurface:_surface];
  _a11y.wake = wake;
  _surface.accessibility = _a11y;
  _surface.onAccessibilityQuery = ^{
    // 读屏、切换控制、Accessibility Inspector 和 UI 测试都从这里查询元素。订阅推迟到这次
    // 查询之外，MoonBit 的更新不在系统的无障碍回调里执行。
    GPUIViewController *strong = weak;
    if (!strong || strong->_a11yQueried) return;
    strong->_a11yQueried = YES;
    dispatch_async(dispatch_get_main_queue(), ^{ [weak updateAccessibility]; });
  };
  // 原生视图的容器盖在画布上面，大小和画布一致；命中测试只在原生视图上返回非空。
  _platformViews = [[GPUIPlatformViewContainer alloc] init];
  [self.view addSubview:_platformViews];
  [NSLayoutConstraint activateConstraints:@[
    [_platformViews.topAnchor constraintEqualToAnchor:_surface.topAnchor],
    [_platformViews.leadingAnchor constraintEqualToAnchor:_surface.leadingAnchor],
    [_platformViews.trailingAnchor constraintEqualToAnchor:_surface.trailingAnchor],
    [_platformViews.bottomAnchor constraintEqualToAnchor:_surface.bottomAnchor],
  ]];
  self.editor = [[GPUIEditor alloc] init];
  self.editor.delegate = self;
  self.editor.backgroundColor = UIColor.clearColor;
  self.editor.textColor = UIColor.clearColor;
  self.editor.tintColor = UIColor.clearColor;
  self.editor.textContainerInset = UIEdgeInsetsZero;
  self.editor.textContainer.lineFragmentPadding = 0;
  self.editor.autocapitalizationType = UITextAutocapitalizationTypeNone;
  self.editor.autocorrectionType = UITextAutocorrectionTypeNo;
  self.editor.isAccessibilityElement = NO;
  [self.view insertSubview:self.editor belowSubview:_surface];
  _tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tap:)];
  _pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pan:)];
  _pan.maximumNumberOfTouches = 1;
  _press = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(longPress:)];
  _press.minimumPressDuration = 0.5;
  _press.allowableMovement = 8;
  _press.allowedTouchTypes = @[@(UITouchTypeDirect)];
  // 轻点、长按和拖动共享首个触点的位置，滚动与长按由 UIKit 互斥识别。
  _tap.delegate = self;
  // 手势胜负由下面的仲裁处理。保留 responder 的系统取消通知。
  _tap.cancelsTouchesInView = _pan.cancelsTouchesInView = _press.cancelsTouchesInView = NO;
  [_tap requireGestureRecognizerToFail:_press];
  // 原始触点中继永不识别，只把每个触点转给框架（多指手势和单指平移由框架识别）。
  GPUITouchRelay *relay = [[GPUITouchRelay alloc] initWithTarget:nil action:nil];
  relay.phase = ^(int32_t phase, NSSet<UITouch *> *touches) { [weak relayPhase:phase touches:touches]; };
  [_surface addGestureRecognizer:relay];
  [_surface addGestureRecognizer:_tap];
  [_surface addGestureRecognizer:_pan];
  [_surface addGestureRecognizer:_press];
}

- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  [self applyBackground];
}

// 窗口底色（`Window::set_background`，没设过时是 `run` 的 `background`）：画布外的条带——状态栏区域、
// 横屏的安全区、键盘后面——和系统栏图标的明暗都跟着它。
- (void)applyBackground {
  if (!self.isViewLoaded) return;
  // 导航栈的状态栏和透明导航栏由 UIKit 着色。只适配它们背后的安全区，保留页面底色。
  if (self.navigationController && !self.navigationController.navigationBarHidden) {
    self.view.backgroundColor = UIColor.systemBackgroundColor;
  } else {
    self.view.backgroundColor = background;
  }
  _surface.backgroundColor = background;
  [self setNeedsStatusBarAppearanceUpdate];
}

// 和 Swift 导航栈共存。只在可见时持有显示链接，离开页面后允许控制器释放。
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  if (_link) return;
  NSAssert(frame && !current, @"Start GPUI first and present one GPUI view at a time");
  current = self;
  _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
  _link.paused = YES;
  NSInteger hz = self.view.window.windowScene.screen.maximumFramesPerSecond;
  if (hz > 60) _link.preferredFrameRateRange = CAFrameRateRangeMake(30, hz, hz);
  [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
  NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
  UIScene *scene = self.view.window.windowScene;
  [center addObserver:self selector:@selector(sceneChanged:) name:UISceneDidActivateNotification object:scene];
  [center addObserver:self selector:@selector(sceneChanged:) name:UISceneWillDeactivateNotification object:scene];
  [center addObserver:self selector:@selector(sceneChanged:) name:UISceneDidDisconnectNotification object:scene];
  for (NSNotificationName name in @[UIAccessibilityReduceMotionStatusDidChangeNotification,
                                    UIAccessibilityReduceTransparencyStatusDidChangeNotification,
                                    UIAccessibilityDarkerSystemColorsStatusDidChangeNotification]) {
    [center addObserver:self selector:@selector(traitsChanged:) name:name object:nil];
  }
  [center addObserver:self selector:@selector(accessibilityChanged:) name:UIAccessibilityVoiceOverStatusDidChangeNotification object:nil];
  [center addObserver:self selector:@selector(accessibilityChanged:) name:UIAccessibilitySwitchControlStatusDidChangeNotification object:nil];
  [center addObserver:self selector:@selector(localeChanged:) name:NSCurrentLocaleDidChangeNotification object:nil];
  if (scene.activationState == UISceneActivationStateForegroundActive) [self activate];
}

- (void)sceneChanged:(NSNotification *)note {
  if ([note.name isEqual:UISceneDidActivateNotification]) [self activate];
  else if ([note.name isEqual:UISceneWillDeactivateNotification]) [self deactivate];
  else [self disconnect];
}

- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  [self disconnect];
}

- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  // 旋转或键盘伸缩后旧的触点可能已经落到另一个控件上。
  if (!CGSizeEqualToSize(_viewport, _surface.bounds.size)) {
    _suppressPress = YES;
    [self cancelPan];
    [self stopMomentum];
    _viewport = _surface.bounds.size;
  }
  [self wake];
}

- (void)didReceiveMemoryWarning {
  [super didReceiveMemoryWarning];
  if (self == current) event(MemoryWarning, _active ? 1 : 0, 0, 0, 0);
}

#if __IPHONE_OS_VERSION_MIN_REQUIRED < 170000
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
  [super traitCollectionDidChange:previous];
  if (@available(iOS 17.0, *)) return;
  [self wake];
}
#endif

- (void)traitsChanged:(NSNotification *)notification { [self wake]; }

- (void)accessibilityChanged:(NSNotification *)notification { [self updateAccessibility]; }

- (void)localeChanged:(NSNotification *)notification {
  [self pushLocales];
  [self wake];
}

// 系统语言偏好交给框架（启动、回到前台和系统通知时）。布局方向也由它推出，不再单独传。
- (void)pushLocales {
  if (!gpui_host_locales) return;
  NSString *joined = [NSLocale.preferredLanguages componentsJoinedByString:@"\n"];
  if ([joined isEqualToString:_locales]) return;
  _locales = joined;
  gpui_host_locales(to_moon(joined));
}

// 系统的文字大小：正文字号和标准档（17）的比，包括辅助功能的大字号档。档位变化会触发一帧，在画之前
// 交给框架。
- (void)pushTextScale {
  UIContentSizeCategory category = self.traitCollection.preferredContentSizeCategory;
  if ([category isEqualToString:_contentSize]) return;
  _contentSize = category;
  UIFont *body = [UIFont preferredFontForTextStyle:UIFontTextStyleBody compatibleWithTraitCollection:self.traitCollection];
  host_text_scale(body.pointSize / 17);
}

- (void)updateAccessibility {
  BOOL want = _active && (UIAccessibilityIsVoiceOverRunning() || UIAccessibilityIsSwitchControlRunning() || _a11yQueried);
  if (want == _a11yOn) return;
  _a11yOn = want;
  if (gpui_host_accessibility_active) gpui_host_accessibility_active(want);
  if (!want) [_a11y reset];
  [self wake];
}

// ── 原始触点 ──

- (NSInteger)slotForTouch:(UITouch *)touch create:(BOOL)create {
  if (!_touchSlots) _touchSlots = [NSMutableArray array];
  NSInteger free = -1;
  for (NSUInteger i = 0; i < _touchSlots.count; i++) {
    id entry = _touchSlots[i];
    if (entry == touch) return (NSInteger)i;
    if (entry == NSNull.null && free < 0) free = (NSInteger)i;
  }
  if (!create) return -1;
  if (free >= 0) {
    _touchSlots[free] = touch;
    return free;
  }
  [_touchSlots addObject:touch];
  return (NSInteger)_touchSlots.count - 1;
}

- (NSUInteger)activeTouchCount {
  NSUInteger count = 0;
  for (id entry in _touchSlots) if (entry != NSNull.null) count++;
  return count;
}

// 框架接管了这个触摸序列：取消自己的单指识别，序列结束后再恢复。
- (void)claimSequence {
  if (_claimed) return;
  _claimed = YES;
  _suppressPress = YES;
  [self cancelPan];
  _tap.enabled = _pan.enabled = _press.enabled = NO;
}

- (void)endClaim {
  if (!_claimed) return;
  _claimed = NO;
  _tap.enabled = _pan.enabled = _press.enabled = YES;
}

- (void)forwardPhase:(int32_t)phase slot:(NSInteger)slot touch:(UITouch *)touch more:(BOOL)more {
  CGPoint point = [touch locationInView:_surface];
  if (gpui_host_pointer((int32_t)phase, (int32_t)slot, point.x, point.y, touch.timestamp * 1000, more)) [self claimSequence];
}

// 按下只转发一次：轻点识别器的代理和中继识别器谁先收到谁转发，必须先于单指的 TouchDown。
- (void)relayDown:(UITouch *)touch {
  if (!gpui_host_pointer || !_active || [self slotForTouch:touch create:NO] >= 0) return;
  [self forwardPhase:0 slot:[self slotForTouch:touch create:YES] touch:touch more:NO];
}

- (void)relayPhase:(int32_t)phase touches:(NSSet<UITouch *> *)touches {
  // 手指停住后 UIKit 可能一个事件都不发，或只发位置没变的移动，`velocityInView` 停在停住之前的值上。
  for (UITouch *touch in touches) {
    if (phase == 2) _liftedAt = touch.timestamp;
    else if (phase == 1 && !CGPointEqualToPoint([touch locationInView:_surface], [touch previousLocationInView:_surface]))
      _movedAt = touch.timestamp;
  }
  if (!gpui_host_pointer || !_active) return;
  NSArray<UITouch *> *list = touches.allObjects;
  for (NSUInteger i = 0; i < list.count; i++) {
    UITouch *touch = list[i];
    if (phase == 0) {
      [self relayDown:touch];
      continue;
    }
    NSInteger slot = [self slotForTouch:touch create:NO];
    if (slot < 0) continue;
    // 同一次回调里有几个触点同时移动时，最后一个到达才让框架统一识别。
    [self forwardPhase:phase slot:slot touch:touch more:phase == 1 && i + 1 < list.count];
    if (phase >= 2) _touchSlots[slot] = NSNull.null;
  }
  if (phase >= 2 && [self activeTouchCount] == 0) [self endClaim];
  [self wake];
}

- (void)wake {
  if (!_active) return;
  [_timer invalidate];
  _timer = nil;
  _link.paused = NO;
}

- (void)activate {
  if (_active) return;
  _active = YES;
  // 系统语言先于第一帧交给应用，kit 文案和布局方向一开始就是对的。
  [self pushLocales];
  event(Active, 0, 0, 0, 0);
  if (activeChanged) activeChanged(YES);
  [self updateAccessibility];
  [self wake];
}

- (void)deactivate {
  if (!_active) return;
  _active = NO;
  _suppressPress = YES;
  [self.editor flushEdits];
  _link.paused = YES;
  [_timer invalidate];
  _timer = nil;
  [self cancelPan];
  [self stopMomentum];
  [_editMenu hide];
  [_editMenu hideMagnifier];
  [self updateAccessibility];
  if (activeChanged) activeChanged(NO);
  event(Inactive, 0, 0, 0, 0);
}

- (void)disconnect {
  if (!_link) return;
  [NSNotificationCenter.defaultCenter removeObserver:self];
  [self deactivate];
  [self.editor unmarkText];
  [self.editor flushEdits];
  [self.editor resignFirstResponder];
  self.editor.syncing = YES;
  self.editor.text = @"";
  [self.editor configureKeyboard:0];
  self.editor.syncing = NO;
  // 原生视图随页面一起销毁；框架重新显示时会重新创建。
  [_platformViews destroyAll];
  if (gpui_host_views_reset) gpui_host_views_reset();
  _a11yQueried = NO;
  [self updateAccessibility];
  [_a11y reset];
  [self endClaim];
  [_touchSlots removeAllObjects];
  [_link invalidate];
  _link = nil;
  event(Disconnect, 0, 0, 0, 0);
  current = nil;
}

- (void)stopMomentum {
  if (!_lastTick) return;
  _lastTick = 0;
  event(ScrollEnd, _anchor.x, _anchor.y, 0, 0);
}

// 键盘完全收起时不看键盘参考线，直接接安全区底边。输入框带工具栏（inputAccessoryView）时，键盘收起后
// UIKit 的参考线停在工具栏的高度，不回到安全区底边，会被当成键盘还开着。通知在键盘的动画里发出，
// 这里改约束并立刻布局，画布跟着同一段动画走。
- (void)setKeyboardHidden:(BOOL)hidden {
  if (hidden == _keyboardHidden) return;
  _keyboardHidden = hidden;
  // 先停用再启用，两条不会同时生效
  (hidden ? _docked : _resting).active = NO;
  (hidden ? _resting : _docked).active = YES;
  [self.view layoutIfNeeded];
}

- (void)keyboardWillChange:(NSNotification *)note {
  UIScreen *screen = self.view.window.screen;
  if (screen) {
    // 接着实体键盘时只剩工具栏露在屏幕里，仍然算开着
    CGRect end = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    end = [self.view convertRect:end fromCoordinateSpace:screen.coordinateSpace];
    [self setKeyboardHidden:!CGRectIntersectsRect(end, self.view.bounds)];
  }
  // 带工具栏的键盘收起时，通知里的时长是 0，动画照常在跑：时长取通知所在的动画
  NSTimeInterval duration = MAX([note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue],
                                UIView.inheritedAnimationDuration);
  _keyboardUntil = CACurrentMediaTime() + duration + 0.1;
  [self wake];
}

- (void)viewSafeAreaInsetsDidChange {
  [super viewSafeAreaInsetsDidChange];
  [self wake];
}

// 画布铺满屏幕时把安全区和键盘的尺寸交给框架，重复传同样的值没有代价。键盘动画期间按呈现层当时的
// 高度算，正在输入的框跟着键盘走；返回真表示动画还没走完，要再来一帧。
- (BOOL)pushInsets {
  UIEdgeInsets safe = self.view.safeAreaInsets;
  CGFloat height = _keyboard.bounds.size.height;
  BOOL following = NO;
  if (CACurrentMediaTime() < _keyboardUntil && _keyboard.layer.animationKeys.count) {
    CALayer *shown = _keyboard.layer.presentationLayer;
    following = shown && fabs(shown.bounds.size.height - height) > 0.5;
    if (following) height = shown.bounds.size.height;
  }
  // 键盘收起时参考线停在安全区底边，这时没有键盘
  host_insets(safe.top, safe.right, safe.bottom, safe.left, height > safe.bottom + 0.5 ? height : 0);
  return following;
}

- (void)tick:(CADisplayLink *)link {
  if (!_active) return;
  link.paused = YES;
  [self.editor flushEdits];
  if (_lastTick) {
    // 按真实帧间隔积分 UIKit 的每毫秒减速率，60 Hz 和 120 Hz 滚动距离相同。
    double dt = MAX(0, link.targetTimestamp - _lastTick);
    _lastTick = link.targetTimestamp;
    double rate = log(UIScrollViewDecelerationRateNormal) * 1000;
    double decay = exp(rate * dt);
    double step = (decay - 1) / rate;
    int32_t moved = event(ScrollMove, _anchor.x, _anchor.y, _velocity.x * step, _velocity.y * step);
    _velocity.x *= decay;
    _velocity.y *= decay;
    // 画面没有因这次位移变化（到头、手指下没有能滚的东西）就停掉惯性，否则静止后的下一次按下仍会
    // 被当作“按停惯性”吞掉。step 为 0 的帧没有位移，不能算停住。
    if ((step > 0 && !moved) || hypot(_velocity.x, _velocity.y) < 10) [self stopMomentum];
  }
  CGFloat scale = _surface.traitCollection.displayScale;
  CGSize size = _surface.bounds.size;
  // 键盘弹出、收起、换高度时，系统在动画里移动画布下沿。按呈现层当时的高度排版，正在输入的框
  // 才跟着键盘走而不是一步跳过去。动画结束或被移除、宽度也在变（旋转）、拿不到呈现层时用最终
  // 尺寸；跟随过一帧就再走一帧，保证停在最终尺寸上。
  BOOL following = NO;
  if (CACurrentMediaTime() < _keyboardUntil && _surface.layer.animationKeys.count) {
    CALayer *shown = _surface.layer.presentationLayer;
    following = shown && fabs(shown.bounds.size.width - size.width) < 0.5 &&
                fabs(shown.bounds.size.height - size.height) > 0.5;
    if (following) size.height = shown.bounds.size.height;
  }
  uint32_t width = (uint32_t)lrint(size.width * scale);
  uint32_t height = (uint32_t)lrint(size.height * scale);
  if (!width || !height) return;
  [self pushTextScale];
  if (edge_to_edge) following = [self pushInsets];
  int traits = (self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark ? 1 : 0)
    | (UIAccessibilityIsReduceMotionEnabled() ? 2 : 0)
    // “增强对比度”打开时系统自己的半透明材质也变得不透明，一起算
    | (UIAccessibilityIsReduceTransparencyEnabled() || UIAccessibilityDarkerSystemColorsEnabled() ? 4 : 0);
  double delay = frame((uintptr_t)(__bridge void *)_surface, width, height, scale, traits);
  if (_lastTick || delay == 0 || following) {
    link.paused = NO;
  } else if (delay > 0 && link.paused) {
    _timer = [NSTimer scheduledTimerWithTimeInterval:delay / 1000 repeats:NO block:^(NSTimer *timer) {
      [self wake];
    }];
  }
}

// 仅轻点识别器使用这个代理。在触点落下时停住惯性，不等到松手或长按超时。
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
  [self relayDown:touch];
  _suppressPress = !_active || _lastTick != 0 || gesture.numberOfTouches > 0;
  if (gesture.numberOfTouches == 0) _pressOrigin = [touch locationInView:_surface];
  [self cancelPress];
  if (!_suppressPress) {
    _pressed = event(TouchDown, _pressOrigin.x, _pressOrigin.y, 0, 0);
    if (_pressed) [self wake];
  }
  if (_lastTick) {
    [self stopMomentum];
    [self wake];
  }
  return YES;
}

- (void)cancelPress {
  if (!_pressed) return;
  _pressed = NO;
  event(TouchCancel, 0, 0, 0, 0);
  [self wake];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)input {
  _suppressPress = YES;
  [self cancelPress];
  [super touchesCancelled:touches withEvent:input];
}

- (void)longPress:(UILongPressGestureRecognizer *)press {
  if (press.state != UIGestureRecognizerStateBegan || !_active || _suppressPress) return;
  [self.editor flushEdits];
  [self cancelPress];
  event(LongPress, _pressOrigin.x, _pressOrigin.y, 0, 0);
  [self wake];
}

- (void)tap:(UITapGestureRecognizer *)tap {
  if (!_active || _suppressPress) return;
  [self.editor flushEdits];
  CGPoint p = [tap locationInView:_surface];
  if (_pressed) {
    _pressed = NO;
    if (!event(TouchUp, p.x, p.y, 0, 0)) return;
  }
  event(Tap, p.x, p.y, 0, 0);
  [self wake];
}

- (void)cancelPan {
  [self cancelPress];
  if (!_panKind || _panKind == TouchMove) {
    _panKind = 0;
    return;
  }
  event(_panKind == BackStart ? BackCancel : _panKind == PanStart ? PanCancel : ScrollEnd,
        _anchor.x, _anchor.y, 0, 0);
  _panKind = 0;
}

- (void)pan:(UIPanGestureRecognizer *)pan {
  if (!_active) return;
  if (pan.state == UIGestureRecognizerStateCancelled || pan.state == UIGestureRecognizerStateFailed) {
    [self cancelPan];
    [self wake];
    return;
  }
  CGFloat width = MAX(1, _surface.bounds.size.width);
  BOOL began = pan.state == UIGestureRecognizerStateBegan;
  BOOL ended = pan.state == UIGestureRecognizerStateEnded;
  if (began) {
    [self stopMomentum];
    [self.editor flushEdits];
    _anchor = _pressOrigin;
  }
  if (!began && !_panKind) return;
  // UIKit 识别成功时 translation 可能仍为零。边缘、手柄命中和跟手进度
  // 都从触点落下算起，列表仍只接收 UIKit 越过滚动阈值后的增量。
  CGPoint delta;
  if (!began && _panKind == ScrollStart) {
    delta = [pan translationInView:_surface];
  } else {
    CGPoint p = [pan locationInView:_surface];
    delta = CGPointMake(p.x - _anchor.x, p.y - _anchor.y);
  }
  // 停住超过 0.1 秒再抬手按速度零算，和其他宿主一致。比的是触点时间戳：主线程卡顿时动作晚到，拿当前时间比
  // 会把正常的甩动判成停住。中继识别器收到抬起早于这里的 `Ended`。
  CGPoint velocity = ended && _liftedAt - _movedAt > 0.1 ? CGPointZero : [pan velocityInView:_surface];
  if (began) {
    BOOL right = _anchor.x > width / 2;
    _backDirection = right ? -1 : 1;
    CGFloat inward = _backDirection * delta.x;
    if (!self.editor.isFirstResponder && (right ? width - _anchor.x : _anchor.x) <= 20 &&
        inward > fabs(delta.y) && event(BackStart, right, 0, inward / width, 0)) {
      _panKind = BackStart;
      _pressed = NO;
    } else if (_pressed && event(TouchMove, _anchor.x + delta.x, _anchor.y + delta.y, 0, 0)) {
      _panKind = TouchMove;
    } else if (fabs(delta.y) > fabs(delta.x) && event(PanStart, _anchor.x, _anchor.y, delta.x, delta.y)) {
      _panKind = PanStart;
      _pressed = NO;
    } else {
      _pressed = NO;
      delta = [pan translationInView:_surface];
      _panKind = ScrollStart;
      event(ScrollStart, _anchor.x, _anchor.y, 0, 0);
    }
  }
  if (_panKind == TouchMove) {
    if (!began && _pressed) event(ended ? TouchUp : TouchMove, _anchor.x + delta.x, _anchor.y + delta.y, 0, 0);
    if (ended) _pressed = NO;
  } else if (_panKind == BackStart) {
    if (!began) event(ended ? BackRelease : BackMove, 0, 0, _backDirection * delta.x / width,
                      _backDirection * velocity.x / width);
  } else if (_panKind == PanStart) {
    if (!began) event(ended ? PanEnd : PanMove, delta.x, delta.y, velocity.x, velocity.y);
  } else {
    [pan setTranslation:CGPointZero inView:_surface];
    if (delta.x || delta.y) event(ScrollMove, _anchor.x, _anchor.y, delta.x, delta.y);
    if (ended) {
      _velocity = velocity;
      if (hypot(_velocity.x, _velocity.y) > 50) _lastTick = CACurrentMediaTime();
      else event(ScrollEnd, _anchor.x, _anchor.y, 0, 0);
    }
  }
  if (ended) _panKind = 0;
  [self wake];
}

- (void)textViewDidChange:(UITextView *)view {
  if (!self.editor.syncing) {
    self.editor.changed = YES;
    [self wake];
  }
}

- (void)textViewDidChangeSelection:(UITextView *)view { [self textViewDidChange:view]; }

- (BOOL)textView:(UITextView *)view shouldChangeTextInRange:(NSRange)range replacementText:(NSString *)text {
  if (![text isEqualToString:@"\n"] || view.markedTextRange) return YES;
  [self.editor flushEdits];
  BOOL handled = key(to_moon(@"enter"), 0);
  [self wake];
  return !handled;
}

// 外接键盘的按下和松开交给框架，返回有没有处理。`extra` 是按下、松开的标志，位的含义见
// internal/mobile/input.mbt 的 key；第 8 位起是键码。
- (BOOL)sendPress:(UIPress *)press extra:(int32_t)extra {
  UIKey *k = press.key;
  NSString *name = k.charactersIgnoringModifiers.lowercaseString;
  switch (k.keyCode) {
    case UIKeyboardHIDUsageKeyboardLeftArrow: name = @"left"; break;
    case UIKeyboardHIDUsageKeyboardRightArrow: name = @"right"; break;
    case UIKeyboardHIDUsageKeyboardUpArrow: name = @"up"; break;
    case UIKeyboardHIDUsageKeyboardDownArrow: name = @"down"; break;
    case UIKeyboardHIDUsageKeyboardEscape: name = @"escape"; break;
    case UIKeyboardHIDUsageKeyboardTab: name = @"tab"; break;
    case UIKeyboardHIDUsageKeyboardReturnOrEnter: name = @"enter"; break;
    case UIKeyboardHIDUsageKeyboardDeleteOrBackspace: name = @"backspace"; break;
    case UIKeyboardHIDUsageKeyboardDeleteForward: name = @"delete"; break;
    default: break;
  }
  if (!name.length) return NO;
  if (!self.editor.isFirstResponder && [name isEqualToString:@" "]) name = @"space";
  [self.editor flushEdits];
  UIKeyModifierFlags f = k.modifierFlags;
  int flags = (f & UIKeyModifierControl ? 1 : 0) | (f & UIKeyModifierAlternate ? 2 : 0)
    | (f & UIKeyModifierShift ? 4 : 0) | (f & UIKeyModifierCommand ? 8 : 0);
  BOOL handled = key(to_moon(name), flags | extra | 64 | (int32_t)k.keyCode << 8);
  [self wake];
  return handled;
}

- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)input {
  if (presses.count == 1 && !self.editor.markedTextRange && [self sendPress:presses.anyObject extra:0]) return;
  [super pressesBegan:presses withEvent:input];
}

- (void)pressesEnded:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)input {
  for (UIPress *press in presses) [self sendPress:press extra:32];
  [super pressesEnded:presses withEvent:input];
}

- (void)pressesCancelled:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)input {
  for (UIPress *press in presses) [self sendPress:press extra:32];
  [super pressesCancelled:presses withEvent:input];
}
@end

// ── 框架 → 宿主的出口 ──

void gpui_mobile_sync_platform_views(moonbit_string_t json) {
  [current.platformViews applySync:from_moon(json)];
}

void gpui_mobile_show_edit_menu(int32_t token, float x, float y, float width, float height, int32_t available) {
  [current.editMenu showToken:token rect:CGRectMake(x, y, width, height) available:available];
}

void gpui_mobile_hide_edit_menu(void) { [current.editMenu hide]; }

void gpui_mobile_magnifier(int32_t visible, float focusX, float focusY, float fingerX, float fingerY,
                           float centerX, float centerY, float scale) {
  if (visible) [current.editMenu showMagnifierFocus:CGPointMake(focusX, focusY) finger:CGPointMake(fingerX, fingerY)];
  else [current.editMenu hideMagnifier];
}

void gpui_mobile_accessibility_tree(moonbit_string_t json) {
  [current.a11y applyUpdate:from_moon(json)];
}

// 框架的窗口底色变了（第一帧和之后每次变化，在提交画面之前）。记在静态变量里：页面被重新创建时
// （Swift 导航栈里 `GPUIViewController` 会创建多次）沿用最新的颜色。
void gpui_mobile_set_background(float r, float g, float b, float a) {
  background = [UIColor colorWithRed:r green:g blue:b alpha:a];
  [current applyBackground];
}

// 应用指定的状态栏图标颜色（`Window::set_system_bars`）：0 跟着底色，1 浅色，2 深色。手势条的颜色
// 由系统按它后面的画面决定，不能指定。
void gpui_mobile_set_system_bars(int32_t status, int32_t navigation) {
  (void)navigation;
  status_icons = status;
  [current setNeedsStatusBarAppearanceUpdate];
}

void gpui_mobile_accessibility_announce(moonbit_string_t text, int32_t assertive) {
  gpui_accessibility_announce(from_moon(text), assertive != 0);
}

// 触点中继：只观察，永远不识别，也不取消或延迟视图收到的触摸。
@implementation GPUITouchRelay
- (instancetype)initWithTarget:(id)target action:(SEL)action {
  if ((self = [super initWithTarget:target action:action])) {
    self.cancelsTouchesInView = NO;
    self.delaysTouchesBegan = NO;
    self.delaysTouchesEnded = NO;
  }
  return self;
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { self.phase(0, touches); }
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { self.phase(1, touches); }
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { self.phase(2, touches); }
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { self.phase(3, touches); }
- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)other { return NO; }
- (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer *)other { return NO; }
@end

void gpui_ios_wake(void) { [current wake]; }

// 后台线程不接触 UIKit 或 MoonBit 对象。
static void wake_main(void) {
  dispatch_async(dispatch_get_main_queue(), ^{ [current wake]; });
}

@interface GPUIWindowSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

@implementation GPUIWindowSceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
  gpui_ios_restore_state(session.stateRestorationActivity);
  [self scene:scene openURLContexts:options.URLContexts];
  for (NSUserActivity *activity in options.userActivities) [self scene:scene continueUserActivity:activity];
  self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
  self.window.rootViewController = [[GPUIViewController alloc] init];
  [self.window makeKeyAndVisible];
}

- (void)scene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)contexts {
  for (UIOpenURLContext *context in contexts) gpui_ios_open_link(context.URL);
}

- (void)scene:(UIScene *)scene continueUserActivity:(NSUserActivity *)activity {
  if ([activity.activityType isEqualToString:NSUserActivityTypeBrowsingWeb]) gpui_ios_open_link(activity.webpageURL);
}

- (NSUserActivity *)stateRestorationActivityForScene:(UIScene *)scene { return gpui_ios_saved_state(); }
@end

@interface GPUIApplicationDelegate : UIResponder <UIApplicationDelegate>
@end
@implementation GPUIApplicationDelegate
@end

int32_t gpui_ios_run(Frame draw, Event input, Edit text, Key press, Deliver receive,
                     float r, float g, float b, float a) {
  @autoreleasepool {
    frame = draw;
    event = input;
    edit = text;
    key = press;
    deliver = receive;
    background = [UIColor colorWithRed:r green:g blue:b alpha:a];
    gpui_bg_set_waker(wake_main);
    gpui_native_set_waker(wake_main);
    if (sendMessage) return 1;
    NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
    int argc = (int)args.count;
    char **argv = calloc(argc + 1, sizeof(char *));
    for (int i = 0; i < argc; ++i) argv[i] = strdup(args[i].UTF8String);
    UIApplicationMain(argc, argv, nil, NSStringFromClass(GPUIApplicationDelegate.class));
    for (int i = 0; i < argc; ++i) free(argv[i]);
    free(argv);
  }
  return 0;
}
#endif
#endif

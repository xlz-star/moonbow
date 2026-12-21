#ifdef __APPLE__
#include <TargetConditionals.h>
#if TARGET_OS_IOS
#import "GPUI.h"
#import <QuartzCore/QuartzCore.h>
#include "moonbit.h"
#include "../background/background.h"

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

static moonbit_string_t to_moon(NSString *text) {
  if (!text.length) return moonbit_empty_int16_array;
  moonbit_string_t result = moonbit_make_string_raw((int32_t)text.length);
  [text getCharacters:result range:NSMakeRange(0, text.length)];
  return result;
}

static NSString *from_moon(moonbit_string_t text) {
  if (!Moonbit_array_length(text)) return @"";
  return [NSString stringWithCharacters:text length:Moonbit_array_length(text)];
}

moonbit_string_t gpui_mobile_clipboard_text(void) {
  return to_moon(UIPasteboard.generalPasteboard.string ?: @"");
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
- (void)wake;
- (void)activate;
- (void)deactivate;
- (void)disconnect;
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
  UIView *_surface;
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
}

- (UIView *)surface { return _surface; }

- (UIStatusBarStyle)preferredStatusBarStyle {
  CGFloat r, g, b;
  [background getRed:&r green:&g blue:&b alpha:NULL];
  return 0.299 * r + 0.587 * g + 0.114 * b > 0.5 ? UIStatusBarStyleDarkContent : UIStatusBarStyleLightContent;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  if (@available(iOS 17.0, *)) {
    [self registerForTraitChanges:@[UITraitUserInterfaceStyle.class, UITraitLayoutDirection.class,
                                    UITraitDisplayScale.class] withAction:@selector(wake)];
  }
  self.view.backgroundColor = background;
  _surface = [[UIView alloc] init];
  _surface.backgroundColor = background;
  _surface.translatesAutoresizingMaskIntoConstraints = NO;
  [self.view addSubview:_surface];
  UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
  NSLayoutConstraint *bottom = [_surface.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor];
  bottom.priority = UILayoutPriorityDefaultHigh;
  [NSLayoutConstraint activateConstraints:@[
    [_surface.topAnchor constraintEqualToAnchor:safe.topAnchor],
    [_surface.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
    [_surface.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
    [_surface.bottomAnchor constraintLessThanOrEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor],
    bottom,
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
  UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tap:)];
  UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pan:)];
  pan.maximumNumberOfTouches = 1;
  UILongPressGestureRecognizer *press = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(longPress:)];
  press.minimumPressDuration = 0.5;
  press.allowableMovement = 8;
  press.allowedTouchTypes = @[@(UITouchTypeDirect)];
  // 轻点、长按和拖动共享首个触点的位置，滚动与长按由 UIKit 互斥识别。
  tap.delegate = self;
  // 手势胜负由下面的仲裁处理。保留 responder 的系统取消通知。
  tap.cancelsTouchesInView = pan.cancelsTouchesInView = press.cancelsTouchesInView = NO;
  [tap requireGestureRecognizerToFail:press];
  [_surface addGestureRecognizer:tap];
  [_surface addGestureRecognizer:pan];
  [_surface addGestureRecognizer:press];
}

- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  // 导航栈的状态栏和透明导航栏由 UIKit 着色。只适配它们背后的安全区，保留页面底色。
  if (self.navigationController && !self.navigationController.navigationBarHidden) {
    self.view.backgroundColor = UIColor.systemBackgroundColor;
  } else {
    self.view.backgroundColor = background;
  }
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
  [center addObserver:self selector:@selector(motionChanged:) name:UIAccessibilityReduceMotionStatusDidChangeNotification object:nil];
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
  if (!_active && self == current) event(MemoryWarning, 0, 0, 0, 0);
}

#if __IPHONE_OS_VERSION_MIN_REQUIRED < 170000
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
  [super traitCollectionDidChange:previous];
  if (@available(iOS 17.0, *)) return;
  [self wake];
}
#endif

- (void)motionChanged:(NSNotification *)notification { [self wake]; }

- (void)wake {
  if (!_active) return;
  [_timer invalidate];
  _timer = nil;
  _link.paused = NO;
}

- (void)activate {
  if (_active) return;
  _active = YES;
  event(Active, 0, 0, 0, 0);
  if (activeChanged) activeChanged(YES);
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
    event(ScrollMove, _anchor.x, _anchor.y, _velocity.x * step, _velocity.y * step);
    _velocity.x *= decay;
    _velocity.y *= decay;
    if (hypot(_velocity.x, _velocity.y) < 10) [self stopMomentum];
  }
  CGFloat scale = _surface.traitCollection.displayScale;
  uint32_t width = (uint32_t)lrint(_surface.bounds.size.width * scale);
  uint32_t height = (uint32_t)lrint(_surface.bounds.size.height * scale);
  if (!width || !height) return;
  int traits = (self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark ? 1 : 0)
    | (UIAccessibilityIsReduceMotionEnabled() ? 2 : 0)
    | (self.view.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft ? 4 : 0);
  double delay = frame((uintptr_t)(__bridge void *)_surface, width, height, scale, traits);
  if (_lastTick || delay == 0) {
    link.paused = NO;
  } else if (delay > 0 && link.paused) {
    _timer = [NSTimer scheduledTimerWithTimeInterval:delay / 1000 repeats:NO block:^(NSTimer *timer) {
      [self wake];
    }];
  }
}

// 仅轻点识别器使用这个代理。在触点落下时停住惯性，不等到松手或长按超时。
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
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
                      _backDirection * [pan velocityInView:_surface].x / width);
  } else if (_panKind == PanStart) {
    CGPoint v = [pan velocityInView:_surface];
    if (!began) event(ended ? PanEnd : PanMove, delta.x, delta.y, v.x, v.y);
  } else {
    [pan setTranslation:CGPointZero inView:_surface];
    if (delta.x || delta.y) event(ScrollMove, _anchor.x, _anchor.y, delta.x, delta.y);
    if (ended) {
      _velocity = [pan velocityInView:_surface];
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

- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)input {
  if (presses.count == 1 && !self.editor.markedTextRange) {
    UIKey *k = presses.anyObject.key;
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
    if (name.length) {
      if (!self.editor.isFirstResponder && [name isEqualToString:@" "]) name = @"space";
      [self.editor flushEdits];
      UIKeyModifierFlags f = k.modifierFlags;
      int flags = (f & UIKeyModifierControl ? 1 : 0) | (f & UIKeyModifierAlternate ? 2 : 0)
        | (f & UIKeyModifierShift ? 4 : 0) | (f & UIKeyModifierCommand ? 8 : 0);
      BOOL handled = key(to_moon(name), flags);
      [self wake];
      if (handled) return;
    }
  }
  [super pressesBegan:presses withEvent:input];
}
@end

// 后台线程不接触 UIKit 或 MoonBit 对象。
static void wake_main(void) {
  dispatch_async(dispatch_get_main_queue(), ^{ [current wake]; });
}

@interface GPUIWindowSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

@implementation GPUIWindowSceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
  self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
  self.window.rootViewController = [[GPUIViewController alloc] init];
  [self.window makeKeyAndVisible];
}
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

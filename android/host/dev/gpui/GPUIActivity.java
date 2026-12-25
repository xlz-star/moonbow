package dev.gpui;

import android.animation.ValueAnimator;
import android.app.Activity;
import android.app.ActivityManager;
import android.app.AlertDialog;
import android.content.ClipData;
import android.content.ClipDescription;
import android.content.ClipboardManager;
import android.content.Intent;
import android.content.res.Configuration;
import android.database.ContentObserver;
import android.graphics.Color;
import android.graphics.Insets;
import android.graphics.Matrix;
import android.graphics.Rect;
import android.view.HapticFeedbackConstants;
import android.os.Build;
import android.os.LocaleList;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.provider.Settings;
import android.text.Editable;
import android.text.InputType;
import android.text.Selection;
import android.text.SpannableStringBuilder;
import android.text.method.TextKeyListener;
import android.util.SparseArray;
import android.view.Choreographer;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.Surface;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.VelocityTracker;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.Window;
import android.view.ViewStructure;
import android.view.WindowInsets;
import android.view.WindowInsetsAnimation;
import android.view.WindowInsetsController;
import android.view.WindowManager;
import android.view.autofill.AutofillManager;
import android.view.autofill.AutofillValue;
import android.view.inputmethod.BaseInputConnection;
import android.view.inputmethod.CursorAnchorInfo;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.ExtractedText;
import android.view.inputmethod.ExtractedTextRequest;
import android.view.inputmethod.InputConnection;
import android.view.inputmethod.InputMethodManager;
import android.view.inputmethod.SurroundingText;
import android.view.accessibility.AccessibilityManager;
import android.view.accessibility.AccessibilityNodeProvider;
import android.widget.FrameLayout;
import android.widget.OverScroller;

/** 单窗口宿主。应用可覆写 onCreate 和 onNewIntent 接收启动参数，保留对 super 的调用。 */
public class GPUIActivity extends Activity implements SurfaceHolder.Callback2,
        Choreographer.FrameCallback {
    static { System.loadLibrary("moonbow"); }

    private static native int nativeStart(GPUIMessenger messenger);
    private native void nativeAttach(Surface surface);
    private native void nativeDetach();
    private static native double nativeFrame(int width, int height, float scale, int traits);
    private static native boolean nativeCupertinoScroll();
    private static native boolean nativeEvent(int kind, float x, float y, float dx, float dy);
    private static native void nativeEdit(String text, int start, int end, int markStart, int markEnd);
    private static native boolean nativeKey(String name, int flags);
    // 原始多指触点、系统编辑菜单、原生视图、读屏、系统语言、系统字体大小：和 internal/mobile 的入口一一对应。
    private static native boolean nativePointer(int phase, int id, float x, float y, double time, boolean more);
    private static native boolean nativeEditMenu(int op, int token, int action);
    private static native void nativePlatformView(int op, String id, String message);
    private static native String nativePlatformViewHitTest(float x, float y);
    private static native boolean nativeAccessibility(int op, long node, int action, double a, double b, String text);
    private static native void nativeLocale(String tags);
    private static native void nativeTextScale(float scale);
    private static native boolean nativeEdgeToEdge();
    private static native int nativeSystemBars();
    private static native void nativeInsets(float top, float right, float bottom, float left, float ime);
    // 应用级事件：生命周期、链接、状态恢复，和 internal/mobile/app_events.mbt 对应。
    private static native void nativeLifecycle(int state);
    private static native void nativeOpenLink(String url);
    private static native String nativeSavedState();
    private static native void nativeRestoreState(String text);

    // 与移动端 event 对应。Disconnect (2) 由 nativeDetach 在释放窗口前发出。
    private static final int ACTIVE = 0, INACTIVE = 1, TAP = 3, SCROLL_START = 4,
            SCROLL_MOVE = 5, SCROLL_END = 6, MEMORY_WARNING = 7, LONG_PRESS = 8;
    private static final int DRAG_START = 9, DRAG_MOVE = 10, DRAG_END = 11,
            MOMENTUM_MOVE = 12, MOMENTUM_END = 13;
    private static final int BACK_START = 14, BACK_MOVE = 15, BACK_CANCEL = 16, BACK_INVOKE = 17,
            PAN_START = 18, PAN_MOVE = 19, PAN_END = 20, PAN_CANCEL = 21, CAN_BACK = 22;
    private static final int TOUCH_DOWN = 24, TOUCH_MOVE = 25, TOUCH_UP = 26, TOUCH_CANCEL = 27;
    // 应用的状态，和 @ui.Lifecycle 的顺序一致
    private static final int LIFE_ACTIVE = 0, LIFE_INACTIVE = 1, LIFE_BACKGROUND = 2, LIFE_TERMINATING = 3;
    private static final String SAVED_STATE = "moonbow.state";
    // 最近启动的那个界面代表应用，被它换下的旧界面随后的 onStop、onDestroy 不算数
    private static GPUIActivity owner;
    private boolean started;
    private Object backCallback;
    private boolean previewing;
    private static GPUIActivity current;
    private final Choreographer choreographer = Choreographer.getInstance();
    private long scheduled = -1;
    private SurfaceView view;
    private int width, height;
    private float scale;
    // active：可见并可绘制；focused：窗口拥有焦点，对应框架的前台状态。
    private boolean resumed, active, focused;
    private GPUIPlatformViews platformViews;
    private GPUIEditMenu editMenu;
    private GPUIAccessibility accessibility;
    private AccessibilityManager accessibilityManager;
    private boolean accessibilityActive;
    private String sentLocale;
    private float sentTextScale;
    // 应用还没有画出过画面，并且立即重建也失败了，见 setRenderUnavailable
    private boolean renderUnavailable;
    private AlertDialog errorDialog;
    // 框架已接管当前触摸序列（多指手势、单指平移）：宿主自己的轻点、长按、滚动识别器停用
    private boolean claimed;
    // 正在 nativeFrame 里：这时不能再同步画帧（读屏的查询可能在事件派发中到达）
    private boolean framing;
    private final AccessibilityManager.AccessibilityStateChangeListener accessibilityListener =
            enabled -> syncAccessibility(false);

    // 系统没有“降低透明度”，用“高对比度文字”代替：打开它的人需要文字压在实色上。
    private static final String HIGH_CONTRAST_TEXT = "high_text_contrast_enabled";
    private boolean highContrastText;
    private final ContentObserver contrastObserver = new ContentObserver(new Handler(Looper.getMainLooper())) {
        @Override public void onChange(boolean selfChange) { syncContrast(); }
    };

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        // 插件先注册通道，MoonBit 首帧就能调用它们。
        GPUIPlugins.attach(this);
        int background = nativeStart(GPUIMessenger.shared());
        if (nativeCupertinoScroll()) cupertino = new CupertinoScroll();
        GPUIMessenger.shared().started();
        nativeRestoreState(state == null ? null : state.getString(SAVED_STATE));
        // 重建的界面带着当初的 Intent，里面的链接已经交付过
        if (state == null) openLink(getIntent());
        ime = getSystemService(InputMethodManager.class);
        configureGestures();
        FrameLayout root = new FrameLayout(this);
        rootView = root;
        view = new SurfaceView(this) {
            @Override public boolean onCheckIsTextEditor() { return session != null; }

            @Override public InputConnection onCreateInputConnection(EditorInfo info) {
                if (session == null) return null;
                info.inputType = editorInputType();
                int action = (options & NEXT) != 0 ? EditorInfo.IME_ACTION_NEXT
                        : (options & NEWLINE) != 0 ? EditorInfo.IME_ACTION_NONE | EditorInfo.IME_FLAG_NO_ENTER_ACTION
                        : EditorInfo.IME_ACTION_DONE;
                info.imeOptions = action | EditorInfo.IME_FLAG_NO_FULLSCREEN | EditorInfo.IME_FLAG_NO_EXTRACT_UI;
                if (password()) info.imeOptions |= EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING;
                info.initialSelStart = Selection.getSelectionStart(session.text);
                info.initialSelEnd = Selection.getSelectionEnd(session.text);
                if (Build.VERSION.SDK_INT >= 30 && !password()) info.setInitialSurroundingText(session.text);
                return new Connection(session);
            }

            // 一个 SurfaceView 承载多个字段。虚拟 ID 将迟到的自动填充限制在原字段。
            @Override public void onProvideAutofillVirtualStructure(ViewStructure structure, int flags) {
                if ((options & ONE_TIME_CODE) == 0) return;
                ViewStructure field = structure.newChild(structure.addChildCount(1));
                field.setAutofillId(getAutofillId(), focus);
                field.setClassName("android.widget.EditText");
                field.setAutofillType(AUTOFILL_TYPE_TEXT);
                field.setAutofillHints(new String[]{"smsOTPCode"});
                field.setInputType(editorInputType());
                field.setDataIsSensitive(true);
                field.setFocused(true);
                field.setDimens(Math.round(caretX * scale), Math.round(caretY * scale), 0, 0,
                        1, Math.max(1, Math.round(caretHeight * scale)));
                field.setAutofillValue(AutofillValue.forText(session.text));
            }

            @Override public void autofill(SparseArray<AutofillValue> values) {
                if ((options & ONE_TIME_CODE) == 0) return;
                AutofillValue value = values.get(focus);
                if (value == null || !value.isText()) return;
                startSession(new SpannableStringBuilder(value.getTextValue()));
                Selection.setSelection(session.text, session.text.length());
                dirty = true;
                flushEdits();
                ime.restartInput(this);
                wake();
            }

            // 读屏：把 Moonbow 的语义树呈现成虚拟视图，触摸探索产生的悬停事件交给它命中测试
            @Override public AccessibilityNodeProvider getAccessibilityNodeProvider() {
                return accessibility == null ? null : accessibility.provider();
            }

            @Override public boolean dispatchHoverEvent(MotionEvent event) {
                return accessibility != null && accessibility.dispatchHover(event) || super.dispatchHoverEvent(event);
            }

            @Override public boolean onTouchEvent(MotionEvent event) {
                return touch(event);
            }
        };
        view.getHolder().addCallback(this);
        view.setFocusableInTouchMode(true);
        // 画布得到键盘焦点时，系统默认给整个 View 罩一层高亮。焦点由框架自己画
        view.setDefaultFocusHighlightEnabled(false);
        root.addView(view);
        // 原生视图放在画布上方的透明容器里；触摸先问框架该交给谁
        platformViews = new GPUIPlatformViews(this, platformListener);
        platformViews.setScale(scale);
        root.addView(platformViews.layer(), new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT));
        editMenu = new GPUIEditMenu(view, menuHost);
        accessibility = new GPUIAccessibility(view, accessHost);
        view.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
        accessibilityManager = getSystemService(AccessibilityManager.class);
        accessibilityManager.addAccessibilityStateChangeListener(accessibilityListener);
        getContentResolver().registerContentObserver(
                Settings.Secure.getUriFor(HIGH_CONTRAST_TEXT), false, contrastObserver);
        syncContrast();
        syncLocale();
        syncTextScale();
        setContentView(root);
        view.requestFocus();
        setBackground(background);
    }

    // 画布外的条带（状态栏、导航栏、键盘后面）的底色和系统栏图标的明暗，跟着窗口底色走。启动时是
    // `run` 给的 `background`，之后由 `Window::set_background` 换（jni.c 在 frame 里同步调用）。
    // 只改界面，不回调框架。
    private FrameLayout rootView;
    private int backgroundColor;
    // 键盘动画进行中：最终尺寸先到，画面却要跟着每一帧的高度走
    private boolean imeAnimating;
    private boolean followingKeyboard;

    private void setBackground(int color) {
        backgroundColor = color;
        rootView.setBackgroundColor(color);
        configureInsets(rootView, color);
    }

    // 应用指定了系统栏图标的颜色（`Window::set_system_bars`），jni.c 在 frame 里同步调用。
    // 参数已经记在 jni.c 里，configureInsets 从那里取，Activity 重建时也一样。
    private void setSystemBars(int status, int navigation) {
        configureInsets(rootView, backgroundColor);
    }

    // `icons`：0 跟着底色，1 浅色图标，2 深色图标。
    private static boolean darkIcons(int icons, boolean lightBackground) {
        return icons == 0 ? lightBackground : icons == 2;
    }

    // 画布铺满屏幕时，把遮挡的尺寸按逻辑像素交给框架。键盘从屏幕底边量起。
    private void pushInsets(int top, int right, int bottom, int left, int ime) {
        nativeInsets(top / scale, right / scale, bottom / scale, left / scale, ime / scale);
        wake();
    }

    @android.annotation.TargetApi(30)
    private void pushInsets(WindowInsets insets) {
        Insets safe = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
        pushInsets(safe.top, safe.right, safe.bottom, safe.left, insets.getInsets(WindowInsets.Type.ime()).bottom);
    }

    // 键盘弹出、收起时逐帧更新高度，正在输入的框跟着键盘走。
    @android.annotation.TargetApi(30)
    private void followKeyboard(FrameLayout root) {
        // 换底色时会再来一次。动画中途换掉回调就收不到 onEnd，所以只登记一次
        if (followingKeyboard) return;
        followingKeyboard = true;
        root.setWindowInsetsAnimationCallback(new WindowInsetsAnimation.Callback(
                WindowInsetsAnimation.Callback.DISPATCH_MODE_STOP) {
            @Override public void onPrepare(WindowInsetsAnimation animation) {
                if ((animation.getTypeMask() & WindowInsets.Type.ime()) != 0) imeAnimating = true;
            }

            @Override public WindowInsets onProgress(WindowInsets insets,
                    java.util.List<WindowInsetsAnimation> running) {
                if (imeAnimating) pushInsets(insets);
                return insets;
            }

            @Override public void onEnd(WindowInsetsAnimation animation) {
                if ((animation.getTypeMask() & WindowInsets.Type.ime()) == 0) return;
                imeAnimating = false;
                root.requestApplyInsets();
            }
        });
    }

    @SuppressWarnings("deprecation")
    private void configureInsets(FrameLayout root, int color) {
        Window window = getWindow();
        boolean light = 299 * Color.red(color) + 587 * Color.green(color) + 114 * Color.blue(color) > 127500;
        boolean edge = nativeEdgeToEdge();
        int icons = nativeSystemBars();
        boolean darkStatus = darkIcons(icons / 3, light);
        boolean darkNavigation = darkIcons(icons % 3, light);
        if (Build.VERSION.SDK_INT >= 30) {
            window.setDecorFitsSystemWindows(false);
            window.setStatusBarColor(Color.TRANSPARENT);
            window.setNavigationBarColor(Color.TRANSPARENT);
            int flags = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS
                    | WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS;
            window.getInsetsController().setSystemBarsAppearance(
                    (darkStatus ? WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS : 0)
                            | (darkNavigation ? WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS : 0), flags);
            if (edge) {
                // 三键导航时系统默认在按钮后面垫一层半透明底色，应用自己的画面就透不过去
                window.setNavigationBarContrastEnforced(false);
                root.setOnApplyWindowInsetsListener((v, insets) -> {
                    if (!imeAnimating) pushInsets(insets);
                    return WindowInsets.CONSUMED;
                });
                followKeyboard(root);
                return;
            }
            root.setOnApplyWindowInsetsListener((v, insets) -> {
                // 底部系统栏与键盘重叠，只取各边最大的遮挡宽度。
                Insets safe = insets.getInsets(WindowInsets.Type.systemBars()
                        | WindowInsets.Type.displayCutout() | WindowInsets.Type.ime());
                v.setPadding(safe.left, safe.top, safe.right, safe.bottom);
                return WindowInsets.CONSUMED;
            });
        } else {
            int flags = (darkStatus ? View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR : 0)
                    | (darkNavigation ? View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR : 0);
            if (edge) {
                window.setStatusBarColor(Color.TRANSPARENT);
                window.setNavigationBarColor(Color.TRANSPARENT);
                window.setNavigationBarContrastEnforced(false);
                flags |= View.SYSTEM_UI_FLAG_LAYOUT_STABLE | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
                        | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION;
                root.setOnApplyWindowInsetsListener((v, insets) -> {
                    // Android 10 不区分键盘和导航栏：比导航栏高出来的就是键盘，没有逐帧的动画回调
                    int bottom = insets.getStableInsetBottom();
                    int covered = insets.getSystemWindowInsetBottom();
                    pushInsets(insets.getSystemWindowInsetTop(), insets.getSystemWindowInsetRight(), bottom,
                            insets.getSystemWindowInsetLeft(), covered > bottom ? covered : 0);
                    return insets.consumeSystemWindowInsets();
                });
            } else {
                // Android 10 由 DecorView 和 adjustResize 扣除安全区和键盘。
                window.setStatusBarColor(color);
                window.setNavigationBarColor(color);
            }
            window.getDecorView().setSystemUiVisibility(flags);
        }
    }

    @Override public void onConfigurationChanged(Configuration config) {
        super.onConfigurationChanged(config);
        cancelGesture();
        configureGestures();
        if (platformViews != null) platformViews.setScale(scale);
        syncLocale();
        syncTextScale();
        view.requestApplyInsets();
        wake();
    }

    @Override public void surfaceCreated(SurfaceHolder holder) {
        // 后台重建时键盘或系统栏可能已变动。首帧等 surfaceChanged 给出实际像素尺寸。
        view.requestApplyInsets();
    }

    @Override public void surfaceChanged(SurfaceHolder holder, int format, int w, int h) {
        if (width != w || height != h) cancelGesture();
        width = w;
        height = h;
        updateActive();
        wake();
    }

    @Override public void surfaceRedrawNeeded(SurfaceHolder holder) {
        // 首次显示时焦点可能晚于 Surface。系统在此回调返回后就会展示缓冲区。
        if (!resumed || width == 0 || height == 0) return;
        attach();
        if (scheduled >= 0) {
            choreographer.removeFrameCallback(this);
            scheduled = -1;
        }
        drawFrame(true);
    }

    @Override public void surfaceDestroyed(SurfaceHolder holder) {
        width = height = 0;
        disconnect();
    }

    @Override protected void onStart() {
        super.onStart();
        owner = this;
        started = true;
        syncLifecycle();
    }

    @Override protected void onStop() {
        // 因为配置变化重建时马上会再启动，应用一直看得见
        started = isChangingConfigurations();
        syncLifecycle();
        super.onStop();
    }

    // 应用级的状态，看窗口而不看画布：画布可能还没建好
    private void syncLifecycle() {
        if (owner != this) return;
        nativeLifecycle(!started ? LIFE_BACKGROUND : resumed && hasWindowFocus() ? LIFE_ACTIVE : LIFE_INACTIVE);
        wake();
    }

    @Override protected void onSaveInstanceState(Bundle out) {
        super.onSaveInstanceState(out);
        if (owner == this) out.putString(SAVED_STATE, nativeSavedState());
    }

    @Override protected void onResume() {
        super.onResume();
        resumed = true;
        syncLocale();
        syncTextScale();
        GPUIPlugins.resumed(this);
        updateActive();
        syncLifecycle();
    }

    @Override protected void onPause() {
        resumed = false;
        GPUIPlugins.paused(this);
        deactivate();
        syncLifecycle();
        super.onPause();
    }

    @Override public void onWindowFocusChanged(boolean focused) {
        super.onWindowFocusChanged(focused);
        updateActive();
        syncLifecycle();
    }

    @Override protected void onDestroy() {
        disconnect();
        platformViews.destroyAll();
        editMenu.release();
        accessibilityManager.removeAccessibilityStateChangeListener(accessibilityListener);
        getContentResolver().unregisterContentObserver(contrastObserver);
        GPUIPlugins.detach(this, isChangingConfigurations());
        // 用户退出或应用自己关掉；系统回收时不会走到这里
        if (owner == this && isFinishing()) nativeLifecycle(LIFE_TERMINATING);
        super.onDestroy();
    }

    /** 子类覆写时保留对 super 的调用，插件和应用才能收到新的 Intent。 */
    @Override protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        if (!GPUIPlugins.newIntent(this, intent)) openLink(intent);
    }

    // 链接交给 @ui.App::on_open_link。从最近任务再次打开时系统会重发当初的 Intent，不算新的链接。
    private void openLink(Intent intent) {
        if (intent == null || !Intent.ACTION_VIEW.equals(intent.getAction()) || intent.getDataString() == null
                || (intent.getFlags() & Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) return;
        nativeOpenLink(intent.getDataString());
        wake();
    }

    // 插件发起的请求（宿主分配的 requestCode）交给插件，其余交给子类。
    @Override protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        if (!GPUIPlugins.activityResult(requestCode, resultCode, data)) super.onActivityResult(requestCode, resultCode, data);
    }

    @Override public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        if (!GPUIPlugins.permissionsResult(requestCode, permissions, grantResults)) {
            super.onRequestPermissionsResult(requestCode, permissions, grantResults);
        }
    }

    @Override public void onTrimMemory(int level) {
        super.onTrimMemory(level);
        if (current == this) nativeEvent(MEMORY_WARNING, active ? 1 : 0, 0, 0, 0);
    }

    private void attach() {
        if (current == this) return;
        if (current != null) current.disconnect();
        nativeAttach(view.getHolder().getSurface());
        current = this;
        syncAccessibility(true);
    }

    // 窗口焦点只决定前台状态。vivo 的安全键盘等系统窗口会暂时拿走焦点，期间仍要绘制，
    // 并把输入法的编辑交给框架，与 Flutter 的 inactive 相同。
    private void updateActive() {
        if (!resumed || width == 0 || height == 0) {
            deactivate();
            return;
        }
        if (!active) {
            attach();
            active = true;
            GPUIMessenger.shared().setActive(true);
            wake();
        }
        setFocused(hasWindowFocus());
    }

    // API 33、34 的类型只放在对应的内部类里，旧系统不加载这些类。
    private static class Back33 implements android.window.OnBackInvokedCallback {
        final GPUIActivity host;
        Back33(GPUIActivity host) { this.host = host; }

        static void register(GPUIActivity host, boolean enabled) {
            if (enabled) {
                Back33 callback = Build.VERSION.SDK_INT >= 34 ? new Back34(host) : new Back33(host);
                host.getOnBackInvokedDispatcher().registerOnBackInvokedCallback(
                        android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT, callback);
                host.backCallback = callback;
            } else {
                host.getOnBackInvokedDispatcher().unregisterOnBackInvokedCallback((Back33)host.backCallback);
                host.backCallback = null;
            }
        }

        @Override public void onBackInvoked() {
            if (host.backCallback == this) host.onBackPressed();
        }
    }

    private static final class Back34 extends Back33 implements android.window.OnBackAnimationCallback {
        Back34(GPUIActivity host) { super(host); }

        @Override public void onBackStarted(android.window.BackEvent event) {
            if (host.backCallback != this) return;
            host.cancelGesture();
            host.flushEdits();
            host.previewing = nativeEvent(BACK_START, event.getSwipeEdge(), 0, event.getProgress(), 0);
            host.wake();
        }

        @Override public void onBackProgressed(android.window.BackEvent event) {
            if (host.backCallback != this || !host.previewing) return;
            nativeEvent(BACK_MOVE, 0, 0, event.getProgress(), 0);
            host.wake();
        }

        @Override public void onBackCancelled() {
            if (host.backCallback == this) host.cancelBack();
        }
    }

    private void cancelBack() {
        if (!previewing) return;
        previewing = false;
        nativeEvent(BACK_CANCEL, 0, 0, 0, 0);
        wake();
    }

    private void syncBack() {
        if (Build.VERSION.SDK_INT < 33) return;
        // 根页面交还系统。默认优先级让输入法先处理返回。
        boolean enabled = focused && (previewing || nativeEvent(CAN_BACK, 0, 0, 0, 0));
        if (enabled != (backCallback != null)) Back33.register(this, enabled);
    }

    @SuppressWarnings("deprecation")
    @Override public void onBackPressed() {
        if (active && current == this) {
            previewing = false;
            cancelGesture();
            flushEdits();
            if (nativeEvent(BACK_INVOKE, 0, 0, 0, 0)) {
                wake();
                return;
            }
        }
        super.onBackPressed();
    }

    private void setFocused(boolean value) {
        if (focused == value) return;
        focused = value;
        if (!value) {
            cancelBack();
            cancelGesture();
            syncBack();
        }
        nativeEvent(value ? ACTIVE : INACTIVE, 0, 0, 0, 0);
        wake();
    }

    private void deactivate() {
        if (!active) return;
        active = false;
        flushEdits();
        cancelGesture();
        choreographer.removeFrameCallback(this);
        scheduled = -1;
        setFocused(false);
        GPUIMessenger.shared().setActive(false);
    }

    private void disconnect() {
        if (current != this) return;
        deactivate();
        finishComposition();
        platformViews.suspend();
        editMenu.release();
        renderUnavailable = false;
        syncErrorDialog();
        flushEdits();
        if (session != null) closeEditor();
        nativeDetach();
        current = null;
        syncAccessibility(false);
    }

    // 延迟以毫秒计，零表示下一帧。输入和后台结果能抢先唤醒定时帧。
    private void wake() { schedule(0); }

    private void schedule(long delay) {
        if (!active || (scheduled >= 0 && scheduled <= delay)) return;
        if (scheduled >= 0) choreographer.removeFrameCallback(this);
        scheduled = delay;
        choreographer.postFrameCallbackDelayed(this, delay);
    }

    @Override public void doFrame(long frameTimeNanos) {
        scheduled = -1;
        if (active) drawFrame(false);
    }

    private void drawFrame(boolean synchronous) {
        flushEdits();
        if (cupertino != null && cupertino.coasting()) {
            float delta = cupertino.step(SystemClock.uptimeMillis(), scale);
            if (delta != 0 && !moveCupertino(MOMENTUM_MOVE, delta)) cupertino.stop();
            if (!cupertino.coasting()) nativeEvent(MOMENTUM_END, anchorX, anchorY, 0, 0);
        } else if (cupertino == null && !fling.isFinished()) {
            fling.computeScrollOffset();
            moveScroll(fling.getCurrX(), fling.getCurrY());
            if (fling.isFinished()) cancelGesture();
        }
        Configuration config = getResources().getConfiguration();
        int traits = (config.uiMode & Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES ? 1 : 0;
        if (!ValueAnimator.areAnimatorsEnabled()) traits |= 2;
        if (highContrastText) traits |= 4;
        if (synchronous) traits |= 8;
        framing = true;
        double delay;
        try {
            delay = nativeFrame(width, height, scale, traits);
        } finally {
            framing = false;
        }
        syncBack();
        if (delay == 0 || (cupertino != null ? cupertino.coasting() : !fling.isFinished())) wake();
        else if (delay > 0) schedule((long)Math.ceil(delay));
    }

    // jni.c 在 nativeFrame 里调用。这时弹窗会重入事件分发，等它返回之后再处理。提示显示期间照常画帧，
    // 框架按自己的节奏重试，画出来之后用 false 再调用一次。
    private void setRenderUnavailable(boolean value) {
        renderUnavailable = value;
        view.post(this::syncErrorDialog);
    }

    private void syncErrorDialog() {
        if (!renderUnavailable) {
            if (errorDialog != null) errorDialog.dismiss();
            errorDialog = null;
            return;
        }
        if (errorDialog != null || isFinishing()) return;
        String version = getSystemService(ActivityManager.class).getDeviceConfigurationInfo().getGlEsVersion();
        boolean zh = getResources().getConfiguration().getLocales().get(0).getLanguage().equals("zh");
        // 版本和清单里的 glEsVersion、gles.c 创建的上下文一致
        errorDialog = new AlertDialog.Builder(this)
                .setTitle(zh ? "无法显示应用界面" : "Graphics unavailable")
                .setMessage(zh
                        ? "此应用需要 OpenGL ES 3.0 或更高版本。系统报告的版本为 " + version
                            + "。\n\n请检查图形驱动或换用兼容设备。使用 Android 模拟器时，可切换到 SwiftShader 后重启模拟器。"
                        : "This app requires OpenGL ES 3.0 or later. The system reports " + version
                            + ".\n\nCheck the graphics driver or use a compatible device. On Android Emulator, switch to SwiftShader and restart the emulator.")
                .setPositiveButton(android.R.string.ok, (dialog, which) -> finish())
                .setOnCancelListener(dialog -> finish())
                .show();
    }

    private ViewConfiguration gestures;
    private OverScroller fling;
    private VelocityTracker tracker;
    private CupertinoScroll cupertino;
    private long cupertinoSampleNanos;
    private boolean touching;
    private boolean scrolling, panning, suppressTap;
    private boolean pressed, selecting;
    // 长按：按住不动超过系统的长按时间就交给框架（选词、弹出菜单）。触发之后这次触摸不再滚动或轻点。
    private boolean longPressed;
    private final Runnable longPress = this::fireLongPress;
    private float anchorX, anchorY, lastX, lastY;

    private void configureGestures() {
        scale = getResources().getDisplayMetrics().density;
        if (cupertino != null) return;
        gestures = ViewConfiguration.get(this);
        fling = new OverScroller(this);
    }

    private void armLongPress() {
        view.removeCallbacks(longPress);
        longPressed = false;
        view.postDelayed(longPress, ViewConfiguration.getLongPressTimeout());
    }

    private void fireLongPress() {
        // 手指还按着，没有开始滚动或平移，框架也没有接管，也不是按停惯性滚动的那一下
        boolean down = cupertino != null ? touching : tracker != null;
        if (!down || scrolling || panning || selecting || claimed || suppressTap || !active) return;
        flushEdits();
        if (pressed) {
            pressed = false;
            nativeEvent(TOUCH_CANCEL, 0, 0, 0, 0);
        }
        longPressed = true;
        view.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS);
        nativeEvent(LONG_PRESS, anchorX, anchorY, 0, 0);
        wake();
    }

    private void beginPress() {
        pressed = !suppressTap && nativeEvent(TOUCH_DOWN, anchorX, anchorY, 0, 0);
        if (pressed) wake();
    }

    // 两种滚动策略各自判断起拖阈值。首次偏移直接交给横拖目标，即使只在 UP 越过阈值。
    private boolean dragPress(float x, float y, boolean end) {
        if (!pressed) return false;
        if (!selecting) {
            selecting = nativeEvent(TOUCH_MOVE, x, y, 0, 0);
            if (!selecting) {
                pressed = false;
                return false;
            }
        } else if (!end) {
            nativeEvent(TOUCH_MOVE, x, y, 0, 0);
        }
        if (end) {
            nativeEvent(TOUCH_UP, x, y, 0, 0);
            selecting = pressed = false;
            cancelGesture();
        }
        wake();
        return true;
    }

    // 手势锚点固定在按下处，惯性阶段沿用同一组 Started / Moved / Ended。
    private boolean touch(MotionEvent event) {
        if (!active || previewing) return false;
        // 每个触点先交给框架：多指手势、单指平移由框架识别，接管后宿主自己的识别器全部停用
        if (claim(event)) return true;
        if (longPressed && event.getActionMasked() != MotionEvent.ACTION_DOWN) {
            int phase = event.getActionMasked();
            if (phase == MotionEvent.ACTION_UP || phase == MotionEvent.ACTION_CANCEL) {
                longPressed = false;
                cancelGesture();
            }
            return true;
        }
        if (cupertino != null) return touchCupertino(event);
        int action = event.getActionMasked();
        float x = event.getX(), y = event.getY();
        if (action == MotionEvent.ACTION_DOWN) {
            suppressTap = scrolling;
            cancelGesture();
            tracker = VelocityTracker.obtain();
            anchorX = x / scale;
            anchorY = y / scale;
            lastX = x;
            lastY = y;
            beginPress();
            armLongPress();
        } else if (action == MotionEvent.ACTION_CANCEL || event.getPointerCount() != 1) {
            cancelGesture();
            return true;
        }
        if (tracker == null) return true;
        tracker.addMovement(event);
        if (action == MotionEvent.ACTION_MOVE || action == MotionEvent.ACTION_UP) {
            if (!scrolling && !panning) {
                float dx = x - lastX, dy = y - lastY;
                double distance = Math.hypot(dx, dy);
                int slop = gestures.getScaledTouchSlop();
                if (selecting || distance > slop) {
                    if (dragPress(x / scale, y / scale, action == MotionEvent.ACTION_UP)) return true;
                    // 沿拖动方向扣掉一次触摸阈值。保留越界余量，避免起拖时内容跳动。
                    float fraction = (float) (slop / distance);
                    lastX += dx * fraction;
                    lastY += dy * fraction;
                    panning = Math.abs(dy) > Math.abs(dx) && nativeEvent(PAN_START, anchorX, anchorY, dx / scale, dy / scale);
                    if (!panning) {
                        scrolling = true;
                        nativeEvent(SCROLL_START, anchorX, anchorY, 0, 0);
                    }
                }
            }
            if (scrolling) moveScroll(x, y);
            if (panning) {
                boolean end = action == MotionEvent.ACTION_UP;
                if (end) tracker.computeCurrentVelocity(1000, gestures.getScaledMaximumFlingVelocity());
                nativeEvent(end ? PAN_END : PAN_MOVE, x / scale - anchorX, y / scale - anchorY, 0,
                        end ? tracker.getYVelocity() / scale : 0);
                if (end) {
                    panning = false;
                    tracker.recycle();
                    tracker = null;
                }
                wake();
                return true;
            }
        }
        if (action == MotionEvent.ACTION_UP) {
            if (!scrolling && !suppressTap) {
                tap(x / scale, y / scale);
            } else if (scrolling) {
                tracker.computeCurrentVelocity(1000, gestures.getScaledMaximumFlingVelocity());
                int vx = Math.round(tracker.getXVelocity()), vy = Math.round(tracker.getYVelocity());
                if (Math.hypot(vx, vy) >= gestures.getScaledMinimumFlingVelocity()) {
                    lastX = lastY = 0;
                    fling.fling(0, 0, vx, vy, Integer.MIN_VALUE, Integer.MAX_VALUE,
                            Integer.MIN_VALUE, Integer.MAX_VALUE);
                }
            }
            tracker.recycle();
            tracker = null;
            if (fling.isFinished()) cancelGesture();
        }
        wake();
        return true;
    }

    private void tap(float x, float y) {
        flushEdits();
        if (pressed) {
            pressed = false;
            if (!nativeEvent(TOUCH_UP, x, y, 0, 0)) return;
        }
        // 已聚焦的输入框可能被系统收起键盘。忙帧不更新编辑器，请求保留到下次同步。
        showOnTap = session != null;
        nativeEvent(TAP, x, y, 0, 0);
        view.performClick();
    }

    private boolean moveCupertino(int kind, float delta) {
        return nativeEvent(kind, anchorX, anchorY, cupertino.horizontal() ? delta : 0,
                cupertino.horizontal() ? 0 : delta);
    }

    private boolean touchCupertino(MotionEvent event) {
        // 与 FlutterView 一样请求立即交付，避免按帧合并改变起拖采样点和末段速度。
        view.requestUnbufferedDispatch(event);
        int action = event.getActionMasked();
        float x = event.getX() / scale, y = event.getY() / scale;
        long time = event.getEventTime();
        // 排队的 MOVE 和 UP 可能紧接着送达，事件时间差不能代表此时手指已停住多久。
        long delivered = System.nanoTime();
        if (action == MotionEvent.ACTION_DOWN || action == MotionEvent.ACTION_MOVE) {
            cupertinoSampleNanos = delivered;
        }
        if (action == MotionEvent.ACTION_DOWN) {
            suppressTap = cupertino.coasting();
            cancelGesture();
            touching = true;
            anchorX = x;
            anchorY = y;
            cupertino.down(time, x, y);
            beginPress();
            armLongPress();
        } else if (action == MotionEvent.ACTION_CANCEL || event.getPointerCount() != 1) {
            cancelGesture();
        } else if (touching && (action == MotionEvent.ACTION_MOVE || action == MotionEvent.ACTION_UP)) {
            // UP 可以带上最后一段位置，不能用它重复采样估速。
            float delta = cupertino.move(time, x, y, action == MotionEvent.ACTION_MOVE);
            if (!scrolling && !panning && cupertino.dragging()) {
                if (dragPress(x, y, action == MotionEvent.ACTION_UP)) return true;
                panning = !cupertino.horizontal() && nativeEvent(PAN_START, anchorX, anchorY, x - anchorX, y - anchorY);
                if (!panning) {
                    scrolling = true;
                    nativeEvent(DRAG_START, anchorX, anchorY, 0, 0);
                }
            }
            if (panning) {
                boolean end = action == MotionEvent.ACTION_UP;
                long elapsed = (delivered - cupertinoSampleNanos) / 1_000_000L;
                nativeEvent(end ? PAN_END : PAN_MOVE, x - anchorX, y - anchorY, 0,
                        end ? cupertino.releaseVelocity(elapsed) : 0);
                if (end) touching = panning = false;
                wake();
                return true;
            }
            if (delta != 0) moveCupertino(DRAG_MOVE, delta);
            if (action == MotionEvent.ACTION_UP) {
                touching = false;
                if (scrolling) {
                    scrolling = false;
                    if (nativeEvent(DRAG_END, anchorX, anchorY, 0, 0)) {
                        long sinceSampleMs = (delivered - cupertinoSampleNanos) / 1_000_000L;
                        cupertino.release(SystemClock.uptimeMillis(), sinceSampleMs);
                    }
                    if (!cupertino.coasting()) nativeEvent(MOMENTUM_END, anchorX, anchorY, 0, 0);
                } else if (!suppressTap) {
                    tap(x, y);
                }
            }
            wake();
        }
        return true;
    }

    private void moveScroll(float x, float y) {
        if (x != lastX || y != lastY) {
            nativeEvent(SCROLL_MOVE, anchorX, anchorY, (x - lastX) / scale, (y - lastY) / scale);
            lastX = x;
            lastY = y;
        }
    }

    private void cancelGesture() {
        view.removeCallbacks(longPress);
        if (pressed) {
            pressed = selecting = false;
            nativeEvent(TOUCH_CANCEL, 0, 0, 0, 0);
            wake();
        }
        if (panning) {
            panning = false;
            nativeEvent(PAN_CANCEL, 0, 0, 0, 0);
            wake();
        }
        if (cupertino != null) {
            touching = false;
            if (scrolling || cupertino.coasting()) {
                if (scrolling) nativeEvent(DRAG_END, anchorX, anchorY, 0, 0);
                scrolling = false;
                cupertino.stop();
                nativeEvent(MOMENTUM_END, anchorX, anchorY, 0, 0);
                wake();
            }
            return;
        }
        if (tracker != null) {
            tracker.recycle();
            tracker = null;
        }
        if (scrolling) {
            scrolling = false;
            fling.forceFinished(true);
            nativeEvent(SCROLL_END, anchorX, anchorY, 0, 0);
            wake();
        }
    }

    // 与 internal/mobile/input.mbt 的 keyboard_flags 对应。
    private static final int NUMBER = 1, DONE = 2, ONE_TIME_CODE = 4, EMAIL = 8,
            PASSWORD = 16, NEXT = 32, NEWLINE = 64, URL = 128, DECIMAL = 256;
    private int options;
    private boolean addedSecureFlag;

    private boolean password() { return (options & PASSWORD) != 0; }

    // 不清除宿主自己设置的录屏保护。
    private void setKeyboardOptions(int next) {
        options = next;
        int secure = WindowManager.LayoutParams.FLAG_SECURE;
        if (password()) {
            if ((getWindow().getAttributes().flags & secure) == 0) {
                getWindow().addFlags(secure);
                addedSecureFlag = true;
            }
        } else if (addedSecureFlag) {
            getWindow().clearFlags(secure);
            addedSecureFlag = false;
        }
    }

    private int editorInputType() {
        if (password()) return InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD
                | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS;
        if ((options & DECIMAL) != 0) return InputType.TYPE_CLASS_NUMBER | InputType.TYPE_NUMBER_FLAG_DECIMAL;
        if ((options & NUMBER) != 0) return InputType.TYPE_CLASS_NUMBER;
        int type = InputType.TYPE_CLASS_TEXT;
        if ((options & EMAIL) != 0) type |= InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS;
        if ((options & URL) != 0) type |= InputType.TYPE_TEXT_VARIATION_URI;
        if ((options & NEWLINE) != 0 || (options & (DONE | NEXT | EMAIL | URL)) == 0)
            type |= InputType.TYPE_TEXT_FLAG_MULTI_LINE;
        return type;
    }

    private void enterCodeField() {
        AutofillManager manager = getSystemService(AutofillManager.class);
        if (manager == null || !manager.isEnabled()) return;
        int[] origin = new int[2];
        // SurfaceView 没有原生编辑子视图，AUTO 会让系统跳过整棵虚拟结构。
        view.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_YES);
        view.getLocationOnScreen(origin);
        int x = origin[0] + Math.round(caretX * scale);
        int y = origin[1] + Math.round(caretY * scale);
        manager.notifyViewEntered(view, focus, new Rect(x, y, x + 1,
                y + Math.max(1, Math.round(caretHeight * scale))));
    }

    private void exitCodeField() {
        if ((options & ONE_TIME_CODE) == 0) return;
        AutofillManager manager = getSystemService(AutofillManager.class);
        if (manager != null) manager.notifyViewExited(view, focus);
        view.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_AUTO);
    }

    private InputMethodManager ime;
    private final TextKeyListener keys = TextKeyListener.getInstance(false, TextKeyListener.Capitalize.NONE);
    // 一次编辑会话的状态，与 Flutter 每次 setTextInputClient 新建的 ListenableEditingState 相同。
    // 切换字段、重置组字区、自动填充替换或关闭编辑器时整体换掉；同一会话里系统多次创建的连接都持有它。
    private static final class Session {
        final Editable text;
        boolean ended;
        // 最近实际编辑的连接。只有它关闭时才收尾组字。
        Connection serving;
        boolean monitorCursor;
        ExtractedTextRequest extract;

        Session(Editable text) { this.text = text; }
    }

    private Session session;
    private int focus = -1;
    private boolean dirty, showOnTap;
    private float caretX, caretY, caretHeight;

    // 框架写回时直接更新 Editable，只有输入法和物理键盘的编辑才置 dirty，避免回调重入。
    private void syncEditor(int id, String value, int start, int end, boolean reset,
                            int nextOptions, float x, float y, float height) {
        if (id < 0) {
            closeEditor();
            return;
        }
        boolean show = id != focus || showOnTap;
        boolean fieldChanged = id != focus || options != nextOptions;
        if (fieldChanged) exitCodeField();
        focus = id;
        if (fieldChanged) setKeyboardOptions(nextOptions);
        // 只有切换字段或组字区失效才重启输入。框架自己改了文字（例如处理退格键）时原地替换并保留连接，
        // 与 Flutter 相同：安全键盘等系统窗口拿着焦点时，重启后可能没有新连接接上。
        boolean restart = fieldChanged || reset;
        boolean replaced = false;
        if (restart) {
            // 只是组字区失效时沿用同一份 Editable。旧会话已结束，它的连接读写不到，不必复制。
            Editable next = value != null ? new SpannableStringBuilder(value) : session.text;
            if (value == null) BaseInputConnection.removeComposingSpans(next);
            startSession(next);
        } else if (value != null && !value.contentEquals(session.text)) {
            session.text.replace(0, session.text.length(), value);
            replaced = true;
        }
        Editable text = session.text;
        int a = Selection.getSelectionStart(text), b = Selection.getSelectionEnd(text);
        boolean moved = Math.min(a, b) != start || Math.max(a, b) != end;
        if (moved) Selection.setSelection(text, start, end);
        boolean caretMoved = x != caretX || y != caretY || height != caretHeight;
        caretX = x;
        caretY = y;
        caretHeight = height;
        if (restart) ime.restartInput(view);
        else if (moved || replaced) updateSelection();
        else if (caretMoved && session.monitorCursor) updateCursor();
        if (fieldChanged && (options & ONE_TIME_CODE) != 0) enterCodeField();
        if (show) {
            // 窗口没有焦点时系统不受理 showSoftInput，留到下次轻点。
            showOnTap = !focused;
            if (focused) ime.showSoftInput(view, 0);
        }
    }

    private void closeEditor() {
        exitCodeField();
        setKeyboardOptions(0);
        focus = -1;
        endSession();
        dirty = false;
        showOnTap = false;
        ime.hideSoftInputFromWindow(view.getWindowToken(), 0);
        ime.restartInput(view);
    }

    private void startSession(Editable text) {
        endSession();
        session = new Session(text);
    }

    // 结束后旧会话不再回报，迟到的连接也读写不到它的文字。
    private void endSession() {
        if (session == null) return;
        session.ended = true;
        session = null;
    }

    private void updateSelection() {
        Editable text = session.text;
        ime.updateSelection(view, Selection.getSelectionStart(text), Selection.getSelectionEnd(text),
                BaseInputConnection.getComposingSpanStart(text), BaseInputConnection.getComposingSpanEnd(text));
        if (session.monitorCursor) updateCursor();
        if (session.extract != null) ime.updateExtractedText(view, session.extract.token, extractedText());
    }

    private ExtractedText extractedText() {
        Editable text = session.text;
        ExtractedText result = new ExtractedText();
        result.text = text.toString();
        result.partialStartOffset = result.partialEndOffset = -1;
        result.selectionStart = Selection.getSelectionStart(text);
        result.selectionEnd = Selection.getSelectionEnd(text);
        return result;
    }

    private void updateCursor() {
        Editable text = session.text;
        int[] position = new int[2];
        view.getLocationOnScreen(position);
        Matrix matrix = new Matrix();
        matrix.setTranslate(position[0], position[1]);
        float bottom = (caretY + caretHeight) * scale;
        CursorAnchorInfo.Builder info = new CursorAnchorInfo.Builder().setMatrix(matrix)
                .setSelectionRange(Selection.getSelectionStart(text), Selection.getSelectionEnd(text))
                .setInsertionMarkerLocation(caretX * scale, caretY * scale, bottom, bottom,
                        CursorAnchorInfo.FLAG_HAS_VISIBLE_REGION);
        int lo = BaseInputConnection.getComposingSpanStart(text), hi = BaseInputConnection.getComposingSpanEnd(text);
        if (lo >= 0 && !password()) info.setComposingText(lo, text.subSequence(lo, hi));
        ime.updateCursorAnchorInfo(view, info.build());
    }

    private void finishComposition() {
        if (session != null && BaseInputConnection.getComposingSpanStart(session.text) >= 0) {
            BaseInputConnection.removeComposingSpans(session.text);
            dirty = true;
        }
    }

    private void flushEdits() {
        if (!dirty) return;
        dirty = false;
        Editable text = session.text;
        int a = Selection.getSelectionStart(text), b = Selection.getSelectionEnd(text);
        nativeEdit(text.toString(), Math.min(a, b), Math.max(a, b),
                BaseInputConnection.getComposingSpanStart(text), BaseInputConnection.getComposingSpanEnd(text));
        updateSelection();
    }

    // 与 Flutter 的 InputConnectionAdaptor 相同，连接创建时拿到当前会话的稳定引用，编辑都落在会话的 Editable 上。
    // 系统可能在同一会话里连续创建多条连接，却继续使用先创建的那条（vivo 安全键盘冷启动），所以不按最新连接拒收。
    // 会话结束或连接关闭后，迟到的调用读不到文字，也不能编辑、回报或派发按键。
    // BaseInputConnection 负责处理代理对、选区和组字区的替换。整批操作结束后再交给框架，
    // 即使只是结束拼音组字、文字本身没变，也要同步新的 composing 范围。
    private final class Connection extends BaseInputConnection {
        private final Session state;
        private boolean closed;
        private int batch;

        Connection(Session state) {
            super(view, true);
            this.state = state;
        }

        private boolean valid() { return !closed && !state.ended; }

        private boolean claim() {
            if (!valid()) return false;
            state.serving = this;
            return true;
        }

        @Override public Editable getEditable() { return valid() ? state.text : null; }
        @Override public boolean beginBatchEdit() { batch++; return true; }
        @Override public boolean endBatchEdit() {
            if (batch > 0) batch--;
            changed();
            return batch > 0;
        }

        // 只有正在使用的连接关闭时收尾组字和未结束的批量编辑。备用连接关闭时不能动共享的 Editable。
        @Override public void closeConnection() {
            if (state.serving == this) {
                batch = 0;
                super.closeConnection();
                state.serving = null;
            }
            closed = true;
        }

        private void changed() {
            if (claim()) {
                // 同一批里可能先提交候选词再发送 Enter，按键必须能立即取到已提交的文字。
                dirty = true;
                if (batch == 0) wake();
            }
        }

        @Override public boolean setSelection(int start, int end) {
            boolean result = super.setSelection(start, end);
            if (result) changed();
            return result;
        }

        @Override public boolean deleteSurroundingText(int before, int after) {
            if (!claim()) return false;
            // 空输入框的退格仍可由外层处理，例如返回上一级命令面板。
            if (before == 1 && after == 0 && state.text.length() == 0) return press("backspace", 0);
            return super.deleteSurroundingText(before, after);
        }

        @Override public boolean commitText(CharSequence value, int cursor) {
            if (!claim()) return false;
            if ("\n".contentEquals(value)) {
                finishComposition();
                if (press("enter", 0)) return true;
            }
            return super.commitText(value, cursor);
        }

        @Override public boolean performEditorAction(int action) { return commitText("\n", 1); }

        // 按键直接交给框架，不经窗口派发，与 Flutter 的 InputConnectionAdaptor 相同。
        // 框架处理按键时可能已切换字段，此时不再交给窗口。
        @Override public boolean sendKeyEvent(KeyEvent event) {
            if (!claim()) return false;
            return key(event) || valid() && super.sendKeyEvent(event);
        }

        @Override public boolean performContextMenuAction(int id) {
            if (!claim()) return false;
            if (password() && (id == android.R.id.copy || id == android.R.id.cut)) return false;
            return switch (id) {
                case android.R.id.copy -> press("c", 1);
                case android.R.id.cut -> press("x", 1);
                case android.R.id.paste, android.R.id.pasteAsPlainText -> press("v", 1);
                case android.R.id.selectAll -> press("a", 1);
                case android.R.id.undo -> press("z", 1);
                case android.R.id.redo -> press("y", 1);
                default -> false;
            };
        }

        // NO_EXTRACT_UI 仅隐藏全屏编辑器，IME 仍能主动查询上下文和选区。
        @Override public CharSequence getTextBeforeCursor(int length, int flags) {
            return password() ? "" : super.getTextBeforeCursor(length, flags);
        }

        @Override public CharSequence getTextAfterCursor(int length, int flags) {
            return password() ? "" : super.getTextAfterCursor(length, flags);
        }

        @Override public CharSequence getSelectedText(int flags) {
            return password() ? null : super.getSelectedText(flags);
        }

        @Override public SurroundingText getSurroundingText(int before, int after, int flags) {
            return password() ? null : super.getSurroundingText(before, after, flags);
        }

        @Override public ExtractedText getExtractedText(ExtractedTextRequest request, int flags) {
            if (!valid() || password()) return null;
            if ((flags & GET_EXTRACTED_TEXT_MONITOR) != 0) state.extract = request;
            return extractedText();
        }

        @Override public boolean requestCursorUpdates(int mode) {
            if (!valid()) return false;
            state.monitorCursor = (mode & CURSOR_UPDATE_MONITOR) != 0;
            if ((mode & CURSOR_UPDATE_IMMEDIATE) != 0) updateCursor();
            return true;
        }
    }

    private boolean press(String name, int flags) {
        flushEdits();
        boolean handled = nativeKey(name, flags);
        wake();
        return handled;
    }

    private static String keyName(KeyEvent event) {
        return switch (event.getKeyCode()) {
            case KeyEvent.KEYCODE_DPAD_LEFT -> "left";
            case KeyEvent.KEYCODE_DPAD_RIGHT -> "right";
            case KeyEvent.KEYCODE_DPAD_UP -> "up";
            case KeyEvent.KEYCODE_DPAD_DOWN -> "down";
            case KeyEvent.KEYCODE_MOVE_HOME -> "home";
            case KeyEvent.KEYCODE_MOVE_END -> "end";
            case KeyEvent.KEYCODE_PAGE_UP -> "pageup";
            case KeyEvent.KEYCODE_PAGE_DOWN -> "pagedown";
            case KeyEvent.KEYCODE_ESCAPE -> "escape";
            case KeyEvent.KEYCODE_TAB -> "tab";
            case KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER -> "enter";
            case KeyEvent.KEYCODE_DEL -> "backspace";
            case KeyEvent.KEYCODE_FORWARD_DEL -> "delete";
            case KeyEvent.KEYCODE_SPACE -> "space";
            default -> {
                int c = event.getUnicodeChar(0);
                yield c > 0 ? new String(Character.toChars(Character.toLowerCase(c))) : null;
            }
        };
    }

    @Override public boolean dispatchKeyEvent(KeyEvent event) {
        return active && key(event) || super.dispatchKeyEvent(event);
    }

    // 物理键盘和输入法的按键，返回是否已处理。
    private boolean key(KeyEvent event) {
        Session owner = session;
        int code = event.getKeyCode();
        if (event.getAction() == KeyEvent.ACTION_DOWN || event.getAction() == KeyEvent.ACTION_UP) {
            String name = keyName(event);
            if (name != null) {
                // 位的含义见 internal/mobile/input.mbt 的 key；第 8 位起是扫描码
                boolean up = event.getAction() == KeyEvent.ACTION_UP;
                int flags = (event.isCtrlPressed() ? 1 : 0) | (event.isAltPressed() ? 2 : 0)
                        | (event.isShiftPressed() ? 4 : 0) | (event.isMetaPressed() ? 8 : 0)
                        | (event.getRepeatCount() > 0 ? 16 : 0) | (up ? 32 : 0) | 64
                        | (event.getScanCode() & 0xffff) << 8;
                // 松开不拦：系统的按键监听（组合音标等）要看到成对的按下和松开
                if (press(name, flags) && !up) return true;
            }
        }
        // 未被框架快捷键消费的文字交给系统处理，包括组合音标和硬件键盘布局。
        // 框架处理按键时可能已切换字段，剩下的文字不能落进新会话。
        if (owner == null || owner.ended) return false;
        Editable text = owner.text;
        if (event.getAction() == KeyEvent.ACTION_UP) return keys.onKeyUp(view, text, code, event);
        if (event.getAction() == KeyEvent.ACTION_DOWN
                ? keys.onKeyDown(view, text, code, event) : keys.onKeyOther(view, text, event)) {
            dirty = true;
            wake();
            return true;
        }
        return false;
    }

    private String clipboardText() {
        ClipData data = getSystemService(ClipboardManager.class).getPrimaryClip();
        if (data == null || data.getItemCount() == 0) return null;
        CharSequence value = data.getItemAt(0).getText();
        return value == null ? null : value.toString();
    }

    // 只看类型，不读内容：Android 12 起读别的应用复制的内容会提示用户。
    private boolean clipboardHasText() {
        ClipDescription description = getSystemService(ClipboardManager.class).getPrimaryClipDescription();
        return description != null && (description.hasMimeType(ClipDescription.MIMETYPE_TEXT_PLAIN)
                || description.hasMimeType(ClipDescription.MIMETYPE_TEXT_HTML));
    }

    private void setClipboardText(String value) {
        getSystemService(ClipboardManager.class).setPrimaryClip(ClipData.newPlainText("", value));
    }

    // ---- 原始触点 ----

    private boolean claim(MotionEvent event) {
        int action = event.getActionMasked();
        if (action == MotionEvent.ACTION_DOWN) claimed = false;
        boolean result = forwardPointers(event, action);
        if (!result) return false;
        if (!claimed) {
            // 框架刚接管：取消宿主已经开始的轻点、长按、滚动
            claimed = true;
            cancelGesture();
        }
        wake();
        return true;
    }

    // 同一次回调里有几根手指同时移动时，逐个转交，除最后一个外 more = true
    private boolean forwardPointers(MotionEvent event, int action) {
        double time = event.getEventTime();
        int count = event.getPointerCount();
        boolean result = false;
        switch (action) {
            case MotionEvent.ACTION_DOWN:
            case MotionEvent.ACTION_POINTER_DOWN:
                result = pointer(0, event, event.getActionIndex(), time, false);
                break;
            case MotionEvent.ACTION_MOVE:
                for (int i = 0; i < count; i++) result |= pointer(1, event, i, time, i < count - 1);
                break;
            case MotionEvent.ACTION_UP:
            case MotionEvent.ACTION_POINTER_UP:
                result = pointer(2, event, event.getActionIndex(), time, false);
                break;
            case MotionEvent.ACTION_CANCEL:
                for (int i = 0; i < count; i++) result |= pointer(3, event, i, time, false);
                break;
            default:
                return claimed;
        }
        return result || claimed && action != MotionEvent.ACTION_DOWN;
    }

    private boolean pointer(int phase, MotionEvent event, int index, double time, boolean more) {
        return nativePointer(phase, event.getPointerId(index), event.getX(index) / scale, event.getY(index) / scale,
                time, more);
    }

    // ---- 原生视图、系统编辑菜单、放大镜、读屏、系统语言 ----
    // 出口由 jni.c 在 frame 里同步调用；回到框架的入口一律等 frame 返回后再调用（view.post）。

    private final GPUIPlatformViews.Listener platformListener = new GPUIPlatformViews.Listener() {
        @Override public void created(String id) {
            view.post(() -> {
                if (current != GPUIActivity.this) return;
                nativePlatformView(0, id, "");
                wake();
            });
        }

        @Override public void failed(String id, String reason) {
            view.post(() -> {
                if (current != GPUIActivity.this) return;
                nativePlatformView(1, id, reason);
                wake();
            });
        }

        @Override public String hitTest(float x, float y) {
            return current == GPUIActivity.this ? nativePlatformViewHitTest(x, y) : null;
        }
    };

    private final GPUIEditMenu.Host menuHost = new GPUIEditMenu.Host() {
        @Override public boolean action(int token, int code) {
            flushEdits();
            boolean handled = nativeEditMenu(0, token, code);
            wake();
            return handled;
        }

        @Override public void dismissed(int token) {
            nativeEditMenu(1, token, 0);
            wake();
        }
    };

    private final GPUIAccessibility.Host accessHost = new GPUIAccessibility.Host() {
        @Override public boolean perform(long node, int action, double a, double b, String text) {
            flushEdits();
            return nativeAccessibility(2, node, action, a, b, text);
        }

        @Override public boolean dismiss() {
            flushEdits();
            boolean handled = nativeAccessibility(3, 0, 0, 0, 0, null);
            wake();
            return handled;
        }

        @Override public void invalidate() { wake(); }

        @Override public void ensureTree() {
            if (current != GPUIActivity.this || !active || framing) return;
            if (!accessibilityActive) {
                accessibilityActive = true;
                nativeAccessibility(1, 0, 0, 0, 0, null);
            }
            if (scheduled >= 0) {
                choreographer.removeFrameCallback(GPUIActivity.this);
                scheduled = -1;
            }
            drawFrame(true);
        }

        @Override public float density() { return scale; }
    };

    private void syncPlatformViews(String json) { platformViews.sync(json); }

    private void showEditMenu(int token, float x, float y, float w, float h, int available) {
        editMenu.show(token, x, y, w, h, available, scale);
    }

    private void hideEditMenu() { editMenu.hide(); }

    private void showMagnifier(boolean visible, float focusX, float focusY, float fingerX, float fingerY,
                               float centerX, float centerY, float zoom) {
        editMenu.magnify(visible, focusX, focusY, centerX, centerY, zoom, scale);
    }

    private void accessibilityUpdate(String json) { accessibility.update(json); }

    private void accessibilityAnnounce(String text, boolean assertive) { accessibility.announce(text); }

    // 系统读屏（无障碍服务）开着并且本 Activity 是当前窗口时才订阅语义树。restart：重新订阅，
    // 让框架重发整棵树（Activity 重建、窗口重新附着之后宿主的节点拷贝是空的）。
    private void syncAccessibility(boolean restart) {
        boolean want = current == this && accessibilityManager.isEnabled();
        if (accessibilityActive && (!want || restart)) {
            nativeAccessibility(0, 0, 0, 0, 0, null);
            accessibility.reset();
            accessibilityActive = false;
        }
        if (want && !accessibilityActive) {
            accessibilityActive = true;
            nativeAccessibility(1, 0, 0, 0, 0, null);
            wake();
        }
    }

    // 系统语言偏好从高到低，标签之间用换行分隔。重复传同样的标签没有代价。
    private void syncLocale() {
        LocaleList list = getResources().getConfiguration().getLocales();
        StringBuilder tags = new StringBuilder();
        for (int i = 0; i < list.size(); i++) {
            if (i > 0) tags.append('\n');
            tags.append(list.get(i).toLanguageTag());
        }
        String value = tags.toString();
        if (value.equals(sentLocale)) return;
        sentLocale = value;
        nativeLocale(value);
        wake();
    }

    private void syncContrast() {
        highContrastText = Settings.Secure.getInt(getContentResolver(), HIGH_CONTRAST_TEXT, 0) == 1;
        wake();
    }

    // 系统设置里的字体大小。重复传同样的值没有代价。
    private void syncTextScale() {
        float value = getResources().getConfiguration().fontScale;
        if (value == sentTextScale) return;
        sentTextScale = value;
        nativeTextScale(value);
        wake();
    }
}

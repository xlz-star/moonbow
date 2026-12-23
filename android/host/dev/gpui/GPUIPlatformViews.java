package dev.gpui;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Outline;
import android.graphics.Path;
import android.graphics.Rect;
import android.graphics.RectF;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.ViewOutlineProvider;
import android.widget.FrameLayout;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * 原生视图嵌入（platform view）。应用在 MoonBit 里用 {@code platform_view(kind, id, ...)}
 * 声明一块区域，宿主按 {@code kind} 找到这里注册的工厂创建原生视图，再按框架每帧给出的
 * JSON 增删改布局。协议见 {@code docs/touch-and-platform-views.md} 第 3 节。
 *
 * <p>层叠：原生视图放在 SurfaceView 画布上方的透明容器里。Moonbow 画在视图上面的内容
 * （弹层、菜单）靠“挖空”露出：每个视图包一层 {@link Host}，绘制时 {@code clipOutRect}
 * 掉框架给的 {@code covers}。触摸先由容器调用 {@code platform_view_hit_test}，返回视图
 * 编号才交给原生视图，否则落到下面的画布。
 *
 * <p>所有方法都在主线程。工厂注册表是进程级的，在插件的 {@link GPUIPlugin#onAttach}
 * 里注册，早于 MoonBit 的第一次同步。
 */
public final class GPUIPlatformViews {
    /** 工厂创建的原生视图。 */
    public interface PlatformView {
        /** 要摆放的视图。宿主把它填满自己的外层容器。 */
        View view();

        /** {@code params} 变了（不重建）。 */
        default void update(JSONObject params) {}

        /** 元素不再绘制，或宿主窗口销毁：释放通道订阅和视图资源。 */
        default void dispose() {}
    }

    public interface Factory {
        /**
         * 创建视图。{@code channel} 是这个实例专用的通道名（{@code moonbow/platform_view/<kind>/<id>}），
         * 视图在 {@link GPUIMessenger} 的这个名字上收发消息；{@code params} 不是对象时为空对象。
         * 抛出异常时框架收到 {@code Failed(原因)}。
         */
        PlatformView create(Context context, String id, JSONObject params, String channel) throws Exception;
    }

    private static final Map<String, Factory> FACTORIES = new HashMap<>();

    /** 注册（或用 null 取消）{@code kind} 的工厂。 */
    public static void register(String kind, Factory factory) {
        if (factory == null) FACTORIES.remove(kind);
        else FACTORIES.put(kind, factory);
    }

    /** 宿主 Activity 要的几个回调。 */
    interface Listener {
        void created(String id);
        void failed(String id, String reason);
        /** 触摸落点（窗口逻辑像素）该交给哪个视图，空表示留给 Moonbow。 */
        String hitTest(float x, float y);
    }

    private final Context context;
    private final Listener listener;
    private final Layer layer;
    private final Map<String, Entry> entries = new LinkedHashMap<>();
    private float scale = 1;

    GPUIPlatformViews(Context context, Listener listener) {
        this.context = context;
        this.listener = listener;
        layer = new Layer(context);
    }

    /** 放在画布上方的透明容器，和画布一样大。 */
    View layer() { return layer; }

    void setScale(float density) { scale = density; }

    private static final class Entry {
        final String id, kind;
        final PlatformView view;
        final Host host;
        /** 宿主窗口销毁后保留的视图：等框架重新创建同一个编号时沿用。 */
        boolean stale;
        int z;

        Entry(String id, String kind, PlatformView view, Host host) {
            this.id = id;
            this.kind = kind;
            this.view = view;
            this.host = host;
        }
    }

    // ---- 同步 ----

    /** 应用框架这一帧的同步：销毁、创建、更新参数、更新布局，同一次主线程任务里完成。 */
    void sync(String json) {
        JSONObject sync;
        try {
            sync = new JSONObject(json);
        } catch (JSONException error) {
            throw new IllegalArgumentException("原生视图同步不是合法的 JSON", error);
        }
        JSONArray destroy = sync.optJSONArray("destroy");
        for (int i = 0; destroy != null && i < destroy.length(); i++) destroy(destroy.optString(i));
        JSONArray create = sync.optJSONArray("create");
        for (int i = 0; create != null && i < create.length(); i++) {
            JSONObject item = create.optJSONObject(i);
            if (item != null) create(item);
        }
        JSONArray params = sync.optJSONArray("params");
        for (int i = 0; params != null && i < params.length(); i++) {
            JSONObject item = params.optJSONObject(i);
            Entry entry = item == null ? null : entries.get(item.optString("id"));
            if (entry != null) updateParams(entry, item.opt("params"));
        }
        JSONArray layout = sync.optJSONArray("layout");
        boolean reorder = false;
        for (int i = 0; layout != null && i < layout.length(); i++) {
            JSONObject item = layout.optJSONObject(i);
            Entry entry = item == null ? null : entries.get(item.optString("id"));
            if (entry == null) continue;
            if (entry.z != item.optInt("z")) reorder = true;
            applyLayout(entry, item);
        }
        // 重置之后没被框架重新创建的视图已经不再需要
        for (Entry entry : new ArrayList<>(entries.values())) {
            if (entry.stale) destroy(entry.id);
        }
        if (reorder || layer.getChildCount() != entries.size() || !ordered()) sortChildren();
    }

    private static JSONObject object(Object value) {
        return value instanceof JSONObject ? (JSONObject) value : new JSONObject();
    }

    private void create(JSONObject item) {
        String id = item.optString("id"), kind = item.optString("kind");
        Entry old = entries.get(id);
        if (old != null && old.stale && old.kind.equals(kind)) {
            // 宿主窗口重建后沿用视图（网页的浏览状态不丢）
            old.stale = false;
            old.host.setVisibility(View.VISIBLE);
            updateParams(old, item.opt("params"));
            listener.created(id);
            return;
        }
        if (old != null) destroy(id);
        Factory factory = FACTORIES.get(kind);
        if (factory == null) {
            listener.failed(id, "没有注册原生视图 kind：" + kind);
            return;
        }
        PlatformView view;
        try {
            view = factory.create(context, id, object(item.opt("params")), item.optString("channel"));
        } catch (Throwable error) {
            listener.failed(id, String.valueOf(error));
            return;
        }
        Host host = new Host(context);
        View content = view.view();
        host.addView(content, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        // 首份布局随后就到；先藏起来，避免在 (0, 0) 闪一下
        host.setVisibility(View.INVISIBLE);
        Entry entry = new Entry(id, kind, view, host);
        entries.put(id, entry);
        layer.addView(host);
        listener.created(id);
    }

    private void updateParams(Entry entry, Object params) {
        try {
            entry.view.update(object(params));
        } catch (RuntimeException error) {
            listener.failed(entry.id, String.valueOf(error));
        }
    }

    private void destroy(String id) {
        Entry entry = entries.remove(id);
        if (entry == null) return;
        layer.removeView(entry.host);
        try {
            entry.view.dispose();
        } catch (RuntimeException error) {
            android.util.Log.e("GPUIPlatformViews", "释放原生视图 " + id + " 失败", error);
        }
    }

    /** 宿主窗口（Surface）销毁：框架会重新创建全部视图。先藏起来，重新创建同一个编号时沿用。 */
    void suspend() {
        for (Entry entry : entries.values()) {
            entry.stale = true;
            entry.host.setVisibility(View.INVISIBLE);
        }
        layer.cancelTouch();
    }

    /** Activity 销毁：释放全部视图。 */
    void destroyAll() {
        for (String id : new ArrayList<>(entries.keySet())) destroy(id);
        layer.cancelTouch();
    }

    // ---- 布局 ----

    private static float[] rect(JSONObject item, String key) {
        JSONArray a = item.optJSONArray(key);
        if (a == null || a.length() < 4) return null;
        return new float[]{(float) a.optDouble(0), (float) a.optDouble(1), (float) a.optDouble(2),
                (float) a.optDouble(3)};
    }

    private void applyLayout(Entry entry, JSONObject item) {
        Host host = entry.host;
        float[] frame = rect(item, "frame"), clip = rect(item, "clip");
        if (frame == null) return;
        entry.z = item.optInt("z");
        int left = Math.round(frame[0] * scale), top = Math.round(frame[1] * scale);
        int width = Math.max(0, Math.round(frame[2] * scale)), height = Math.max(0, Math.round(frame[3] * scale));
        host.place(left, top, width, height);

        // 可见区域：frame 与祖先裁剪的交集，换成视图自己的坐标
        Rect visible = new Rect(0, 0, width, height);
        if (clip != null) {
            visible.set(Math.round(clip[0] * scale) - left, Math.round(clip[1] * scale) - top,
                    Math.round((clip[0] + clip[2]) * scale) - left, Math.round((clip[1] + clip[3]) * scale) - top);
            if (!visible.intersect(0, 0, width, height)) visible.setEmpty();
        }
        boolean shown = item.optBoolean("visible", true) && !visible.isEmpty() && width > 0 && height > 0;
        host.setVisibility(shown ? View.VISIBLE : View.INVISIBLE);
        host.setAlpha((float) item.optDouble("opacity", 1));
        host.interactive = item.optBoolean("interactive", true);
        host.setClipBounds(visible.left == 0 && visible.top == 0 && visible.right == width
                && visible.bottom == height ? null : visible);

        float[] radii = null;
        JSONArray r = item.optJSONArray("clip_radii");
        if (item.optBoolean("clip_rounded") && r != null && r.length() >= 4) {
            radii = new float[]{(float) r.optDouble(0) * scale, (float) r.optDouble(1) * scale,
                    (float) r.optDouble(2) * scale, (float) r.optDouble(3) * scale};
        }
        host.round(visible, radii);

        // 挖空：盖在视图上面的 Moonbow 内容。已和 clip 求交；换成视图自己的坐标
        host.covers.clear();
        JSONArray covers = item.optJSONArray("covers");
        for (int i = 0; covers != null && i < covers.length(); i++) {
            JSONArray c = covers.optJSONArray(i);
            if (c == null || c.length() < 4) continue;
            Rect cover = new Rect(Math.round((float) c.optDouble(0) * scale) - left,
                    Math.round((float) c.optDouble(1) * scale) - top,
                    Math.round((float) (c.optDouble(0) + c.optDouble(2)) * scale) - left,
                    Math.round((float) (c.optDouble(1) + c.optDouble(3)) * scale) - top);
            if (!cover.isEmpty()) host.covers.add(cover);
        }
        host.invalidate();
    }

    private boolean ordered() {
        int i = 0;
        for (Entry entry : sorted()) {
            if (layer.getChildAt(i++) != entry.host) return false;
        }
        return true;
    }

    private List<Entry> sorted() {
        List<Entry> list = new ArrayList<>(entries.values());
        // 稳定排序：z 相同的保持创建顺序
        Collections.sort(list, (a, b) -> Integer.compare(a.z, b.z));
        return list;
    }

    // 重新排序要把视图移出再加回，WebView 会经历一次 detach/attach，只在 z 真的变了时才做
    private void sortChildren() {
        List<Entry> list = sorted();
        for (int i = 0; i < list.size(); i++) {
            View host = list.get(i).host;
            if (layer.getChildAt(i) == host) continue;
            layer.detachForReorder(host);
            layer.addView(host, i);
        }
    }

    // ---- 外层容器和包装 ----

    /** 每个原生视图外面的包装：负责位置、裁剪、圆角、挖空。 */
    private static final class Host extends FrameLayout {
        final List<Rect> covers = new ArrayList<>();
        boolean interactive = true;
        int left, top, width, height;
        private final Path round = new Path();

        Host(Context context) {
            super(context);
            setClipChildren(true);
        }

        void place(int l, int t, int w, int h) {
            if (l == left && t == top && w == width && h == height && getWidth() == w) return;
            left = l;
            top = t;
            width = w;
            height = h;
            // 立刻生效，不等下一轮 requestLayout：位置要和同一帧的画面一起出现
            measure(MeasureSpec.makeMeasureSpec(w, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(h, MeasureSpec.EXACTLY));
            layout(l, t, l + w, t + h);
        }

        /** 圆角裁剪：四个角半径相同时用圆角矩形，不同时用凸路径（左上、右上、右下、左下）。 */
        void round(Rect area, float[] radii) {
            if (radii == null) {
                setClipToOutline(false);
                return;
            }
            final RectF bounds = new RectF(area);
            final float[] corners = {radii[0], radii[0], radii[1], radii[1], radii[2], radii[2], radii[3], radii[3]};
            final boolean uniform = radii[0] == radii[1] && radii[1] == radii[2] && radii[2] == radii[3];
            setOutlineProvider(new ViewOutlineProvider() {
                @Override public void getOutline(View view, Outline outline) {
                    if (uniform) {
                        outline.setRoundRect(area, radii[0]);
                    } else {
                        round.reset();
                        round.addRoundRect(bounds, corners, Path.Direction.CW);
                        outline.setConvexPath(round);
                    }
                }
            });
            setClipToOutline(true);
            invalidateOutline();
        }

        @Override protected void dispatchDraw(Canvas canvas) {
            int saved = canvas.save();
            for (Rect cover : covers) canvas.clipOutRect(cover);
            super.dispatchDraw(canvas);
            canvas.restoreToCount(saved);
        }
    }

    /** 透明容器：自己摆放包装，触摸按框架的命中测试分派。 */
    private final class Layer extends FrameLayout {
        /** 当前触摸序列交给的原生视图，null 表示留给画布。 */
        private Host target;

        Layer(Context context) {
            super(context);
            setClipChildren(false);
        }

        @Override protected void onMeasure(int widthSpec, int heightSpec) {
            setMeasuredDimension(MeasureSpec.getSize(widthSpec), MeasureSpec.getSize(heightSpec));
            for (int i = 0; i < getChildCount(); i++) {
                Host host = (Host) getChildAt(i);
                host.measure(MeasureSpec.makeMeasureSpec(host.width, MeasureSpec.EXACTLY),
                        MeasureSpec.makeMeasureSpec(host.height, MeasureSpec.EXACTLY));
            }
        }

        @Override protected void onLayout(boolean changed, int l, int t, int r, int b) {
            for (int i = 0; i < getChildCount(); i++) {
                Host host = (Host) getChildAt(i);
                host.layout(host.left, host.top, host.left + host.width, host.top + host.height);
            }
        }

        void detachForReorder(View host) { removeView(host); }

        void cancelTouch() { target = null; }

        @Override public boolean dispatchTouchEvent(MotionEvent event) {
            int action = event.getActionMasked();
            if (action == MotionEvent.ACTION_DOWN) {
                target = null;
                String id = listener.hitTest(event.getX() / scale, event.getY() / scale);
                Entry entry = id == null || id.isEmpty() ? null : entries.get(id);
                if (entry != null && entry.host.interactive && entry.host.getVisibility() == View.VISIBLE) {
                    target = entry.host;
                }
            }
            if (target == null) return false;
            MotionEvent local = MotionEvent.obtain(event);
            local.offsetLocation(-target.getLeft(), -target.getTop());
            boolean handled = target.dispatchTouchEvent(local);
            local.recycle();
            // 视图不处理按下就让给画布
            if (!handled && action == MotionEvent.ACTION_DOWN) target = null;
            if (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL) target = null;
            return handled;
        }
    }
}

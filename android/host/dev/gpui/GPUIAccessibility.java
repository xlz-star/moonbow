package dev.gpui;

import android.graphics.Rect;
import android.graphics.RectF;
import android.os.Build;
import android.os.Bundle;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewParent;
import android.view.accessibility.AccessibilityEvent;
import android.view.accessibility.AccessibilityManager;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.accessibility.AccessibilityNodeInfo.AccessibilityAction;
import android.view.accessibility.AccessibilityNodeProvider;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.text.BreakIterator;
import java.util.Arrays;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

/**
 * 读屏：把 Moonbow 的语义树呈现成 {@link AccessibilityNodeProvider} 的虚拟视图层级，做法和
 * {@code ExploreByTouchHelper} 一样，但不依赖 AndroidX（{@link GPUIActivity} 继承
 * {@code android.app.Activity}）。
 *
 * <p>数据来自 MoonBit 侧 {@code android/accessibility.mbt} 翻译好的 JSON：第一次是整棵树，
 * 之后只含变化的节点，节点消失体现在父节点的 {@code c}（children）里不再有它。节点的键见
 * {@link Node#apply}。读屏的查询都在本类持有的拷贝上回答，读屏发来的动作转回框架。
 * 所有方法都在主线程。
 */
final class GPUIAccessibility {
    /** 动作和状态位，和 {@code android/accessibility.mbt} 的常量一一对应。 */
    static final int ACT_CLICK = 1, ACT_FOCUS = 2, ACT_BLUR = 4, ACT_COLLAPSE = 8, ACT_EXPAND = 16,
            ACT_DECREMENT = 32, ACT_INCREMENT = 64, ACT_SCROLL_DOWN = 128, ACT_SCROLL_LEFT = 256,
            ACT_SCROLL_RIGHT = 512, ACT_SCROLL_UP = 1024, ACT_SCROLL_INTO_VIEW = 2048,
            ACT_SET_SCROLL_OFFSET = 4096, ACT_SET_TEXT_SELECTION = 8192, ACT_SET_VALUE = 16384,
            ACT_SHOW_CONTEXT_MENU = 32768, ACT_REPLACE_SELECTED_TEXT = 65536;
    /** 自定义动作的编号（动作编号参数）。 */
    static final int CUSTOM_ACTION = -1;
    static final int F_DISABLED = 1, F_SELECTED = 2, F_HIDDEN = 4, F_CLIPS = 8, F_READ_ONLY = 16,
            F_REQUIRED = 32, F_INVALID = 64, F_BUSY = 128, F_PASSWORD = 256, F_MULTILINE = 512,
            F_EDITABLE = 1024, F_HEADING = 2048, F_MODAL = 4096, F_LIVE_ATOMIC = 8192, F_DIALOG = 16384,
            F_SELECTABLE = 32768, F_TEXT_RUN = 65536, F_MULTISELECTABLE = 131072, F_CELL_HEADER = 262144;
    /** 框架的“关闭”自定义动作（{@code access_dismiss_action_id}）。 */
    private static final int DISMISS_ID = 0x4D42_0001;
    /** 自定义动作映射到 Android 动作编号：高字节非零才是合法的自定义编号。 */
    private static final int CUSTOM_BASE = 0x7E00_0000;
    private static final int HOST = AccessibilityNodeProvider.HOST_VIEW_ID;
    private static final int NONE = Integer.MIN_VALUE;

    /** 读屏要求执行的动作；返回是否有元素处理。 */
    interface Host {
        boolean perform(long node, int action, double a, double b, String text);
        boolean dismiss();
        /** 动作改了应用状态，请求画一帧。 */
        void invalidate();
        /**
         * 读屏的第一次查询到了，宿主还没有收到语义树（系统读屏刚连上，订阅和首帧都还在路上）：
         * 立刻订阅并同步画一帧，让这次查询就有答案。
         */
        void ensureTree();
        float density();
    }

    private final View view;
    private final Host host;
    private final AccessibilityManager manager;
    private final Map<Long, Node> nodes = new HashMap<>();
    private final Map<Integer, Node> byVirtual = new HashMap<>();
    private Node root;
    private int focus = NONE;
    private int accessibilityFocus = NONE;
    private int hovered = NONE;
    private int nextVirtual;
    private boolean boundsEventPending;

    GPUIAccessibility(View view, Host host) {
        this.view = view;
        this.host = host;
        manager = view.getContext().getSystemService(AccessibilityManager.class);
    }

    boolean enabled() { return manager != null && manager.isEnabled(); }

    AccessibilityNodeProvider provider() { return provider; }

    /** 清空：订阅取消、Activity 重建时调用，下一次更新会是整棵树。 */
    void reset() {
        nodes.clear();
        byVirtual.clear();
        root = null;
        focus = accessibilityFocus = hovered = NONE;
        nextVirtual = 0;
    }

    boolean hasTree() { return root != null; }

    private static final class Node {
        final long id;
        int virtual = NONE;
        Node parent;
        String cls = "android.view.View";
        boolean hasBounds;
        float l, t, r, b;
        long[] children = new long[0];
        String name, value, description, hint, placeholder, stateDescription, roleDescription;
        int flags, actions, toggled = -1, expanded, live;
        boolean popup, hierarchical;
        int[] customIds = new int[0];
        String[] customLabels = new String[0];
        boolean hasRange, hasScroll;
        double min, max, current, scrollX, scrollXMax, scrollY, scrollYMax;
        int selStart = -1, selEnd = -1, level, position = -1, size, rows = -1, columns;
        int cellRow = -1, cellColumn, rowSpan = 1, columnSpan = 1;
        long[] labelledBy = new long[0], describedBy = new long[0];
        /** 被控件的说明（describedBy）引用：文字已经并进控件的说明或错误，不再单独成为停留点。 */
        boolean absorbed;

        Node(long id) { this.id = id; }

        boolean has(int flag) { return (flags & flag) != 0; }

        boolean can(int action) { return (actions & action) != 0; }

        boolean editText() { return cls.equals("android.widget.EditText"); }

        /** 文字内容的签名：变了读屏要重新朗读。 */
        String textKey() {
            return name + "\u0000" + value + "\u0000" + description + "\u0000" + hint + "\u0000"
                    + placeholder + "\u0000" + stateDescription + "\u0000"
                    + Arrays.toString(describedBy);
        }

        /** 状态的签名：勾选、展开、数值、禁用……变了读屏要通知。 */
        String stateKey() {
            return flags + "," + toggled + "," + expanded + "," + live + "," + current + "," + actions + "," + popup;
        }

        /**
         * 键：i 编号、k 控件类名、b 边界 [l,t,r,b]、c 子节点、n 名字、v 值、d 说明、h 提示、p 占位文字、
         * sd 状态描述（含必填、无效等状态词）、rd 角色描述、f 状态位、a 动作位、ca 自定义动作 [[编号,名称]]、tg 勾选（0 否、
         * 1 是、2 混合）、ex 展开（1 展开、2 收起）、lv 实时区域（1 礼貌、2 强制）、rg 数值范围 [min,max,当前]、
         * sc 滚动 [x,xMax,y,yMax]、sel 选区 [起,止]（UTF-16）、lvl 级别、pos [序号,总数]、tb [行,列]、
         * ce [行,列,行跨,列跨]、lb 名字来自的节点、db 说明来自的节点、pop 有弹出、hi 层级结构（树）。
         */
        void apply(JSONObject o) throws JSONException {
            cls = o.optString("k", "android.view.View");
            JSONArray b = o.optJSONArray("b");
            hasBounds = b != null && b.length() == 4;
            if (hasBounds) {
                l = (float) b.getDouble(0);
                t = (float) b.getDouble(1);
                r = (float) b.getDouble(2);
                this.b = (float) b.getDouble(3);
            }
            children = ids(o.optJSONArray("c"));
            name = text(o, "n");
            value = text(o, "v");
            description = text(o, "d");
            hint = text(o, "h");
            placeholder = text(o, "p");
            stateDescription = text(o, "sd");
            roleDescription = text(o, "rd");
            popup = o.optInt("pop") == 1;
            hierarchical = o.optInt("hi") == 1;
            flags = o.optInt("f");
            actions = o.optInt("a");
            JSONArray custom = o.optJSONArray("ca");
            int count = custom == null ? 0 : custom.length();
            customIds = new int[count];
            customLabels = new String[count];
            for (int i = 0; i < count; i++) {
                JSONArray item = custom.getJSONArray(i);
                customIds[i] = item.getInt(0);
                customLabels[i] = item.optString(1);
            }
            toggled = o.optInt("tg", -1);
            expanded = o.optInt("ex");
            live = o.optInt("lv");
            JSONArray range = o.optJSONArray("rg");
            hasRange = range != null && range.length() == 3;
            if (hasRange) {
                min = range.getDouble(0);
                max = range.getDouble(1);
                current = range.getDouble(2);
            } else {
                current = 0;
            }
            JSONArray scroll = o.optJSONArray("sc");
            hasScroll = scroll != null && scroll.length() == 4;
            if (hasScroll) {
                scrollX = scroll.getDouble(0);
                scrollXMax = scroll.getDouble(1);
                scrollY = scroll.getDouble(2);
                scrollYMax = scroll.getDouble(3);
            }
            JSONArray selection = o.optJSONArray("sel");
            selStart = selection != null && selection.length() == 2 ? selection.getInt(0) : -1;
            selEnd = selection != null && selection.length() == 2 ? selection.getInt(1) : -1;
            level = o.optInt("lvl");
            JSONArray pos = o.optJSONArray("pos");
            position = pos != null && pos.length() == 2 ? pos.getInt(0) : -1;
            size = pos != null && pos.length() == 2 ? pos.getInt(1) : 0;
            JSONArray table = o.optJSONArray("tb");
            rows = table != null && table.length() == 2 ? table.getInt(0) : -1;
            columns = table != null && table.length() == 2 ? table.getInt(1) : 0;
            JSONArray cell = o.optJSONArray("ce");
            cellRow = cell != null && cell.length() == 4 ? cell.getInt(0) : -1;
            cellColumn = cell != null && cell.length() == 4 ? cell.getInt(1) : 0;
            rowSpan = cell != null && cell.length() == 4 ? cell.getInt(2) : 1;
            columnSpan = cell != null && cell.length() == 4 ? cell.getInt(3) : 1;
            labelledBy = ids(o.optJSONArray("lb"));
            describedBy = ids(o.optJSONArray("db"));
        }

        private static String text(JSONObject o, String key) {
            return o.has(key) ? o.optString(key) : null;
        }

        private static long[] ids(JSONArray array) {
            long[] ids = new long[array == null ? 0 : array.length()];
            for (int i = 0; i < ids.length; i++) ids[i] = Long.parseUnsignedLong(array.optString(i));
            return ids;
        }
    }

    // ---- 树的更新 ----

    private static final int CH_CHILDREN = 1, CH_TEXT = 2, CH_STATE = 4, CH_BOUNDS = 8, CH_SELECTION = 16,
            CH_VISIBILITY = 32;

    /** 应用 MoonBit 发来的一份更新（整棵树或增量），再把变化通知读屏。 */
    void update(String json) {
        JSONObject update;
        try {
            update = new JSONObject(json);
        } catch (JSONException error) {
            throw new IllegalArgumentException("读屏更新不是合法的 JSON", error);
        }
        boolean full = update.optBoolean("full");
        if (full) reset();
        JSONArray list = update.optJSONArray("nodes");
        List<Node> changed = new ArrayList<>();
        List<Integer> changes = new ArrayList<>();
        List<Node> orphans = new ArrayList<>();
        for (int i = 0; list != null && i < list.length(); i++) {
            JSONObject item = list.optJSONObject(i);
            if (item == null) continue;
            long id = Long.parseUnsignedLong(item.optString("i"));
            Node node = nodes.get(id);
            boolean created = node == null;
            if (created) {
                node = new Node(id);
                nodes.put(id, node);
            }
            String text = node.textKey(), state = node.stateKey();
            boolean hidden = node.has(F_HIDDEN);
            float l = node.l, t = node.t, r = node.r, b = node.b;
            int selStart = node.selStart, selEnd = node.selEnd;
            long[] old = node.children;
            try {
                node.apply(item);
            } catch (JSONException error) {
                throw new IllegalArgumentException("读屏节点格式不对", error);
            }
            if (created) {
                node.virtual = id == rootId(update) ? HOST : nextVirtual++;
                if (node.virtual != HOST) byVirtual.put(node.virtual, node);
                else root = node;
            }
            int change = 0;
            if (created || !sameIds(old, node.children)) change |= CH_CHILDREN;
            if (!text.equals(node.textKey())) change |= CH_TEXT;
            if (!state.equals(node.stateKey())) change |= CH_STATE;
            if (l != node.l || t != node.t || r != node.r || b != node.b) change |= CH_BOUNDS;
            if (selStart != node.selStart || selEnd != node.selEnd) change |= CH_SELECTION;
            if (hidden != node.has(F_HIDDEN)) change |= CH_VISIBILITY;
            // 子节点：新的挂到它下面，不再出现的先记下，处理完整批更新再决定是否删除
            for (long child : node.children) {
                Node c = nodes.get(child);
                if (c == null) {
                    c = new Node(child);
                    c.virtual = nextVirtual++;
                    nodes.put(child, c);
                    byVirtual.put(c.virtual, c);
                }
                c.parent = node;
            }
            for (long child : old) {
                Node c = nodes.get(child);
                if (c != null && c.parent == node && !contains(node.children, child)) orphans.add(c);
            }
            changed.add(node);
            changes.add(change);
        }
        for (Node orphan : orphans) {
            // 只有仍然挂在原来的父节点（没被别处认领）才随父节点一起消失
            if (orphan.parent != null && !contains(orphan.parent.children, orphan.id)) remove(orphan);
        }
        if (root == null && update.has("root")) root = nodes.get(Long.parseUnsignedLong(update.optString("root")));
        int focusNext = NONE;
        if (update.has("focus")) {
            Node f = nodes.get(Long.parseUnsignedLong(update.optString("focus")));
            focusNext = f == null ? NONE : f.virtual;
        }
        markAbsorbed();
        notifyChanges(full, changed, changes, focusNext);
        focus = focusNext;
    }

    private long rootId(JSONObject update) {
        return update.has("root") ? Long.parseUnsignedLong(update.optString("root")) : root == null ? 0 : root.id;
    }

    private static boolean sameIds(long[] a, long[] b) {
        if (a.length != b.length) return false;
        for (int i = 0; i < a.length; i++) if (a[i] != b[i]) return false;
        return true;
    }

    private static boolean contains(long[] ids, long id) {
        for (long candidate : ids) if (candidate == id) return true;
        return false;
    }

    private void remove(Node node) {
        for (long child : node.children) {
            Node c = nodes.get(child);
            if (c != null && c.parent == node) remove(c);
        }
        nodes.remove(node.id);
        byVirtual.remove(node.virtual);
        if (accessibilityFocus == node.virtual) accessibilityFocus = NONE;
        if (hovered == node.virtual) hovered = NONE;
    }

    // ---- 事件 ----

    private void notifyChanges(boolean full, List<Node> changed, List<Integer> changes, int focusNext) {
        if (!enabled()) return;
        if (full) {
            sendEvent(HOST, AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED, AccessibilityEvent.CONTENT_CHANGE_TYPE_SUBTREE);
            return;
        }
        List<int[]> events = new ArrayList<>();
        boolean bounds = false;
        for (int i = 0; i < changed.size(); i++) {
            Node node = changed.get(i);
            int change = changes.get(i);
            if (node.has(F_HIDDEN) && (change & CH_VISIBILITY) == 0) continue;
            if ((change & CH_VISIBILITY) != 0 && node.parent != null) {
                events.add(new int[]{node.parent.virtual, AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED,
                        AccessibilityEvent.CONTENT_CHANGE_TYPE_SUBTREE});
            }
            if ((change & CH_CHILDREN) != 0) {
                events.add(new int[]{node.virtual, AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED,
                        AccessibilityEvent.CONTENT_CHANGE_TYPE_SUBTREE});
            } else if ((change & CH_TEXT) != 0) {
                events.add(new int[]{node.virtual, AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED,
                        AccessibilityEvent.CONTENT_CHANGE_TYPE_TEXT});
            } else if ((change & CH_STATE) != 0) {
                events.add(new int[]{node.virtual, AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED,
                        Build.VERSION.SDK_INT >= 30 ? AccessibilityEvent.CONTENT_CHANGE_TYPE_STATE_DESCRIPTION
                                : AccessibilityEvent.CONTENT_CHANGE_TYPE_UNDEFINED});
            }
            if ((change & CH_SELECTION) != 0 && node.editText() && node.virtual == focusNext) {
                events.add(new int[]{node.virtual, AccessibilityEvent.TYPE_VIEW_TEXT_SELECTION_CHANGED, 0});
            }
            if ((change & CH_BOUNDS) != 0) bounds = true;
        }
        if (events.size() > 16) {
            sendEvent(HOST, AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED, AccessibilityEvent.CONTENT_CHANGE_TYPE_SUBTREE);
        } else {
            for (int[] event : events) sendEvent(event[0], event[1], event[2]);
        }
        if (focusNext != focus && focusNext != NONE && focusNext != HOST) {
            sendEvent(focusNext, AccessibilityEvent.TYPE_VIEW_FOCUSED, 0);
        }
        if (bounds && events.isEmpty()) scheduleBoundsEvent();
    }

    // 滚动、动画让很多节点的边界每帧变化：合并成低频的一次通知
    private void scheduleBoundsEvent() {
        if (boundsEventPending) return;
        boundsEventPending = true;
        view.postDelayed(() -> {
            boundsEventPending = false;
            sendEvent(HOST, AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED, AccessibilityEvent.CONTENT_CHANGE_TYPE_UNDEFINED);
        }, 150);
    }

    @SuppressWarnings("deprecation")
    private void sendEvent(int virtual, int type, int contentChange) {
        if (!enabled()) return;
        ViewParent parent = view.getParent();
        if (parent == null) return;
        AccessibilityEvent event = AccessibilityEvent.obtain(type);
        event.setPackageName(view.getContext().getPackageName());
        Node node = virtual == HOST ? root : byVirtual.get(virtual);
        event.setClassName(node == null ? view.getClass().getName() : node.cls);
        if (virtual == HOST) event.setSource(view);
        else event.setSource(view, virtual);
        if (contentChange != 0) event.setContentChangeTypes(contentChange);
        if (node != null && node.editText()) {
            if (type == AccessibilityEvent.TYPE_VIEW_TEXT_SELECTION_CHANGED) {
                event.setFromIndex(Math.max(0, node.selStart));
                event.setToIndex(Math.max(0, node.selEnd));
                event.setItemCount(node.value == null ? 0 : node.value.length());
            }
            event.getText().add(node.value == null ? "" : node.value);
        } else if (node != null && node.name != null) {
            event.getText().add(node.name);
        }
        parent.requestSendAccessibilityEvent(view, event);
    }

    /** 公告：{@code View.announceForAccessibility}（Android 没有礼貌程度的区别）。 */
    @SuppressWarnings("deprecation")
    void announce(String text) {
        if (enabled()) view.announceForAccessibility(text);
    }

    // ---- 可见性 ----

    private boolean hidden(Node node) {
        for (Node n = node; n != null; n = n.parent) if (n.has(F_HIDDEN)) return true;
        return false;
    }

    /** 节点在视图坐标里的可见区域（像素）：边界与祖先裁剪、视图本身的交集。 */
    private Rect visible(Node node) {
        if (!node.hasBounds) return new Rect();
        float s = host.density();
        RectF rect = new RectF(node.l * s, node.t * s, node.r * s, node.b * s);
        for (Node p = node.parent; p != null; p = p.parent) {
            if (!p.has(F_CLIPS) || !p.hasBounds) continue;
            if (!rect.intersect(p.l * s, p.t * s, p.r * s, p.b * s)) return new Rect();
        }
        if (!rect.intersect(0, 0, view.getWidth(), view.getHeight())) return new Rect();
        return new Rect((int) Math.floor(rect.left), (int) Math.floor(rect.top),
                (int) Math.ceil(rect.right), (int) Math.ceil(rect.bottom));
    }

    /** 读屏要不要把它当作一个可聚焦的元素：有名字、有值、有要读的状态或能操作。纯容器只当作层级。 */
    private boolean important(Node node) {
        if (node.has(F_HIDDEN) || node.has(F_TEXT_RUN) || node.absorbed) return false;
        if (node.name != null || node.value != null || node.description != null || node.placeholder != null) return true;
        if (hasStates(node)) return true;
        if (node.actions != 0 && node.actions != ACT_SCROLL_INTO_VIEW) return true;
        switch (node.cls) {
            case "android.widget.ListView":
            case "android.widget.GridView":
            case "android.widget.ScrollView":
            case "android.widget.TabWidget":
            case "android.app.Dialog":
                return true;
            default:
                return false;
        }
    }

    // ---- 命中测试 ----

    /** (x, y) 像素处最上层、有语义的节点的虚拟编号，没有时返回 {@link #NONE}。 */
    private int virtualViewAt(float x, float y) {
        if (root == null) return NONE;
        float s = host.density();
        Node hit = hit(root, x / s, y / s);
        return hit == null ? NONE : hit.virtual;
    }

    private Node hit(Node node, float x, float y) {
        // 后面的兄弟画在上面
        for (int i = node.children.length - 1; i >= 0; i--) {
            Node child = nodes.get(node.children[i]);
            if (child == null || child.has(F_HIDDEN) || child.has(F_TEXT_RUN)) continue;
            if (child.has(F_CLIPS) && child.hasBounds
                    && (x < child.l || x >= child.r || y < child.t || y >= child.b)) continue;
            Node deeper = hit(child, x, y);
            if (deeper != null) return deeper;
            if (important(child) && child.hasBounds && x >= child.l && x < child.r && y >= child.t && y < child.b
                    && !visible(child).isEmpty()) {
                return child;
            }
        }
        return null;
    }

    /** 触摸探索产生的悬停事件：让读屏聚焦手指下的虚拟视图。 */
    boolean dispatchHover(MotionEvent event) {
        if (!enabled() || root == null) return false;
        switch (event.getActionMasked()) {
            case MotionEvent.ACTION_HOVER_ENTER:
            case MotionEvent.ACTION_HOVER_MOVE: {
                int id = virtualViewAt(event.getX(), event.getY());
                setHovered(id);
                return id != NONE;
            }
            case MotionEvent.ACTION_HOVER_EXIT:
                setHovered(NONE);
                return true;
            default:
                return false;
        }
    }

    private void setHovered(int id) {
        if (id == hovered) return;
        int old = hovered;
        hovered = id;
        if (old != NONE) sendEvent(old, AccessibilityEvent.TYPE_VIEW_HOVER_EXIT, 0);
        if (id != NONE) sendEvent(id, AccessibilityEvent.TYPE_VIEW_HOVER_ENTER, 0);
    }

    // ---- 虚拟视图 ----

    private final AccessibilityNodeProvider provider = new AccessibilityNodeProvider() {
        @Override public AccessibilityNodeInfo createAccessibilityNodeInfo(int virtualViewId) {
            if (root == null) host.ensureTree();
            return info(virtualViewId);
        }

        @Override public boolean performAction(int virtualViewId, int action, Bundle arguments) {
            return GPUIAccessibility.this.perform(virtualViewId, action, arguments);
        }

        @Override public List<AccessibilityNodeInfo> findAccessibilityNodeInfosByText(String text, int virtualViewId) {
            if (root == null) host.ensureTree();
            List<AccessibilityNodeInfo> result = new ArrayList<>();
            Node start = virtualViewId == HOST ? root : byVirtual.get(virtualViewId);
            if (start != null && text != null) search(start, text.toLowerCase(Locale.ROOT), result);
            return result;
        }

        @Override public AccessibilityNodeInfo findFocus(int focus) {
            if (root == null) host.ensureTree();
            int id = focus == AccessibilityNodeInfo.FOCUS_ACCESSIBILITY ? accessibilityFocus : GPUIAccessibility.this.focus;
            return id == NONE ? null : info(id);
        }
    };

    private void search(Node node, String text, List<AccessibilityNodeInfo> out) {
        if (node.has(F_HIDDEN)) return;
        if (node != root && (contains(node.name, text) || contains(node.value, text) || contains(node.description, text))) {
            AccessibilityNodeInfo info = info(node.virtual);
            if (info != null) out.add(info);
        }
        for (long child : node.children) {
            Node c = nodes.get(child);
            if (c != null) search(c, text, out);
        }
    }

    private static boolean contains(String haystack, String needle) {
        return haystack != null && haystack.toLowerCase(Locale.ROOT).contains(needle);
    }

    private static String join(String a, String b) {
        if (a == null || a.isEmpty()) return b;
        if (b == null || b.isEmpty()) return a;
        // 名字和占位文字相同（搜索框的“Search”）时不念两遍
        if (a.equals(b)) return a;
        return a + ", " + b;
    }

    /** 重新标出被说明引用的节点：每次更新后整表扫一遍，节点只有几百个。 */
    private void markAbsorbed() {
        for (Node node : nodes.values()) node.absorbed = false;
        for (Node node : nodes.values()) {
            for (long id : node.describedBy) {
                Node target = nodes.get(id);
                if (target != null) target.absorbed = true;
            }
        }
    }

    @SuppressWarnings("deprecation")
    private AccessibilityNodeInfo info(int virtual) {
        Node node = virtual == HOST ? root : byVirtual.get(virtual);
        AccessibilityNodeInfo info;
        if (virtual == HOST) {
            info = AccessibilityNodeInfo.obtain(view);
            view.onInitializeAccessibilityNodeInfo(info);
            if (node == null) return info;
        } else {
            if (node == null || hidden(node)) return null;
            info = AccessibilityNodeInfo.obtain(view, virtual);
            info.setPackageName(view.getContext().getPackageName());
            info.setClassName(node.cls);
            if (node.parent == null || node.parent == root) info.setParent(view);
            else info.setParent(view, node.parent.virtual);
        }
        for (long child : node.children) {
            Node c = nodes.get(child);
            if (c == null || c.has(F_HIDDEN) || c.has(F_TEXT_RUN)) continue;
            info.addChild(view, c.virtual);
        }
        if (virtual == HOST) return info;
        fill(info, node, virtual);
        return info;
    }

    @SuppressWarnings("deprecation")
    private void fill(AccessibilityNodeInfo info, Node node, int virtual) {
        int[] origin = new int[2];
        view.getLocationOnScreen(origin);
        Rect visible = visible(node);
        Rect screen = new Rect(visible);
        screen.offset(origin[0], origin[1]);
        info.setBoundsInScreen(screen);
        float s = host.density();
        Rect parentBounds = new Rect(visible);
        if (node.parent != null && node.parent.hasBounds) {
            parentBounds.offset(-Math.round(node.parent.l * s), -Math.round(node.parent.t * s));
        }
        info.setBoundsInParent(parentBounds);
        info.setVisibleToUser(!visible.isEmpty());
        info.setImportantForAccessibility(important(node));
        info.setEnabled(!node.has(F_DISABLED));
        info.setSelected(node.has(F_SELECTED));
        info.setFocused(virtual == focus);
        info.setAccessibilityFocused(virtual == accessibilityFocus);
        info.setContentInvalid(node.has(F_INVALID));
        info.setPassword(node.has(F_PASSWORD));
        info.setMultiLine(node.has(F_MULTILINE));
        info.setEditable(node.has(F_EDITABLE));
        info.setHeading(node.has(F_HEADING));
        info.setDismissable(false);
        if (node.has(F_DIALOG) && node.name != null) info.setPaneTitle(node.name);
        if (node.hint != null) info.setTooltipText(node.hint);
        if (node.live != 0) {
            info.setLiveRegion(node.live == 2 ? View.ACCESSIBILITY_LIVE_REGION_ASSERTIVE
                    : View.ACCESSIBILITY_LIVE_REGION_POLITE);
        }
        // 角色描述没有公开的 setter，AndroidX 也是写进 extras 的这个键
        if (node.roleDescription != null) {
            info.getExtras().putCharSequence("AccessibilityNodeInfo.roleDescription", node.roleDescription);
        }
        // 输入框的标签交给读屏念成“…… for 标签”；其余控件没有自己的名字时，标签并进文字（见下），
        // 不然开关、下拉框只剩说明，名字在 labeledBy 里读成后缀
        String label = null;
        if (node.name == null) {
            if (node.editText()) {
                for (long id : node.labelledBy) {
                    Node source = nodes.get(id);
                    if (source != null) info.setLabeledBy(view, source.virtual);
                }
            } else {
                label = textOf(node.labelledBy);
            }
        }

        // 文字。文本框的值是文字本身，名字和占位文字做提示；其余控件的名字是文字，
        // 状态（含当状态用的值）由框架一侧拼好放在状态描述里
        String own = join(node.name, node.description);
        String described = textOf(node.describedBy);
        String name = own;
        if (node.has(F_INVALID)) {
            if (described != null) info.setError(described);
        } else {
            name = join(own, described);
        }
        String state = node.stateDescription;
        // 必填的词已经由框架一侧写进状态描述：这版 TalkBack 不念原生的 isFieldRequired（API 36），
        // 只靠它的话读屏用户听不到“必填”。原生标记照给，Voice Access、Switch Access 这类服务用得上。
        if (node.has(F_REQUIRED) && Build.VERSION.SDK_INT >= 36) info.setFieldRequired(true);
        if (node.editText()) {
            info.setText(node.value);
            // 无效时说明（错误文字）只放在 error 里，hint 里再写一遍读屏会念两次
            info.setHintText(join(join(node.name, node.has(F_INVALID) ? null : described), node.placeholder));
            if (node.selStart >= 0) info.setTextSelection(node.selStart, node.selEnd);
        } else if (node.cls.equals("android.widget.ImageView")) {
            info.setContentDescription(join(label, name));
        } else if (node.name == null && node.cls.equals("android.widget.TextView")) {
            info.setText(join(label, join(node.value, name)));
        } else {
            info.setText(join(label, own == null ? join(node.value, name) : name));
        }
        if (state != null && Build.VERSION.SDK_INT >= 30) info.setStateDescription(state);
        else if (state != null && node.editText()) {
            info.setHintText(join(String.valueOf(info.getHintText() == null ? "" : info.getHintText()), state));
        } else if (state != null) {
            info.setText(join(String.valueOf(info.getText() == null ? "" : info.getText()), state));
        }
        if (node.toggled >= 0) {
            info.setCheckable(true);
            if (Build.VERSION.SDK_INT >= 36) {
                info.setChecked(node.toggled == 2 ? AccessibilityNodeInfo.CHECKED_STATE_PARTIAL
                        : node.toggled == 1 ? AccessibilityNodeInfo.CHECKED_STATE_TRUE
                        : AccessibilityNodeInfo.CHECKED_STATE_FALSE);
            } else {
                info.setChecked(node.toggled != 0);
            }
        }
        // 只在有展开、收起动作时给原生展开状态：没有动作的节点状态词已经在状态描述里
        if (Build.VERSION.SDK_INT >= 36 && node.expanded != 0 && (node.can(ACT_EXPAND) || node.can(ACT_COLLAPSE))) {
            info.setExpandedState(node.expanded == 1 ? AccessibilityNodeInfo.EXPANDED_STATE_FULL
                    : AccessibilityNodeInfo.EXPANDED_STATE_COLLAPSED);
        }
        info.setCanOpenPopup(node.popup);
        // 只有状态、没有文字的分组也要能被读屏停留，否则“必填”“输入无效”读不到
        if (hasStates(node) && own == null && node.value == null && node.children.length > 0) {
            info.setScreenReaderFocusable(true);
        }

        // 动作
        if (node.can(ACT_CLICK)) {
            info.setClickable(true);
            info.addAction(AccessibilityAction.ACTION_CLICK);
        }
        if (node.can(ACT_SHOW_CONTEXT_MENU)) {
            info.setLongClickable(true);
            info.addAction(AccessibilityAction.ACTION_LONG_CLICK);
        }
        if (node.can(ACT_FOCUS)) {
            info.setFocusable(true);
            info.addAction(AccessibilityAction.ACTION_FOCUS);
        }
        if (node.can(ACT_BLUR) && virtual == focus) info.addAction(AccessibilityAction.ACTION_CLEAR_FOCUS);
        if (node.can(ACT_EXPAND)) info.addAction(AccessibilityAction.ACTION_EXPAND);
        if (node.can(ACT_COLLAPSE)) info.addAction(AccessibilityAction.ACTION_COLLAPSE);
        if (node.can(ACT_SCROLL_INTO_VIEW)) info.addAction(AccessibilityAction.ACTION_SHOW_ON_SCREEN);
        boolean down = node.can(ACT_SCROLL_DOWN), up = node.can(ACT_SCROLL_UP);
        boolean right = node.can(ACT_SCROLL_RIGHT), left = node.can(ACT_SCROLL_LEFT);
        if (down || up || right || left) {
            info.setScrollable(true);
            if (down || right) info.addAction(AccessibilityAction.ACTION_SCROLL_FORWARD);
            if (up || left) info.addAction(AccessibilityAction.ACTION_SCROLL_BACKWARD);
            if (down) info.addAction(AccessibilityAction.ACTION_SCROLL_DOWN);
            if (up) info.addAction(AccessibilityAction.ACTION_SCROLL_UP);
            if (right) info.addAction(AccessibilityAction.ACTION_SCROLL_RIGHT);
            if (left) info.addAction(AccessibilityAction.ACTION_SCROLL_LEFT);
        }
        if (node.can(ACT_INCREMENT)) info.addAction(AccessibilityAction.ACTION_SCROLL_FORWARD);
        if (node.can(ACT_DECREMENT)) info.addAction(AccessibilityAction.ACTION_SCROLL_BACKWARD);
        if (node.editText()) {
            if (node.can(ACT_SET_VALUE)) info.addAction(AccessibilityAction.ACTION_SET_TEXT);
            if (node.can(ACT_SET_TEXT_SELECTION)) {
                info.addAction(AccessibilityAction.ACTION_SET_SELECTION);
                info.addAction(AccessibilityAction.ACTION_NEXT_AT_MOVEMENT_GRANULARITY);
                info.addAction(AccessibilityAction.ACTION_PREVIOUS_AT_MOVEMENT_GRANULARITY);
                info.setMovementGranularities(AccessibilityNodeInfo.MOVEMENT_GRANULARITY_CHARACTER
                        | AccessibilityNodeInfo.MOVEMENT_GRANULARITY_WORD
                        | AccessibilityNodeInfo.MOVEMENT_GRANULARITY_PARAGRAPH);
            }
        } else if (node.can(ACT_SET_VALUE) && node.hasRange) {
            info.addAction(AccessibilityAction.ACTION_SET_PROGRESS);
        }
        for (int i = 0; i < node.customIds.length; i++) {
            if (node.customIds[i] == DISMISS_ID) {
                info.setDismissable(true);
                info.addAction(AccessibilityAction.ACTION_DISMISS);
            } else {
                info.addAction(new AccessibilityAction(CUSTOM_BASE + i, node.customLabels[i]));
            }
        }
        if (virtual != accessibilityFocus) info.addAction(AccessibilityAction.ACTION_ACCESSIBILITY_FOCUS);
        else info.addAction(AccessibilityAction.ACTION_CLEAR_ACCESSIBILITY_FOCUS);

        // 集合：滑块和进度条的范围、列表和表格的行列
        if (node.hasRange) {
            boolean progress = node.cls.equals("android.widget.ProgressBar");
            info.setRangeInfo(AccessibilityNodeInfo.RangeInfo.obtain(AccessibilityNodeInfo.RangeInfo.RANGE_TYPE_FLOAT,
                    (float) node.min, (float) node.max, (float) node.current));
            if (progress) info.setClickable(false);
        }
        // 集合：有行列的是表格；子节点带序号的是列表、单选组、标签栏、树
        boolean table = node.rows >= 0;
        int items = table ? 0 : setSize(node, 0);
        if (table || items > 0 || node.cls.equals("android.widget.ListView")) {
            int selection = node.has(F_MULTISELECTABLE) ? AccessibilityNodeInfo.CollectionInfo.SELECTION_MODE_MULTIPLE
                    : itemsSelectable(node, 0) ? AccessibilityNodeInfo.CollectionInfo.SELECTION_MODE_SINGLE
                    : AccessibilityNodeInfo.CollectionInfo.SELECTION_MODE_NONE;
            info.setCollectionInfo(AccessibilityNodeInfo.CollectionInfo.obtain(
                    table ? node.rows : items > 0 ? items : node.children.length,
                    table ? Math.max(1, node.columns) : 1, node.hierarchical, selection));
        }
        boolean header = node.has(F_HEADING) || node.has(F_CELL_HEADER);
        if (node.cellRow >= 0) {
            info.setCollectionItemInfo(AccessibilityNodeInfo.CollectionItemInfo.obtain(node.cellRow, node.rowSpan,
                    node.cellColumn, node.columnSpan, header, node.has(F_SELECTED)));
        } else if (node.position >= 0) {
            info.setCollectionItemInfo(AccessibilityNodeInfo.CollectionItemInfo.obtain(node.position - 1, 1, 0, 1,
                    header, node.has(F_SELECTED)));
        }
    }

    private static boolean hasStates(Node node) {
        return node.stateDescription != null || node.has(F_INVALID);
    }

    /** 引用节点的文字（名字，没有名字时是值）。查询时解析，增量更新里只发变化的节点也不会过时。 */
    private String textOf(long[] ids) {
        String text = null;
        for (long id : ids) {
            Node target = nodes.get(id);
            if (target != null) text = join(text, target.name != null ? target.name : target.value);
        }
        return text;
    }

    /**
     * 列表、树里项目的总数：先看子节点声明的同类总数（{@code aria-setsize}）或行数，再往没有名字的包装容器
     * （树的滚动层）里找。没有时是 0。
     */
    private int setSize(Node node, int depth) {
        for (long id : node.children) {
            Node child = nodes.get(id);
            if (child == null || child.has(F_HIDDEN)) continue;
            if (child.position >= 0) return child.size;
            if (child.rows >= 0) return child.rows;
            if (depth < 2 && child.name == null && child.value == null) {
                int inner = setSize(child, depth + 1);
                if (inner > 0) return inner;
            }
        }
        return 0;
    }

    /** 项目是否可选中（单选列表、树）：第一个带序号或行列的项目有选中状态。 */
    private boolean itemsSelectable(Node node, int depth) {
        for (long id : node.children) {
            Node child = nodes.get(id);
            if (child == null || child.has(F_HIDDEN)) continue;
            if (child.position >= 0 || child.cellRow >= 0) return child.has(F_SELECTABLE);
            if (depth < 2 && child.name == null && child.value == null && itemsSelectable(child, depth + 1)) return true;
        }
        return false;
    }

    // ---- 动作 ----

    private boolean perform(int virtual, int action, Bundle args) {
        Node node = virtual == HOST ? root : byVirtual.get(virtual);
        if (node == null) return virtual == HOST && view.performAccessibilityAction(action, args);
        if (action == AccessibilityNodeInfo.ACTION_ACCESSIBILITY_FOCUS) {
            if (accessibilityFocus == virtual) return false;
            int old = accessibilityFocus;
            accessibilityFocus = virtual;
            view.invalidate();
            if (old != NONE) sendEvent(old, AccessibilityEvent.TYPE_VIEW_ACCESSIBILITY_FOCUS_CLEARED, 0);
            sendEvent(virtual, AccessibilityEvent.TYPE_VIEW_ACCESSIBILITY_FOCUSED, 0);
            return true;
        }
        if (action == AccessibilityNodeInfo.ACTION_CLEAR_ACCESSIBILITY_FOCUS) {
            if (accessibilityFocus != virtual) return false;
            accessibilityFocus = NONE;
            view.invalidate();
            sendEvent(virtual, AccessibilityEvent.TYPE_VIEW_ACCESSIBILITY_FOCUS_CLEARED, 0);
            return true;
        }
        if (action == AccessibilityNodeInfo.ACTION_DISMISS) {
            // 目标节点上声明了关闭就用它，窗口层面没有目标时交给框架找最上层的可关闭节点
            return virtual == HOST ? host.dismiss() : perform(node, CUSTOM_ACTION, DISMISS_ID, 0, null);
        }
        if (virtual == HOST) return false;
        boolean handled = dispatch(node, action, args);
        if (handled) host.invalidate();
        return handled;
    }

    private boolean perform(Node node, int action, double a, double b, String text) {
        return host.perform(node.id, action, a, b, text);
    }

    private boolean dispatch(Node node, int action, Bundle args) {
        switch (action) {
            case AccessibilityNodeInfo.ACTION_CLICK:
                return node.can(ACT_CLICK) && perform(node, ACT_CLICK, 0, 0, null);
            case AccessibilityNodeInfo.ACTION_LONG_CLICK:
                return node.can(ACT_SHOW_CONTEXT_MENU) && perform(node, ACT_SHOW_CONTEXT_MENU, 0, 0, null);
            case AccessibilityNodeInfo.ACTION_FOCUS:
                return node.can(ACT_FOCUS) && perform(node, ACT_FOCUS, 0, 0, null);
            case AccessibilityNodeInfo.ACTION_CLEAR_FOCUS:
                return node.can(ACT_BLUR) && perform(node, ACT_BLUR, 0, 0, null);
            case AccessibilityNodeInfo.ACTION_EXPAND:
                return node.can(ACT_EXPAND) && perform(node, ACT_EXPAND, 0, 0, null);
            case AccessibilityNodeInfo.ACTION_COLLAPSE:
                return node.can(ACT_COLLAPSE) && perform(node, ACT_COLLAPSE, 0, 0, null);
            case AccessibilityNodeInfo.ACTION_SCROLL_FORWARD:
                // 滚动容器翻一页；滑块、步进器加一档
                if (node.can(ACT_SCROLL_DOWN)) return perform(node, ACT_SCROLL_DOWN, 1, 0, null);
                if (node.can(ACT_SCROLL_RIGHT)) return perform(node, ACT_SCROLL_RIGHT, 1, 0, null);
                return node.can(ACT_INCREMENT) && perform(node, ACT_INCREMENT, 0, 0, null);
            case AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD:
                if (node.can(ACT_SCROLL_UP)) return perform(node, ACT_SCROLL_UP, 1, 0, null);
                if (node.can(ACT_SCROLL_LEFT)) return perform(node, ACT_SCROLL_LEFT, 1, 0, null);
                return node.can(ACT_DECREMENT) && perform(node, ACT_DECREMENT, 0, 0, null);
            case AccessibilityNodeInfo.ACTION_SET_TEXT: {
                CharSequence text = args == null ? null
                        : args.getCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE);
                return text != null && node.can(ACT_SET_VALUE) && perform(node, ACT_SET_VALUE, 0, 0, text.toString());
            }
            case AccessibilityNodeInfo.ACTION_SET_SELECTION: {
                int start = args == null ? 0 : args.getInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_START_INT, 0);
                int end = args == null ? start : args.getInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_END_INT, start);
                return node.can(ACT_SET_TEXT_SELECTION) && perform(node, ACT_SET_TEXT_SELECTION, start, end, null);
            }
            case AccessibilityNodeInfo.ACTION_NEXT_AT_MOVEMENT_GRANULARITY:
                return traverse(node, args, true);
            case AccessibilityNodeInfo.ACTION_PREVIOUS_AT_MOVEMENT_GRANULARITY:
                return traverse(node, args, false);
            default:
        }
        // 标准动作里编号不是常量的那些（AccessibilityAction）和自定义动作
        if (action == AccessibilityAction.ACTION_SCROLL_DOWN.getId()) return node.can(ACT_SCROLL_DOWN) && perform(node, ACT_SCROLL_DOWN, 1, 0, null);
        if (action == AccessibilityAction.ACTION_SCROLL_UP.getId()) return node.can(ACT_SCROLL_UP) && perform(node, ACT_SCROLL_UP, 1, 0, null);
        if (action == AccessibilityAction.ACTION_SCROLL_RIGHT.getId()) return node.can(ACT_SCROLL_RIGHT) && perform(node, ACT_SCROLL_RIGHT, 1, 0, null);
        if (action == AccessibilityAction.ACTION_SCROLL_LEFT.getId()) return node.can(ACT_SCROLL_LEFT) && perform(node, ACT_SCROLL_LEFT, 1, 0, null);
        if (action == AccessibilityAction.ACTION_SHOW_ON_SCREEN.getId()) return node.can(ACT_SCROLL_INTO_VIEW) && perform(node, ACT_SCROLL_INTO_VIEW, 0, 0, null);
        if (action == AccessibilityAction.ACTION_SET_PROGRESS.getId() && args != null) {
            float progress = args.getFloat(AccessibilityNodeInfo.ACTION_ARGUMENT_PROGRESS_VALUE, Float.NaN);
            return !Float.isNaN(progress) && node.can(ACT_SET_VALUE) && perform(node, ACT_SET_VALUE, progress, 1, null);
        }
        int index = action - CUSTOM_BASE;
        if (index >= 0 && index < node.customIds.length) return perform(node, CUSTOM_ACTION, node.customIds[index], 0, null);
        return false;
    }

    /** 文本框里按字符、词、段落移动光标，读屏据此逐字朗读。 */
    private boolean traverse(Node node, Bundle args, boolean forward) {
        if (!node.editText() || !node.can(ACT_SET_TEXT_SELECTION) || args == null) return false;
        int granularity = args.getInt(AccessibilityNodeInfo.ACTION_ARGUMENT_MOVEMENT_GRANULARITY_INT);
        boolean extend = args.getBoolean(AccessibilityNodeInfo.ACTION_ARGUMENT_EXTEND_SELECTION_BOOLEAN);
        String text = node.value == null ? "" : node.value;
        int cursor = node.selEnd < 0 ? (forward ? 0 : text.length()) : node.selEnd;
        int next = step(text, cursor, granularity, forward);
        if (next < 0) return false;
        int anchor = extend && node.selStart >= 0 ? node.selStart : next;
        if (!perform(node, ACT_SET_TEXT_SELECTION, anchor, next, null)) return false;
        AccessibilityEvent event = AccessibilityEvent.obtain(AccessibilityEvent.TYPE_VIEW_TEXT_TRAVERSED_AT_MOVEMENT_GRANULARITY);
        event.setPackageName(view.getContext().getPackageName());
        event.setClassName(node.cls);
        event.setSource(view, node.virtual);
        event.setMovementGranularity(granularity);
        event.setFromIndex(Math.min(cursor, next));
        event.setToIndex(Math.max(cursor, next));
        event.setAction(forward ? AccessibilityNodeInfo.ACTION_NEXT_AT_MOVEMENT_GRANULARITY
                : AccessibilityNodeInfo.ACTION_PREVIOUS_AT_MOVEMENT_GRANULARITY);
        event.getText().add(text);
        ViewParent parent = view.getParent();
        if (parent != null) parent.requestSendAccessibilityEvent(view, event);
        return true;
    }

    private static int step(String text, int cursor, int granularity, boolean forward) {
        if (forward ? cursor >= text.length() : cursor <= 0) return -1;
        if (granularity == AccessibilityNodeInfo.MOVEMENT_GRANULARITY_PARAGRAPH) {
            if (forward) {
                int end = text.indexOf('\n', cursor);
                return end < 0 ? text.length() : end + 1;
            }
            int start = text.lastIndexOf('\n', Math.max(0, cursor - 2));
            return start < 0 ? 0 : start + 1;
        }
        BreakIterator iterator = granularity == AccessibilityNodeInfo.MOVEMENT_GRANULARITY_WORD
                ? BreakIterator.getWordInstance() : BreakIterator.getCharacterInstance();
        iterator.setText(text);
        int boundary = forward ? iterator.following(cursor) : iterator.preceding(cursor);
        if (boundary == BreakIterator.DONE) return forward ? text.length() : 0;
        return boundary;
    }
}

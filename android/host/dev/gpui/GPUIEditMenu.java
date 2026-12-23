package dev.gpui;

import android.graphics.Rect;
import android.view.ActionMode;
import android.view.Menu;
import android.view.MenuItem;
import android.view.View;
import android.widget.Magnifier;

/**
 * 触屏文字选择的系统呈现：编辑菜单用浮动 {@link ActionMode}，放大镜用 {@link Magnifier}。
 * 手柄由框架自绘。协议见 {@code docs/touch-and-platform-views.md} 第 2 节。
 *
 * <p>菜单项编号就是 {@code EditAction::code}：剪切 0、复制 1、粘贴 2、选择 3、全选 4。
 * 框架请求显示、更新、关闭都在 {@code frame} 里同步触发；用户的选择和系统关闭菜单则在
 * 主线程的触摸或事件里，不在 {@code frame} 里，才能回调框架。
 */
final class GPUIEditMenu {
    /** 回到框架的入口。 */
    interface Host {
        boolean action(int token, int code);
        void dismissed(int token);
    }

    private static final int FIRST_ID = 0x4D10;
    private static final int[] TITLES = {
        android.R.string.cut, android.R.string.copy, android.R.string.paste,
        android.R.string.selectTextMode, android.R.string.selectAll,
    };

    private final View view;
    private final Host host;
    private ActionMode mode;
    private int token;
    private int available;
    private final Rect anchor = new Rect();
    /** 框架（或我们自己）关闭菜单时，不再向框架回报“被系统关闭”。 */
    private boolean closing;

    private Magnifier magnifier;
    private float zoom;

    GPUIEditMenu(View view, Host host) {
        this.view = view;
        this.host = host;
    }

    private final ActionMode.Callback2 callback = new ActionMode.Callback2() {
        @Override public boolean onCreateActionMode(ActionMode actionMode, Menu menu) {
            populate(menu);
            return true;
        }

        @Override public boolean onPrepareActionMode(ActionMode actionMode, Menu menu) {
            populate(menu);
            return true;
        }

        @Override public boolean onActionItemClicked(ActionMode actionMode, MenuItem item) {
            int code = item.getItemId() - FIRST_ID;
            if (code < 0 || code >= TITLES.length) return false;
            int current = token;
            // 动作之后菜单收起（和系统文本框一样）；框架需要时会用新的令牌再请求显示
            closing = true;
            actionMode.finish();
            closing = false;
            mode = null;
            host.action(current, code);
            host.dismissed(current);
            return true;
        }

        @Override public void onDestroyActionMode(ActionMode actionMode) {
            if (mode != actionMode) return;
            mode = null;
            if (!closing) host.dismissed(token);
        }

        @Override public void onGetContentRect(ActionMode actionMode, View source, Rect outRect) {
            outRect.set(anchor);
        }
    };

    private void populate(Menu menu) {
        menu.clear();
        for (int code = 0; code < TITLES.length; code++) {
            if ((available & (1 << code)) == 0) continue;
            menu.add(Menu.NONE, FIRST_ID + code, code, TITLES[code])
                    .setShowAsAction(MenuItem.SHOW_AS_ACTION_IF_ROOM);
        }
    }

    /** 请求显示或更新菜单。矩形是要避开的选区，窗口逻辑像素。 */
    void show(int token, float x, float y, float width, float height, int available, float density) {
        anchor.set(Math.round(x * density), Math.round(y * density),
                Math.round((x + width) * density), Math.round((y + height) * density));
        this.available = available;
        if (mode != null && this.token == token) {
            // 内容或锚点变了：重新生成菜单项并把浮动工具栏移到新位置
            mode.invalidate();
            mode.invalidateContentRect();
            return;
        }
        hide();
        this.token = token;
        mode = view.startActionMode(callback, ActionMode.TYPE_FLOATING);
    }

    void hide() {
        if (mode == null) return;
        ActionMode old = mode;
        mode = null;
        closing = true;
        old.finish();
        closing = false;
    }

    /** 放大镜：{@code focus} 是被放大的点，{@code center} 是放大镜中心，都是窗口逻辑像素。 */
    void magnify(boolean visible, float focusX, float focusY, float centerX, float centerY,
                 float scale, float density) {
        if (!visible) {
            if (magnifier != null) magnifier.dismiss();
            return;
        }
        if (magnifier == null) {
            magnifier = new Magnifier.Builder(view).setInitialZoom(Math.max(1, scale)).build();
            zoom = Math.max(1, scale);
        } else if (zoom != scale && scale >= 1) {
            magnifier.setZoom(scale);
            zoom = scale;
        }
        magnifier.show(focusX * density, focusY * density, centerX * density, centerY * density);
    }

    void release() {
        hide();
        if (magnifier != null) {
            magnifier.dismiss();
            magnifier = null;
        }
    }
}

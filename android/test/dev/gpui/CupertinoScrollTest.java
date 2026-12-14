package dev.gpui;

/** 用 Java 17 直接与宿主的 CupertinoScroll.java 一起编译运行，无需 Android 设备。 */
public final class CupertinoScrollTest {
    private static float coast(int moveGap, int upGap, int sinceSampleMs) {
        CupertinoScroll scroll = new CupertinoScroll();
        scroll.down(0, 0, 0);
        for (int t = 10; t <= 50; t += 10) scroll.move(t, 0, -0.3f * t, true);
        int last = 60 + moveGap;
        scroll.move(last - 10, 0, -0.3f * (last - 10), true);
        scroll.move(last, 0, -0.3f * last, true);
        scroll.move(last + upGap, 0, -0.3f * last, false);
        // 模拟输入队列延迟。最后一个 MOVE 和 UP 的事件间隔独立于实际送达间隔。
        long released = last + Math.max(upGap, sinceSampleMs);
        scroll.release(released, sinceSampleMs);
        return scroll.coasting() ? scroll.step(released + 100, 1) : 0;
    }

    public static void main(String[] args) {
        float fast = coast(10, 1, 1);
        if (fast >= -25 || fast <= -30) throw new AssertionError("连续快拖应按松手速度滑行");
        if (coast(10, 58, 1) != fast) throw new AssertionError("排队的 MOVE 不应丢失速度");
        if (coast(10, 58, 58) != 0) throw new AssertionError("停住后抬手不应滑行");
        if (coast(10, 1, 40) != fast || coast(10, 1, 41) != 0) {
            throw new AssertionError("抬手判停应使用实际送达间隔");
        }
        if (Math.abs(coast(40, 1, 1) - fast) > 0.01f || coast(41, 1, 1) != 0) {
            throw new AssertionError("MOVE 之间应使用连续的事件时间");
        }
    }
}

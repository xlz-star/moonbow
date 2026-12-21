package dev.gpui;

/** 单指滚动。采样以事件时间为准，滑行按实际经过的时间计算。位置和速度均使用 dp。 */
final class CupertinoScroll {
    // Flutter 的 ScrollDragController、VelocityTracker 和 BouncingScrollPhysics.normal。
    private static final float THRESHOLD = 3.5f;
    private static final int STOP_MS = 40;
    private static final double LOG_DRAG = Math.log(0.135);
    private final long[] times = new long[20];
    private final float[] xs = new float[times.length], ys = new float[times.length];
    private int count, newest;
    private float downX, downY, lastX, lastY, pending;
    private long lastMove;
    private boolean horizontal, dragging, moving;
    private double velocity, distance;
    private long released;

    void down(long time, float x, float y) {
        lastX = downX = x;
        lastY = downY = y;
        newest = 0;
        count = 1;
        times[0] = time;
        xs[0] = x;
        ys[0] = y;
        dragging = moving = false;
        pending = 0;
        velocity = 0;
    }

    boolean horizontal() { return horizontal; }
    boolean dragging() { return dragging; }
    boolean coasting() { return velocity != 0; }
    void stop() { velocity = 0; }

    float move(long time, float x, float y, boolean sample) {
        float deltaX = x - lastX, deltaY = y - lastY;
        lastX = x;
        lastY = y;
        // 定轴前的移动也参与短促甩动的估速。同一毫秒的多个采样只保留最后一个。
        if (sample) {
            if (time != times[newest]) {
                newest = (newest + 1) % times.length;
                count = Math.min(count + 1, times.length);
                times[newest] = time;
            }
            xs[newest] = x;
            ys[newest] = y;
        }
        if (!dragging) {
            float dx = Math.abs(x - downX), dy = Math.abs(y - downY);
            if (Math.max(dx, dy) <= THRESHOLD) return 0;
            horizontal = dx > dy;
            dragging = true;
            pending = horizontal ? x - downX - deltaX : y - downY - deltaY;
        }
        float delta = horizontal ? deltaX : deltaY;
        if (delta == 0) {
            if (time - lastMove > 50) moving = false;
            return 0;
        }
        lastMove = time;
        if (moving) return delta;
        pending += delta;
        if (Math.abs(pending) <= THRESHOLD) return 0;
        moving = true;
        pending = 0;
        // 普通起拖只交付一小段，快速甩动保留这一整个采样的位移。
        return Math.abs(delta) > 24 ? delta
                : Math.copySign(Math.min(Math.abs(delta), THRESHOLD / 3), delta);
    }

    // 最近 100 ms 连续样本的二次最小二乘拟合。消去常数项，取最新点的一阶导数。
    private double estimate() {
        long end = times[newest];
        float[] positions = horizontal ? xs : ys;
        long previous = end;
        int n = 0;
        double t1 = 0, t2 = 0, t3 = 0, t4 = 0, y0 = 0, y1 = 0, y2 = 0, offset = 0;
        for (int i = newest; n < count; i = (i + times.length - 1) % times.length) {
            if (end - times[i] > 100 || previous - times[i] > STOP_MS) break;
            previous = times[i];
            double t = times[i] - end;
            offset = positions[i] - positions[newest];
            t1 += t;
            t2 += t * t;
            t3 += t * t * t;
            t4 += t * t * t * t;
            y0 += offset;
            y1 += offset * t;
            y2 += offset * t * t;
            n++;
        }
        if (n < 3 || Math.abs(offset) <= 18) return 0;
        double a = t2 - t1 * t1 / n, b = t3 - t1 * t2 / n, c = t4 - t2 * t2 / n;
        double speed = 1000 * ((y1 - t1 * y0 / n) * c - (y2 - t2 * y0 / n) * b) / (a * c - b * b);
        return Math.abs(speed) > 100 ? Math.max(-8000, Math.min(8000, speed)) : 0;
    }

    float releaseVelocity(long sinceSampleMs) {
        return sinceSampleMs > STOP_MS ? 0 : (float)estimate();
    }

    void release(long time, long sinceSampleMs) {
        // MOVE 之间按事件时间断开采样。UP 不参与拟合，只看收到最后一个样本后过了多久。
        velocity = releaseVelocity(sinceSampleMs);
        distance = 0;
        released = time;
    }

    float step(long time, float scale) {
        double remaining = velocity * Math.exp(LOG_DRAG * (time - released) / 1000.0);
        double next = (remaining - velocity) / LOG_DRAG;
        float delta = (float) (next - distance);
        distance = next;
        // 50 ms 内不足一个设备像素。
        if (Math.abs(remaining) * scale < 20) stop();
        return delta;
    }
}

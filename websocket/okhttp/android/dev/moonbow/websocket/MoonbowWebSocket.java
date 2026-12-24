package dev.moonbow.websocket;

import java.io.InterruptedIOException;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.TimeUnit;
import javax.net.ssl.SSLException;
import okhttp3.Dispatcher;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;
import okhttp3.WebSocket;
import okhttp3.WebSocketListener;
import okio.ByteString;

/**
 * websocket/okhttp 的 Java 部分：一条 OkHttp 的 WebSocket 连接，把回调转给 C（native.c）。
 *
 * <p>`connection` 是 C 一侧的连接，{@link #finish} 之后不能再用。OkHttp 可能同时在读线程和写
 * 线程上回调，所以每次转交都在锁里先看有没有结束。
 */
public final class MoonbowWebSocket extends WebSocketListener {
    // 与 websocket/transport.h 一致
    private static final int OPENED = 0;
    private static final int TEXT = 1;
    private static final int BINARY = 2;
    private static final int CLOSED = 3;

    private static final int INVALID = 1;
    private static final int TIMEOUT = 2;
    private static final int UNAVAILABLE = 3;
    private static final int TLS = 4;
    private static final int TOO_LARGE = 5;
    private static final int REJECTED = 1000;

    private final long connection;
    private final int maxBytes;
    private WebSocket socket;
    private boolean finished;

    private static native void push(long connection, int kind, int code, byte[] data);

    private static native void finish(long connection, int code);

    MoonbowWebSocket(long connection, int maxBytes) {
        this.connection = connection;
        this.maxBytes = maxBytes;
    }

    /** 一个客户端共用的 OkHttpClient。连接时限由 MoonBit 一侧计算，这里都不限。 */
    static OkHttpClient newClient() {
        Dispatcher dispatcher = new Dispatcher();
        // 每条连接一直占着一个名额，默认的 64 个用完后新的连接会一直排队
        dispatcher.setMaxRequests(Integer.MAX_VALUE);
        return new OkHttpClient.Builder()
                .dispatcher(dispatcher)
                .followRedirects(false)
                .followSslRedirects(false)
                .connectTimeout(0, TimeUnit.MILLISECONDS)
                .readTimeout(0, TimeUnit.MILLISECONDS)
                .writeTimeout(0, TimeUnit.MILLISECONDS)
                .build();
    }

    /** 不再有新连接：空闲的线程不用等一分钟才退出。 */
    static void closeClient(OkHttpClient client) {
        client.dispatcher().executorService().shutdown();
    }

    /** 开始连接。`headers` 是名字和值依次排列。 */
    synchronized void connect(OkHttpClient client, String url, String[] headers, int pingMs) {
        try {
            Request.Builder request = new Request.Builder().url(url);
            for (int i = 0; i + 1 < headers.length; i += 2) {
                request.addHeader(headers[i], headers[i + 1]);
            }
            if (pingMs > 0) {
                client = client.newBuilder().pingInterval(pingMs, TimeUnit.MILLISECONDS).build();
            }
            socket = client.newWebSocket(request.build(), this);
        } catch (IllegalArgumentException error) {
            end(INVALID);
        }
    }

    void send(byte[] data, boolean text) {
        if (text) {
            socket.send(new String(data, StandardCharsets.UTF_8));
        } else {
            socket.send(ByteString.of(data));
        }
    }

    long buffered() {
        return socket == null ? 0 : socket.queueSize();
    }

    /** OkHttp 发完排队的消息后才发关闭帧。 */
    void close(int code, byte[] reason) {
        socket.close(code, new String(reason, StandardCharsets.UTF_8));
    }

    /** 立即断开。随后 OkHttp 回调 onFailure，在那里结束。 */
    void cancel() {
        if (socket != null) {
            socket.cancel();
        }
    }

    private synchronized void emit(int kind, int code, byte[] data) {
        if (!finished) {
            push(connection, kind, code, data);
        }
    }

    private synchronized void end(int code) {
        if (!finished) {
            finished = true;
            finish(connection, code);
        }
    }

    private void message(int kind, byte[] data) {
        // OkHttp 没有上限设置，只能在收完之后检查
        if (data.length > maxBytes) {
            end(TOO_LARGE);
            cancel();
        } else {
            emit(kind, 0, data);
        }
    }

    @Override
    public void onOpen(WebSocket socket, Response response) {
        String protocol = response.header("Sec-WebSocket-Protocol");
        emit(OPENED, 0, protocol == null ? new byte[0] : protocol.getBytes(StandardCharsets.UTF_8));
    }

    @Override
    public void onMessage(WebSocket socket, String text) {
        message(TEXT, text.getBytes(StandardCharsets.UTF_8));
    }

    @Override
    public void onMessage(WebSocket socket, ByteString bytes) {
        message(BINARY, bytes.toByteArray());
    }

    @Override
    public void onClosing(WebSocket socket, int code, String reason) {
        // 对方先关闭时要由应用回应。1005 表示对方没有给码，不能发出去。本端已经要求关闭时
        // 这次调用没有效果。
        socket.close(code == 1005 ? 1000 : code, null);
    }

    @Override
    public void onClosed(WebSocket socket, int code, String reason) {
        emit(CLOSED, code, reason.getBytes(StandardCharsets.UTF_8));
        end(0);
    }

    @Override
    public void onFailure(WebSocket socket, Throwable error, Response response) {
        if (response != null && response.code() != 101) {
            end(REJECTED + response.code());
        } else if (error instanceof InterruptedIOException) {
            end(TIMEOUT);
        } else if (error instanceof SSLException) {
            end(TLS);
        } else {
            end(UNAVAILABLE);
        }
    }
}

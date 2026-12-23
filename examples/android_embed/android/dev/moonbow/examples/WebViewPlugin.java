package dev.moonbow.examples;

import android.annotation.SuppressLint;
import android.content.Context;
import android.graphics.Bitmap;
import android.view.View;
import android.webkit.WebChromeClient;
import android.webkit.WebView;
import android.webkit.WebViewClient;

import dev.gpui.GPUIMessenger;
import dev.gpui.GPUIPlatformViews;
import dev.gpui.GPUIPlugin;

import org.json.JSONObject;

import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.CompletableFuture;

/**
 * 示例：把 {@link WebView} 注册成原生视图 kind "webview"。框架默认不带它，用到的应用自己注册。
 *
 * <p>params：{@code url}（要打开的网址）；变化时重新加载。
 * <p>通道 {@code moonbow/platform_view/webview/<id>}（见 {@code @ui.platform_view_channel}）：
 * 方法 {@code load(url)}、{@code reload}、{@code back}；事件流推送 {@code {"url","title","progress"}}。
 */
public final class WebViewPlugin implements GPUIPlugin {
    @Override public void onAttach(Binding binding) {
        GPUIMessenger messenger = binding.messenger();
        GPUIPlatformViews.register("webview", (context, id, params, channel) ->
                new WebViewHost(context, messenger, params, channel));
    }

    private static final class WebViewHost implements GPUIPlatformViews.PlatformView {
        private final WebView web;
        private final GPUIMessenger messenger;
        private final String channel;
        private GPUIMessenger.EventSink sink;
        private String url = "";
        private String loaded = "";

        @SuppressLint("SetJavaScriptEnabled")
        WebViewHost(Context context, GPUIMessenger messenger, JSONObject params, String channel) {
            this.messenger = messenger;
            this.channel = channel;
            web = new WebView(context);
            web.getSettings().setJavaScriptEnabled(true);
            web.getSettings().setDomStorageEnabled(true);
            web.setWebViewClient(new WebViewClient() {
                @Override public void onPageStarted(WebView view, String page, Bitmap icon) { loaded = page; push(0); }
                @Override public void onPageFinished(WebView view, String page) { loaded = page; push(100); }
            });
            web.setWebChromeClient(new WebChromeClient() {
                @Override public void onProgressChanged(WebView view, int progress) { push(progress); }
                @Override public void onReceivedTitle(WebView view, String title) { push(web.getProgress()); }
            });
            messenger.setMethodHandler(channel, (method, arguments) -> {
                switch (method) {
                    case "load":
                        load(String.valueOf(arguments));
                        break;
                    case "reload":
                        web.reload();
                        break;
                    case "back":
                        if (web.canGoBack()) web.goBack();
                        break;
                    default:
                        throw new GPUIMessenger.ChannelError("not_implemented", method);
                }
                return CompletableFuture.completedFuture(null);
            });
            messenger.setStreamHandler(channel, (arguments, events) -> {
                sink = events;
                return () -> { if (sink == events) sink = null; };
            });
            update(params);
        }

        private void push(int progress) {
            if (sink == null) return;
            Map<String, Object> event = new HashMap<>();
            event.put("url", loaded);
            event.put("title", web.getTitle() == null ? "" : web.getTitle());
            event.put("progress", (long) progress);
            sink.emit(event);
        }

        private void load(String next) {
            if (next.isEmpty()) return;
            url = next;
            web.loadUrl(next);
        }

        @Override public View view() { return web; }

        @Override public void update(JSONObject params) {
            String next = params.optString("url", "");
            if (!next.equals(url)) load(next);
        }

        @Override public void dispose() {
            messenger.setMethodHandler(channel, null);
            messenger.setStreamHandler(channel, null);
            web.stopLoading();
            web.destroy();
        }
    }
}

package dev.gpui;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.util.Log;
import android.util.SparseArray;

import java.util.ArrayList;
import java.util.List;

/**
 * 插件注册表。GPUIActivity 在启动 MoonBit 之前调用 {@link #attach}：第一次调用时由 mb 生成的
 * GeneratedPlugins 逐个创建插件并调用 onAttach，之后把 Activity 的生命周期、结果和新 Intent
 * 转给插件。Activity 结果按宿主分配的 requestCode 找到发起的那次调用，并发的请求互不覆盖。
 */
public final class GPUIPlugins {
    private static final String TAG = "GPUIPlugins";
    // 留给插件的 requestCode 区间，避开应用自己常用的小整数。
    private static final int FIRST_CODE = 0x4D00, LAST_CODE = 0x4DFF;
    private static GPUIPlugins instance;

    private final List<String> ids = new ArrayList<>();
    private final List<GPUIPlugin> plugins = new ArrayList<>();
    private final SparseArray<Object> waiting = new SparseArray<>();
    private final GPUIPlugin.Binding binding;
    private Host host;
    private int nextCode = FIRST_CODE;

    private GPUIPlugins(Context context) {
        GPUIMessenger messenger = GPUIMessenger.shared();
        binding = new GPUIPlugin.Binding() {
            @Override public Context applicationContext() { return context; }
            @Override public GPUIMessenger messenger() { return messenger; }
        };
    }

    /** 由生成的 GeneratedPlugins 调用。插件的 onAttach 抛出的异常由调用方按插件记录。 */
    public void add(String id, GPUIPlugin plugin) {
        plugin.onAttach(binding);
        ids.add(id);
        plugins.add(plugin);
    }

    static void attach(Activity activity) {
        if (instance == null) {
            instance = new GPUIPlugins(activity.getApplicationContext());
            GeneratedPlugins.register(instance);
        }
        GPUIPlugins self = instance;
        if (self.host != null) self.detachHost(true);
        self.host = new Host(self, activity);
        for (int i = 0; i < self.plugins.size(); i++) {
            if (!(self.plugins.get(i) instanceof GPUIPlugin.ActivityAware)) continue;
            try {
                ((GPUIPlugin.ActivityAware) self.plugins.get(i)).onActivityAttached(self.host);
            } catch (RuntimeException error) {
                Log.e(TAG, "插件 " + self.ids.get(i) + " 处理 Activity 失败", error);
            }
        }
    }

    static void detach(Activity activity, boolean configurationChange) {
        GPUIPlugins self = instance;
        if (self != null && self.host != null && self.host.activity == activity) self.detachHost(configurationChange);
    }

    private void detachHost(boolean configurationChange) {
        Host old = host;
        host = null;
        old.listening = false;
        for (int i = 0; i < plugins.size(); i++) {
            if (!(plugins.get(i) instanceof GPUIPlugin.ActivityAware)) continue;
            try {
                ((GPUIPlugin.ActivityAware) plugins.get(i)).onActivityDetached(configurationChange);
            } catch (RuntimeException error) {
                Log.e(TAG, "插件 " + ids.get(i) + " 处理 Activity 失败", error);
            }
        }
    }

    static boolean activityResult(int requestCode, int resultCode, Intent data) {
        Object callback = take(requestCode);
        if (!(callback instanceof GPUIPlugin.ActivityResult)) return false;
        ((GPUIPlugin.ActivityResult) callback).onResult(resultCode, data);
        return true;
    }

    static boolean permissionsResult(int requestCode, String[] permissions, int[] grants) {
        Object callback = take(requestCode);
        if (!(callback instanceof GPUIPlugin.PermissionResult)) return false;
        ((GPUIPlugin.PermissionResult) callback).onResult(permissions, grants);
        return true;
    }

    static boolean newIntent(Activity activity, Intent intent) {
        Host current = current(activity);
        if (current == null) return false;
        for (GPUIPlugin.IntentListener listener : new ArrayList<>(current.intents)) {
            if (listener.onNewIntent(intent)) return true;
        }
        return false;
    }

    static void resumed(Activity activity) {
        Host current = current(activity);
        if (current != null) for (Runnable r : new ArrayList<>(current.resumes)) r.run();
    }

    static void paused(Activity activity) {
        Host current = current(activity);
        if (current != null) for (Runnable r : new ArrayList<>(current.pauses)) r.run();
    }

    private static Host current(Activity activity) {
        GPUIPlugins self = instance;
        return self != null && self.host != null && self.host.activity == activity ? self.host : null;
    }

    private static Object take(int requestCode) {
        GPUIPlugins self = instance;
        if (self == null) return null;
        Object callback = self.waiting.get(requestCode);
        if (callback != null) self.waiting.remove(requestCode);
        return callback;
    }

    // 分配一个没在等待的 requestCode。256 个同时等待的请求已经远超实际需要。
    private int allocate(Object callback) {
        for (int i = 0; i <= LAST_CODE - FIRST_CODE; i++) {
            int code = nextCode;
            nextCode = code == LAST_CODE ? FIRST_CODE : code + 1;
            if (waiting.get(code) == null) {
                waiting.put(code, callback);
                return code;
            }
        }
        throw new IllegalStateException("等待结果的插件请求太多");
    }

    private static final class Host implements GPUIPlugin.ActivityBinding {
        final GPUIPlugins owner;
        final Activity activity;
        final List<GPUIPlugin.IntentListener> intents = new ArrayList<>();
        final List<Runnable> resumes = new ArrayList<>();
        final List<Runnable> pauses = new ArrayList<>();
        boolean listening = true;

        Host(GPUIPlugins owner, Activity activity) {
            this.owner = owner;
            this.activity = activity;
        }

        @Override public Activity activity() { return activity; }

        @Override public void startActivityForResult(Intent intent, GPUIPlugin.ActivityResult callback) {
            int code = owner.allocate(callback);
            try {
                activity.startActivityForResult(intent, code);
            } catch (RuntimeException error) {
                owner.waiting.remove(code);
                throw error;
            }
        }

        @Override public void requestPermissions(String[] permissions, GPUIPlugin.PermissionResult callback) {
            activity.requestPermissions(permissions, owner.allocate(callback));
        }

        @Override public void addOnNewIntentListener(GPUIPlugin.IntentListener listener) {
            if (listening) intents.add(listener);
        }

        @Override public void addOnResumeListener(Runnable listener) {
            if (listening) resumes.add(listener);
        }

        @Override public void addOnPauseListener(Runnable listener) {
            if (listening) pauses.add(listener);
        }
    }
}

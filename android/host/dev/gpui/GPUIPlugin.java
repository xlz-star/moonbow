package dev.gpui;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;

/**
 * Moonbow 插件的宿主部分。插件包的 moonbow-plugin.json 在 android.plugin 里写出实现类，
 * mb 生成的 GeneratedPlugins 在第一个 GPUIActivity 启动 MoonBit 之前创建它并调用
 * {@link #onAttach}，每个进程一次。插件在这里注册自己的通道，通道名以插件的模块名开头。
 * 需要 Activity（启动别的界面拿结果、请求权限）的插件再实现 {@link ActivityAware}。
 * 所有回调都在主线程。
 */
public interface GPUIPlugin {
    void onAttach(Binding binding);

    default void onDetach() {}

    /** 进程级的环境。 */
    interface Binding {
        Context applicationContext();

        GPUIMessenger messenger();
    }

    /** 需要当前 Activity 的插件。 */
    interface ActivityAware {
        void onActivityAttached(ActivityBinding binding);

        /** configurationChange 为 true 时，马上会以重建的 Activity 再次 attach。 */
        void onActivityDetached(boolean configurationChange);
    }

    /** 当前 GPUIActivity。监听在 detach 时自动移除。 */
    interface ActivityBinding {
        Activity activity();

        /**
         * 启动另一个界面并取回结果。requestCode 由宿主分配，结果只交给这次调用的回调；
         * Activity 在等待期间重建时交给新的 Activity 收到的结果。
         */
        void startActivityForResult(Intent intent, ActivityResult callback);

        /** 请求运行时权限，结果只交给这次调用的回调。 */
        void requestPermissions(String[] permissions, PermissionResult callback);

        /** 新的 Intent（singleTask 再次打开、深链接）。返回 true 表示已处理。 */
        void addOnNewIntentListener(IntentListener listener);

        void addOnResumeListener(Runnable listener);

        void addOnPauseListener(Runnable listener);
    }

    interface ActivityResult {
        void onResult(int resultCode, Intent data);
    }

    interface PermissionResult {
        void onResult(String[] permissions, int[] grantResults);
    }

    interface IntentListener {
        boolean onNewIntent(Intent intent);
    }
}

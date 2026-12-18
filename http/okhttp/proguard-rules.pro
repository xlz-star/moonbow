# Moonbow 的 http/okhttp 经由 JNI 按名字调用 OkHttp 4.12。开启 R8 的应用在
# proguardFiles 里引用这个文件，防止这些类和方法被裁剪或改名。
-keep class okhttp3.OkHttpClient { *; }
-keep class okhttp3.OkHttpClient$Builder { *; }
-keep class okhttp3.Request$Builder { *; }
-keep class okhttp3.RequestBody { *; }
-keep class okhttp3.RequestBody$Companion { *; }
-keep class okhttp3.Call { *; }
-keep class okhttp3.Response { *; }
-keep class okhttp3.ResponseBody { *; }
-keep class okhttp3.Headers { *; }
-keep class okhttp3.ConnectionPool { *; }
# 只出现在上面方法签名里的类型：改名后 JNI 按签名找不到方法
-keep class okhttp3.Request
-keep class okhttp3.MediaType
# 宿主 Activity 的类加载器用来查找上面的类
-keep class dev.gpui.GPUIActivity

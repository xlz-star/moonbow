# Moonbow 的 websocket/okhttp 经由 JNI 按名字使用这个类，防止它被裁剪或改名。它对 OkHttp 的
# 引用在编译期就确定，不用另外保留。
-keep class dev.moonbow.websocket.MoonbowWebSocket { *; }
# 宿主 Activity 的类加载器用来查找上面的类
-keep class dev.gpui.GPUIActivity

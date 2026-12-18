// Android 上其他包的 C 代码调用 Java 用（见 `jni.h`）。

///|
extern "C" fn native_ready() -> Bool = "moonbow_jni_ready"

///|
/// JavaVM 和应用的类加载器都已记下（只在 Android 上为真）。
pub fn ready() -> Bool {
  native_ready()
}

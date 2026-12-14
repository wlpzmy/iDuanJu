# 丝滑优化 P1：R8 keep 规则。原则：功能一个不能缺，宁可多 keep。
# 未经编译/真机验证：插件、TVBox JAR/Python、TDLib、播放各内核必须回归。

# 本应用与 core：插件沙箱、反射、序列化、JNI 边界多，整体保留类名与成员。
-keep class app.iduanju.** { *; }
-keep class app.iduanju.core.** { *; }

# QuickJS 插件运行时（idj1 插件、TVBox JS 站点）
-keep class wang.harlon.quickjs.** { *; }
-keep class com.whl.quickjs.** { *; }

# Chaquopy/Python（TVBox Python 站点，-Pidj.python=true 时）
-keep class com.chaquo.python.** { *; }

# TDLib（Telegram 频道）
-keep class org.drinkless.tdlib.** { *; }
-keep class io.github.tdlib.** { *; }

# Media3 / ExoPlayer 与 FFmpeg 扩展解码器（播放器全部能力）
-keep class androidx.media3.** { *; }
-keep class org.jellyfin.media3.** { *; }

# Rhino（书源 JS 规则）、Gson 序列化模型、org.json
# 引擎本体整包保留（Context/ContextFactory/脚本编译与解释执行，书源 JS 功能不能丢）。
-keep class org.mozilla.javascript.** { *; }
# Rhino 完整 jar 内含桌面工具类 tools.debugger（Swing 调试器）与 tools.shell，
# 引用 Android 不存在的 AWT/Swing/Beans/JSR-223 类；这些类在 Android 上永不加载，
# 仅抑制 R8 missing-class 报错，不影响引擎本体。
-dontwarn java.awt.**
-dontwarn javax.swing.**
-dontwarn java.beans.**
-dontwarn javax.script.**
-dontwarn org.mozilla.javascript.tools.**
# OkHttp/Gson 的可选平台类（consumer rules 已覆盖大半，显式补齐防 R8 报错）
-dontwarn org.conscrypt.**
-dontwarn org.bouncycastle.**
-dontwarn org.openjsse.**
-dontwarn org.codehaus.mojo.animal_sniffer.**
-keep class com.google.gson.** { *; }
-keepattributes Signature
-keepattributes *Annotation*
-keep class org.json.** { *; }

# JNI 原生方法、枚举、序列化、WebView JS 桥
-keepclasseswithmembernames class * {
    native <methods>;
}
-keepclassmembers enum * {
    public static **[] values();
    public static ** valueOf(java.lang.String);
}
-keepclassmembers class * implements java.io.Serializable {
    static final long serialVersionUID;
    private static final java.io.ObjectStreamField[] serialPersistentFields;
    !static !transient <fields>;
    private void writeObject(java.io.ObjectOutputStream);
    private void readObject(java.io.ObjectInputStream);
    java.lang.Object writeReplace();
    java.lang.Object readResolve();
}
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}
# Parcelable CREATOR 与内部类元数据（反射/框架回调依赖）
-keepclassmembers class * implements android.os.Parcelable {
    public static final ** CREATOR;
}
-keepattributes InnerClasses,EnclosingMethod

# Compose / 协程调试元数据不影响功能，允许优化；保留行号便于崩溃定位
-keepattributes SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile

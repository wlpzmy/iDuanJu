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
-keep class org.mozilla.javascript.** { *; }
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

# Compose / 协程调试元数据不影响功能，允许优化；保留行号便于崩溃定位
-keepattributes SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile

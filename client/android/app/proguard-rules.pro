# Keep all custom app code to prevent release crashes
-keep class com.example.shenliyuan.** { *; }

# JPush
-keep class cn.jpush.android.** { *; }
-keep class cn.jiguang.** { *; }

# Flutter Local Notifications
-keep class com.dexterous.flutterlocalnotifications.** { *; }
-keepattributes Signature,InnerClasses,EnclosingMethod
-keep class com.google.gson.reflect.TypeToken { *; }
-keep class * extends com.google.gson.reflect.TypeToken { *; }

# 高德地图通过 JNI 回调地图引擎和覆盖物，定位和搜索未启用。
-keep class com.amap.api.maps.** { *; }
-keep class !com.autonavi.aps.**,!com.autonavi.jni.location.**,com.autonavi.** { *; }
-keep class com.amap.api.trace.** { *; }
# 如果后续引入了依赖 libapssdk.so 的功能，阻止生成缺少定位库的安装包。
-checkdiscard class com.autonavi.jni.location.security.NativeCore



# ONNX Runtime is accessed from JNI and looks up these classes by name.
# Without this, R8 removes/renames TensorInfo and inference aborts with
# "Pending exception java.lang.ClassNotFoundException: ai.onnxruntime.TensorInfo".
-keep class ai.onnxruntime.** { *; }
-keepclassmembers class ai.onnxruntime.** { *; }
-dontwarn ai.onnxruntime.**

# --- 日后开启 minify 时的预置规则（当前 minify 关闭，不生效）---
# 插件引用可选类时 R8 默认报 missing class 使构建失败，先宽松 dontwarn。
-dontwarn **
# Flutter 引擎与插件入口
-keep class io.flutter.** { *; }
-keep class com.cuc.newclass.** { *; }
# workmanager / home_widget 通过类名反射回调
-keep class androidx.work.** { *; }
-keep class es.antonborri.home_widget.** { *; }

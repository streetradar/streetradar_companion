# Keep TFLite / Ultralytics classes used by the native plugin in release builds.
-keep class org.tensorflow.** { *; }
-keep class com.ultralytics.** { *; }
-keep class ai.onnxruntime.** { *; }
-dontwarn org.tensorflow.**

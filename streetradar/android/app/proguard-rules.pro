# Keep TFLite / Ultralytics classes used by the native plugin in release builds.
-keep class org.tensorflow.** { *; }
-keep class com.ultralytics.** { *; }
-dontwarn org.tensorflow.**

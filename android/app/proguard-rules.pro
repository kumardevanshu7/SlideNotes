# Flutter Core
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }
-keep class io.flutter.embedding.engine.** { *; }
-dontwarn io.flutter.embedding.**

# Slide Notes native security & OTA bridges
-keep class com.arigatolabs.slide_notes.MainActivity { *; }
-keep class com.arigatolabs.slide_notes.OtaUpdateManager { *; }
-keep class com.arigatolabs.slide_notes.OtaVersionInfo { *; }
-keep class com.arigatolabs.slide_notes.OtaReleaseEntry { *; }

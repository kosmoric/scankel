# Suppress R8 warnings for optional unused ML Kit script recognizers.
# ArgonScanner uses only the bundled Latin on-device text recognizer on Android.
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**

# Keep Google ML Kit & Document Scanner plugin/Play Services classes and interfaces intact
# (in case R8/minify is re-enabled later).
-keep class com.google_mlkit_document_scanner.** { *; }
-keep class com.google.mlkit.** { *; }
-keep interface com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_vision_document_scanner.** { *; }
-keep interface com.google.android.gms.internal.mlkit_vision_document_scanner.** { *; }

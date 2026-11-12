# youtubedl-android (yt-dlp + Python + ffmpeg) працює через рефлексію й Jackson —
# без цих правил R8 перейменовує/вирізає класи і init() падає з ExceptionInInitializerError.
-keep class com.yausername.** { *; }
-keep class org.apache.commons.compress.** { *; }
-dontwarn org.apache.commons.compress.**
-keep class com.fasterxml.jackson.** { *; }
-dontwarn com.fasterxml.jackson.**
-keepattributes Signature, *Annotation*, InnerClasses, EnclosingMethod

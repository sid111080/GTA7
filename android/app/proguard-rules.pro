# R8/ProGuard правила Flutter-приложения (20 дек 2026, оптимизация размера).
# Сторонних плагинов нет; Java-слой Flutter embedding вызывается из native
# кода — не даём R8 его сжимать (слой tiny, экономия не критична, а риск
# reflectionsломанья — да).
-keep class io.flutter.** { *; }
-keep class io.flutter.embedding.** { *; }
-keep class io.flutter.plugin.** { *; }
# PlayStoreDeferredComponentManager ссылается на Play Core, которого в
# проекте нет (deferred components не используются) — R8 не должен ругаться.
-dontwarn com.google.android.play.core.**

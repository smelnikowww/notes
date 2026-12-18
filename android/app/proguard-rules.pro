# JGit references optional desktop/JDK APIs that are absent on Android.
-dontwarn java.lang.ProcessHandle
-dontwarn javax.management.**
-dontwarn org.ietf.jgss.**
-dontwarn org.slf4j.impl.**
-dontwarn org.eclipse.jgit.**

# Keep JGit entry points used through reflection/service loading.
-keep class org.eclipse.jgit.** { *; }
-keep class com.smelnikowww.notes.** { *; }

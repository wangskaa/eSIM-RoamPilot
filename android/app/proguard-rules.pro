# Add project specific ProGuard rules here.
# By default, the flags in this file are appended to flags specified
# in flutter_tools/gradle/flutter_proguard_rules.pro

# Preserve source lines, generic signatures, and annotations for Sentry crash
# symbolication, Kotlin coroutines/reflection, and platform method channels.
-keepattributes SourceFile,LineNumberTable,Signature,InnerClasses,EnclosingMethod,*Annotation*

# Preserve any JNI native entry points (Rust QRTR/FRB, gomobile, ML Kit, etc.).
-keepclasseswithmembernames,includedescriptorclasses class * {
    native <methods>;
}

# The ADB bridge helper is reached only by name: app_process names the starter
# class on the command line, and the helper's binder is reached through the
# AIDL stub.
-keep class io.github.wangskaa.esimroampilot.AdbBridgeStarter { *; }
-keep class io.github.wangskaa.esimroampilot.AdbBridgeServer { *; }
-keep class io.github.wangskaa.esimroampilot.IAdbBridge { *; }
-keep class io.github.wangskaa.esimroampilot.IAdbBridge$* { *; }

# Shizuku instantiates QrtrUserService & SimSlotShizukuService reflectively and Rust binds JNI methods by name.
-keep class io.github.wangskaa.esimroampilot.QrtrUserService { *; }
-keep class io.github.wangskaa.esimroampilot.IQrtrService { *; }
-keep class io.github.wangskaa.esimroampilot.IQrtrService$* { *; }
-keep class io.github.wangskaa.esimroampilot.SimSlotShizukuService { *; }
-keep class io.github.wangskaa.esimroampilot.ISimSlotShizukuService { *; }
-keep class io.github.wangskaa.esimroampilot.ISimSlotShizukuService$* { *; }
-keep class rikka.shizuku.** { *; }
-keep class moe.shizuku.server.** { *; }
-dontwarn rikka.shizuku.**
-dontwarn moe.shizuku.server.**

# SecureVaultPlugin invokes KeepAliveWidgetProvider.requestUpdate(Context) via Class.forName.
-keep class io.github.wangskaa.esimroampilot.KeepAliveWidgetProvider { *; }

# Go gomobile runtime (go.Seq) and MobilecoreBridge's reflective lookup of
# io.github.wangskaa.esimroampilot.vowifi.mobilecore.{Mobilecore,Host,Engine}.
-keep class go.** { *; }
-dontwarn go.**
-keep class io.github.wangskaa.esimroampilot.vowifi.** { *; }

# Sentry Android SDK & Google ML Kit barcode scanning native/reflective bridges.
-keep class io.sentry.** { *; }
-dontwarn io.sentry.**
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.libraries.barhopper.** { *; }
-dontwarn com.google.mlkit.**

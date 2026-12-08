# Netty, Ktor and BouncyCastle load classes reflectively and reference optional JVM-only classes.
-keep class io.netty.** { *; }
-keep class io.ktor.** { *; }
-keep class org.bouncycastle.** { *; }
-keep class app.andmac.proto.** { *; }
-keepattributes Signature,InnerClasses,EnclosingMethod,*Annotation*
-dontwarn **

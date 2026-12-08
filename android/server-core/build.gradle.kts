plugins {
    id("org.jetbrains.kotlin.jvm")
    id("com.squareup.wire")
}

kotlin { jvmToolchain(17) }

wire {
    sourcePath { srcDir("../../proto") }
    kotlin {}
}

val ktor = "3.0.3"

dependencies {
    api("com.squareup.wire:wire-runtime:5.2.1")
    api("io.ktor:ktor-server-core:$ktor")
    api("io.ktor:ktor-server-netty:$ktor")
    implementation("io.ktor:ktor-server-partial-content:$ktor")
    implementation("io.ktor:ktor-server-auto-head-response:$ktor")
    implementation("org.bouncycastle:bcpkix-jdk18on:1.79")
    implementation("org.slf4j:slf4j-nop:2.0.16")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-core:1.9.0")
    // JVM tests use the desktop build.
    testImplementation(kotlin("test"))
    testImplementation("io.ktor:ktor-client-java:$ktor")
    testImplementation("io.ktor:ktor-client-core:$ktor")
}

tasks.test { useJUnitPlatform(); systemProperty("junit.jupiter.execution.timeout.default", "60s") }

tasks.register<JavaExec>("runDevServer") {
    group = "application"
    description = "Desktop dev server for Mac client smoke tests"
    classpath = sourceSets["test"].runtimeClasspath
    mainClass.set("app.machand.server.DevMainKt")
}

package app.andmac.server

import app.andmac.proto.DeviceInfo
import app.andmac.proto.Volume
import java.io.File

/** Desktop dev server: `./gradlew :server-core:runDevServer --args="<root> [port] [token]"`. */
fun main(args: Array<String>) {
    val root = File(args.getOrElse(0) { System.getProperty("user.home") })
    val port = args.getOrNull(1)?.toInt() ?: 0
    val token = args.getOrElse(2) { "devtoken" }
    val identity = TlsIdentity.loadOrCreate(File(System.getProperty("java.io.tmpdir"), "andmac-dev.p12"))
    val source = FsFileSource(listOf(root))
    val cache = ThumbDiskCache(File(System.getProperty("java.io.tmpdir"), "andmac-dev-thumbs"))
    val server = AndMacServer(
        ServerConfig(identity, port, token), source, ThumbService(source, JvmThumbGenerator(), cache),
        object : DeviceProvider {
            override fun info() = DeviceInfo(device_id = "dev", name = "JVM dev server", model = "jvm")
            override fun volumes() = listOf(Volume(id = "dev", label = "root", root_path = root.path))
        },
    )
    server.start()
    println("READY port=${server.boundPort} fingerprint=${identity.fingerprintHex} token=$token root=${root.path}")
    Thread.currentThread().join()
}

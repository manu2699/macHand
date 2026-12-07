package app.andmac.server

import app.andmac.proto.DeviceInfo
import app.andmac.proto.Volume
import java.io.File

/** Desktop dev server: `./gradlew :server-core:runDevServer --args="<root> [port]"`. Prints a pairing payload. */
fun main(args: Array<String>) {
    val root = File(args.getOrElse(0) { System.getProperty("user.home") })
    val port = args.getOrNull(1)?.toInt() ?: 0
    val tmp = System.getProperty("java.io.tmpdir")
    val identity = TlsIdentity.loadOrCreate(File(tmp, "andmac-dev.p12"))
    val pairing = PairingManager(FilePeerStore(File(tmp, "andmac-dev-peers")))
    val source = FsFileSource(listOf(root))
    val cache = ThumbDiskCache(File(tmp, "andmac-dev-thumbs"))
    val server = AndMacServer(
        ServerConfig(identity, port, pairing), source, ThumbService(source, JvmThumbGenerator(), cache),
        object : DeviceProvider {
            override fun info() = DeviceInfo(device_id = "dev", name = "JVM dev server", model = "jvm")
            override fun volumes() = listOf(Volume(id = "dev", label = "root", root_path = root.path))
        },
        Trash(listOf(root)),
    )
    server.start()
    val code = pairing.startPairing(ttlMs = 600_000)
    println("READY andmac://pair?v=2&id=dev&fp=${identity.fingerprintHex}&code=$code&addr=127.0.0.1:${server.boundPort}&name=dev")
    Thread.currentThread().join()
}

package app.machand.server

import app.andmac.proto.DeviceInfo
import app.andmac.proto.Volume
import java.io.File

/** Desktop dev server: `./gradlew :server-core:runDevServer --args="<root> [port] [sd-root]"`. Prints a pairing payload. */
fun main(args: Array<String>) {
    val root = File(args.getOrElse(0) { System.getProperty("user.home") })
    val port = args.getOrNull(1)?.toInt() ?: 0
    val sd = args.getOrNull(2)?.let(::File)
    val roots = listOfNotNull(root, sd)
    val tmp = System.getProperty("java.io.tmpdir")
    val identity = TlsIdentity.loadOrCreate(File(tmp, "andmac-dev.p12"))
    val pairing = PairingManager(FilePeerStore(File(tmp, "andmac-dev-peers")))
    val trash = Trash(roots)
    val source = FsFileSource(roots, trashed = trash::hides)
    val cache = ThumbDiskCache(File(tmp, "andmac-dev-thumbs"))
    val server = AndMacServer(
        ServerConfig(identity, port, pairing), source, lazyOf(ThumbService(source, JvmThumbGenerator(), cache)),
        object : DeviceProvider {
            override fun info() = DeviceInfo(device_id = "dev", name = "Pixel 8", model = "jvm", battery_percent = 82)
            override fun volumes() = roots.map {
                Volume(
                    id = if (it == root) "external_primary" else "sdcard", label = if (it == root) "Internal storage" else "SD card",
                    root_path = it.canonicalPath, total_bytes = it.totalSpace, free_bytes = it.usableSpace, removable = it != root,
                )
            }
        },
        trash,
        details = JvmInfoProvider(),
    )
    server.start()
    val code = pairing.startPairing(ttlMs = 600_000)
    println("READY andmac://pair?v=2&id=dev&fp=${identity.fingerprintHex}&code=$code&addr=127.0.0.1:${server.boundPort}&name=dev")
    Thread.currentThread().join()
}

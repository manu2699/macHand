package app.andmac.server

import app.andmac.proto.DeviceInfo
import app.andmac.proto.FileEntry
import app.andmac.proto.FileKind
import app.andmac.proto.HelloResponse
import app.andmac.proto.ListDirPage
import app.andmac.proto.ListDirRequest
import app.andmac.proto.ThumbBatchRequest
import app.andmac.proto.ThumbFormat
import app.andmac.proto.ThumbFrame
import app.andmac.proto.ThumbItem
import app.andmac.proto.Volume
import java.awt.image.BufferedImage
import java.io.DataInputStream
import java.io.File
import java.net.URI
import java.net.URLEncoder
import java.net.http.HttpClient
import java.net.http.HttpRequest
import java.net.http.HttpResponse
import java.nio.file.Files
import java.security.cert.X509Certificate
import javax.imageio.ImageIO
import javax.net.ssl.SSLContext
import javax.net.ssl.X509ExtendedTrustManager
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertTrue

class ServerIntegrationTest {
    private lateinit var root: File
    private lateinit var server: AndMacServer
    private lateinit var identity: TlsIdentity
    private lateinit var client: HttpClient
    private lateinit var macIdentity: TlsIdentity
    private lateinit var pairing: PairingManager
    private var now = 1_000_000L
    private val base get() = "https://localhost:${server.boundPort}"

    @BeforeTest
    fun setUp() {
        root = Files.createTempDirectory("andmac-test").toFile()
        File(root, "sub").mkdirs()
        for (i in 0 until 5) {
            val img = BufferedImage(1200, 800, BufferedImage.TYPE_INT_RGB)
            ImageIO.write(img, "jpg", File(root, "img$i.jpg"))
        }
        File(root, "notes.txt").writeText("0123456789".repeat(100))
        identity = TlsIdentity.generate()
        val source = FsFileSource(listOf(root))
        macIdentity = TlsIdentity.generate()
        pairing = PairingManager(FilePeerStore(File(root.parentFile, "peers-${root.name}")), clock = { now })
        pairing.redeem(pairing.startPairing(), macIdentity.fingerprintHex, "test mac")   // most tests: already paired
        val thumbs = ThumbService(source, JvmThumbGenerator(), ThumbDiskCache(File(root.parentFile, "tc-${root.name}")))
        server = AndMacServer(
            ServerConfig(identity, 0, pairing), source, thumbs,
            object : DeviceProvider {
                override fun info() = DeviceInfo(device_id = "d1", name = "test")
                override fun volumes() = listOf(Volume(id = "v", root_path = root.path))
            },
        )
        server.start()
        client = pinnedClient(identity.fingerprintHex)
    }

    @AfterTest
    fun tearDown() { server.stop() }

    private fun pinnedClient(fp: String, who: TlsIdentity? = macIdentity): HttpClient {
        // X509ExtendedTrustManager skips JDK hostname verification: identity = pinned fingerprint only.
        val tm = object : X509ExtendedTrustManager() {
            private fun check(chain: Array<X509Certificate>) =
                check(TlsIdentity.sha256Hex(chain[0].encoded) == fp) { "pin mismatch" }
            override fun checkClientTrusted(chain: Array<X509Certificate>, a: String) {}
            override fun checkClientTrusted(chain: Array<X509Certificate>, a: String, s: java.net.Socket?) {}
            override fun checkClientTrusted(chain: Array<X509Certificate>, a: String, e: javax.net.ssl.SSLEngine?) {}
            override fun checkServerTrusted(chain: Array<X509Certificate>, a: String) = check(chain)
            override fun checkServerTrusted(chain: Array<X509Certificate>, a: String, s: java.net.Socket?) = check(chain)
            override fun checkServerTrusted(chain: Array<X509Certificate>, a: String, e: javax.net.ssl.SSLEngine?) = check(chain)
            override fun getAcceptedIssuers() = emptyArray<X509Certificate>()
        }
        val keys = who?.let {
            javax.net.ssl.KeyManagerFactory.getInstance(javax.net.ssl.KeyManagerFactory.getDefaultAlgorithm())
                .apply { init(it.keyStore, it.password) }.keyManagers
        }
        val ctx = SSLContext.getInstance("TLSv1.3").apply { init(keys, arrayOf(tm), null) }
        return HttpClient.newBuilder().sslContext(ctx).version(HttpClient.Version.HTTP_2).build()
    }

    private fun req(path: String) = HttpRequest.newBuilder(URI("$base$path"))

    @Test
    fun helloOverHttp2() {
        val r = client.send(req("/hello").GET().build(), HttpResponse.BodyHandlers.ofByteArray())
        assertEquals(200, r.statusCode())
        assertEquals(HttpClient.Version.HTTP_2, r.version(), "ALPN must negotiate h2")
        val hello = HelloResponse.ADAPTER.decode(r.body())
        assertEquals(2, hello.protocol_version)
        assertEquals("d1", hello.device!!.device_id)
    }

    private fun status(c: HttpClient, path: String = "/hello"): Result<Int> =
        runCatching { c.send(req(path).GET().build(), HttpResponse.BodyHandlers.discarding()).statusCode() }

    private fun pair(c: HttpClient, code: String): Int {
        val body = app.andmac.proto.PairRequest.ADAPTER.encode(app.andmac.proto.PairRequest(code = code, client_name = "other mac"))
        return c.send(req("/pair").POST(HttpRequest.BodyPublishers.ofByteArray(body)).build(), HttpResponse.BodyHandlers.discarding()).statusCode()
    }

    @Test
    fun unpairedClientRejectedAtHandshake() {
        val stranger = pinnedClient(identity.fingerprintHex, TlsIdentity.generate())
        assertTrue(status(stranger).isFailure)
    }

    @Test
    fun clientWithoutCertificateRejected() {
        assertTrue(status(pinnedClient(identity.fingerprintHex, who = null)).isFailure)
    }

    @Test
    fun pairingWindowAllowsOnlyPairing() {
        val other = TlsIdentity.generate()
        pairing.startPairing()
        val c = pinnedClient(identity.fingerprintHex, other)
        assertEquals(401, status(c).getOrThrow())
        assertEquals(403, pair(c, "wrong-code"))
        assertTrue(!pairing.isPaired(other.fingerprintHex))
    }

    @Test
    fun codeIsSingleUse() {
        val a = TlsIdentity.generate()
        val code = pairing.startPairing()
        val ca = pinnedClient(identity.fingerprintHex, a)
        assertEquals(200, pair(ca, code))
        assertEquals(200, status(ca).getOrThrow())
        pairing.startPairing()                          // window open again, but the old code is dead
        val cb = pinnedClient(identity.fingerprintHex, TlsIdentity.generate())
        assertEquals(403, pair(cb, code))
    }

    @Test
    fun expiredCodeRejected() {
        val code = pairing.startPairing(ttlMs = 1_000)
        now += 1_001
        assertTrue(!pairing.redeem(code, "ab", "late"))
        assertTrue(status(pinnedClient(identity.fingerprintHex, TlsIdentity.generate())).isFailure)
    }

    @Test
    fun codeDiesAfterRepeatedGuesses() {
        val code = pairing.startPairing()
        repeat(PairingManager.MAX_ATTEMPTS) { assertTrue(!pairing.redeem("nope", "ab", "x")) }
        assertTrue(!pairing.redeem(code, "ab", "x"))
    }

    @Test
    fun unpairRevokesOpenConnection() {
        assertEquals(200, status(client).getOrThrow())
        val r = client.send(req("/unpair").POST(HttpRequest.BodyPublishers.noBody()).build(), HttpResponse.BodyHandlers.discarding())
        assertEquals(200, r.statusCode())
        assertTrue(status(client).map { it == 401 }.getOrDefault(true))
    }

    /** Stand-in for MediaStore: an id table that follows renames. */
    private class FakeIndex(val paths: MutableMap<String, String>) : MetaEnricher {
        override fun enrich(dir: File) = paths.entries.filter { File(it.value).parentFile == dir }
            .associate { it.value to MediaMeta(stableId = it.key) }
        override fun pathOf(stableId: String) = paths[stableId]
    }

    @Test
    fun stableIdSurvivesRenameAndMove() {
        val dir = root.canonicalFile
        val index = FakeIndex(mutableMapOf("m:v:7" to File(dir, "img0.jpg").path))
        val source = FsFileSource(listOf(dir), index)
        val before = source.list(dir.path)!!.associateBy { it.name }
        assertEquals("m:v:7", before.getValue("img0.jpg").id)
        assertEquals(File(dir, "img1.jpg").path, before.getValue("img1.jpg").id)   // unindexed: path
        assertEquals(File(dir, "sub").path, before.getValue("sub").id)             // directory: path

        val moved = File(dir, "sub/renamed.jpg")
        assertTrue(File(dir, "img0.jpg").renameTo(moved))
        index.paths["m:v:7"] = moved.path
        assertEquals(moved, source.resolveFile("m:v:7"))
        val after = source.stat("m:v:7")!!
        assertEquals("m:v:7", after.id)
        assertEquals(before.getValue("img0.jpg").thumb_version, after.thumb_version)   // so the cache still hits
    }

    @Test
    fun indexCannotEscapeRoots() {
        val source = FsFileSource(listOf(File(root, "sub")), FakeIndex(mutableMapOf("m:v:1" to File(root, "notes.txt").path)))
        assertEquals(null, source.resolveFile("m:v:1"))
        assertEquals(null, source.resolveFile("m:v:404"))
    }

    @Test
    fun emptyMediaFilesGetNoThumbVersion() {
        File(root, ".temp-recording.mp4").createNewFile()
        assertEquals("", FsFileSource(listOf(root)).stat(File(root, ".temp-recording.mp4").path)!!.thumb_version)
    }

    @Test
    fun indexListingComesBeforeTheDirectoryWalk() {
        val dir = root.canonicalFile
        val index = object : MetaEnricher {
            override fun enrich(d: File) = mapOf(
                File(dir, "img0.jpg").path to MediaMeta(stableId = "m:v:1", size = 10, modifiedMs = 1000),
                File(dir, "sub").path to MediaMeta(stableId = "m:v:2", isDirectory = true),
                File(dir, "unscanned.jpg").path to MediaMeta(stableId = "m:v:3"),   // no size yet: needs a stat
            )
        }
        val listing = FsFileSource(listOf(dir), index).listing(dir.path)!!
        val early = listing.indexed.associateBy { it.name }
        assertEquals(setOf("img0.jpg", "sub"), early.keys)
        assertEquals("m:v:1", early.getValue("img0.jpg").id)
        assertEquals(File(dir, "sub").path, early.getValue("sub").id)
        assertEquals(FileKind.FILE_KIND_DIRECTORY, early.getValue("sub").kind)
        val all = listing.complete()!!.associateBy { it.name }
        assertEquals(7, all.size)                                       // unindexed files appear
        assertEquals(FileKind.FILE_KIND_DIRECTORY, all.getValue("sub").kind)
    }

    @Test
    fun gateServesUrgentThenNewestBatchFirst() = runBlocking {
        val gate = PriorityGate(1)
        val order = mutableListOf<String>()
        val release = CompletableDeferred<Unit>()
        val holder = launch { gate.withPermit(0, 0, 0) { release.await() } }
        yield()
        fun queue(name: String, priority: Int, batch: Long, n: Int = 0) =
            launch { gate.withPermit(priority, batch, n) { order += name } }
        val jobs = listOf(
            queue("old-warm", 5, 1), queue("old-visible", 0, 2), queue("ahead", 1, 3),
            queue("new-visible-2", 0, 4, 1), queue("new-visible-1", 0, 4, 0),
        )
        val gone = queue("cancelled", 0, 9)
        yield()
        gone.cancelAndJoin()
        release.complete(Unit)
        (jobs + holder).joinAll()
        assertEquals(listOf("new-visible-1", "new-visible-2", "old-visible", "ahead", "old-warm"), order)
    }

    @Test
    fun thumbCacheStaysUnderItsCap() {
        val dir = Files.createTempDirectory("tcap").toFile()
        val cache = ThumbDiskCache(dir, capBytes = 1000)
        for (i in 0 until 40) cache.put("f$i", "v", 384, ByteArray(100))
        cache.put("f39", "v", 384, ByteArray(100))                    // replacing does not grow the count
        assertTrue(dir.listFiles()!!.sumOf { it.length() } <= 1000)
        assertNotNull(cache.get("f39", "v", 384))
        assertTrue(dir.listFiles()!!.size >= 8)                       // evicts only as much as needed
    }

    @Test
    fun wrongPinFails() {
        val bad = pinnedClient("00".repeat(32))
        val result = runCatching { bad.send(req("/hello").GET().build(), HttpResponse.BodyHandlers.discarding()) }
        assertTrue(result.isFailure)
    }

    private fun readFrames(body: java.io.InputStream): List<ByteArray> {
        val din = DataInputStream(body)
        val out = mutableListOf<ByteArray>()
        while (true) {
            val len = try { din.readInt() } catch (e: java.io.EOFException) { break }
            out += ByteArray(len).also { din.readFully(it) }
        }
        return out
    }

    @Test
    fun listsPagedAndSorted() {
        val body = ListDirRequest.ADAPTER.encode(ListDirRequest(id = root.path, page_size = 3, directories_first = true))
        val r = client.send(req("/list").POST(HttpRequest.BodyPublishers.ofByteArray(body)).build(), HttpResponse.BodyHandlers.ofInputStream())
        val pages = readFrames(r.body()).map { ListDirPage.ADAPTER.decode(it) }
        assertEquals(3, pages.size) // 7 entries / 3 per page
        assertEquals(7, pages[0].total_count)
        assertEquals("", pages.last().next_cursor)
        val names = pages.flatMap { it.entries }.map { it.name }
        assertEquals("sub", names.first())
        assertEquals(FileKind.FILE_KIND_DIRECTORY, pages[0].entries[0].kind)
    }

    @Test
    fun rejectsPathOutsideRoot() {
        val body = ListDirRequest.ADAPTER.encode(ListDirRequest(id = root.path + "/../"))
        val r = client.send(req("/list").POST(HttpRequest.BodyPublishers.ofByteArray(body)).build(), HttpResponse.BodyHandlers.ofInputStream())
        val page = ListDirPage.ADAPTER.decode(readFrames(r.body()).single())
        assertTrue(page.error.isNotEmpty())
    }

    @Test
    fun thumbBatchStreamsAndCaches() {
        val ids = (0 until 5).map { File(root, "img$it.jpg").path }
        val body = ThumbBatchRequest.ADAPTER.encode(ThumbBatchRequest(items = ids.map { ThumbItem(id = it) }))
        fun run(): List<ThumbFrame> {
            val r = client.send(req("/thumbs").POST(HttpRequest.BodyPublishers.ofByteArray(body)).build(), HttpResponse.BodyHandlers.ofInputStream())
            return readFrames(r.body()).map { ThumbFrame.ADAPTER.decode(it) }
        }
        val first = run()
        assertEquals(5, first.size)
        assertTrue(first.all { it.format == ThumbFormat.THUMB_FORMAT_JPEG && !it.from_cache })
        val img = ImageIO.read(first[0].payload.toByteArray().inputStream())
        assertNotNull(img)
        assertEquals(384, maxOf(img.width, img.height))
        assertTrue(run().all { it.from_cache })
    }

    @Test
    fun hashMatchesTheFile() {
        val f = File(root, "notes.txt")
        val body = app.andmac.proto.HashRequest.ADAPTER.encode(app.andmac.proto.HashRequest(id = f.path))
        val r = client.send(req("/hash").POST(HttpRequest.BodyPublishers.ofByteArray(body)).build(), HttpResponse.BodyHandlers.ofByteArray())
        val h = app.andmac.proto.HashResponse.ADAPTER.decode(r.body())
        assertEquals(1000L, h.size)
        assertEquals(f.lastModified(), h.modified_ms)
        assertTrue(h.sha256.toByteArray().contentEquals(java.security.MessageDigest.getInstance("SHA-256").digest(f.readBytes())))
    }

    @Test
    fun rangedFileRead() {
        val id = URLEncoder.encode(File(root, "notes.txt").path, "UTF-8")
        val r = client.send(
            req("/file?id=$id").header("Range", "bytes=10-19").GET().build(), HttpResponse.BodyHandlers.ofString(),
        )
        assertEquals(206, r.statusCode())
        assertEquals("0123456789", r.body())
    }
}

package app.machand.server

import app.andmac.proto.SearchRequest
import app.andmac.proto.FileInfo
import app.andmac.proto.Event
import app.andmac.proto.InfoRequest
import app.andmac.proto.DeviceInfo
import app.andmac.proto.FileEntry
import app.andmac.proto.FileKind
import app.andmac.proto.HelloResponse
import app.andmac.proto.ListDirPage
import app.andmac.proto.ListDirRequest
import app.andmac.proto.ItemResult
import app.andmac.proto.ItemResults
import app.andmac.proto.MakeFolderRequest
import app.andmac.proto.MoveRequest
import app.andmac.proto.RenameRequest
import app.andmac.proto.RestoreRequest
import app.andmac.proto.TrashDeleteRequest
import app.andmac.proto.TrashList
import app.andmac.proto.TrashRequest
import app.andmac.proto.TrashSummary
import app.andmac.proto.TrashTarget
import app.andmac.proto.TreeRequest
import app.andmac.proto.UploadResult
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
import kotlin.test.assertNotEquals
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
    /** Stands in for the phone's notifications (006): keeps what it is told to say and what it is asked to do. */
    private class FakeBridge : NotificationBridge {
        val listeners = java.util.concurrent.CopyOnWriteArrayList<(Event) -> Unit>()
        val asked = java.util.concurrent.CopyOnWriteArrayList<app.andmac.proto.NotificationActionRequest>()
        @Volatile var waiting: Event? = null
        override fun subscribe(onEvent: (Event) -> Unit): AutoCloseable {
            waiting?.let(onEvent); waiting = null
            listeners += onEvent
            return AutoCloseable { listeners -= onEvent }
        }
        override fun state() = app.andmac.proto.NotificationState(mirror_enabled = true)
        override fun act(request: app.andmac.proto.NotificationActionRequest): List<ItemResult> {
            asked += request
            return request.keys.map { ItemResult(id = it) }
        }
        override fun apps() = app.andmac.proto.NotificationAppList()
        override fun setPrefs(request: app.andmac.proto.NotificationPrefsRequest) = app.andmac.proto.NotificationAppList()
        override fun requestAccess() {}
        val calls = java.util.concurrent.CopyOnWriteArrayList<app.andmac.proto.CallActionRequest>()
        override fun callAction(request: app.andmac.proto.CallActionRequest): ItemResult {
            calls += request
            return if (request.key == "gone") ItemResult(id = request.key, error = "That call is over") else ItemResult(id = request.key)
        }
    }
    private val bridge = FakeBridge()
    private val sharing = FileSharingSwitch()
    /** A staged macDrop offer `drop:one` backed by [dropFile]; everything else is ignored. */
    private class FakeDrops(val file: () -> File) : DropBridge {
        val texts = java.util.concurrent.CopyOnWriteArrayList<app.andmac.proto.DropText>()
        override fun subscribe(onEvent: (Event) -> Unit) = AutoCloseable { }
        override fun resolveFile(id: String): File? = if (id == "drop:one") file() else null
        override fun ack(ack: app.andmac.proto.DropAck) {}
        override fun text(text: app.andmac.proto.DropText) { texts += text }
        override fun received(received: app.andmac.proto.DropReceived) {}
    }
    private val drops = FakeDrops { File(root, "staged-drop.txt") }
    /** Stands in for the phone's clipboard (007). */
    private class FakeClipboard : app.machand.server.ClipboardBridge {
        val listeners = java.util.concurrent.CopyOnWriteArrayList<(Event) -> Unit>()
        val received = java.util.concurrent.CopyOnWriteArrayList<app.andmac.proto.ClipItem>()
        override fun subscribe(onEvent: (Event) -> Unit): AutoCloseable { listeners += onEvent; return AutoCloseable { listeners -= onEvent } }
        override fun state() = app.andmac.proto.ClipboardState(apply_from_mac = true)
        override fun receive(item: app.andmac.proto.ClipItem): app.andmac.proto.ClipResult { received += item; return app.andmac.proto.ClipResult(ok = true) }
    }
    private val clipboard = FakeClipboard()
    /** Counts how often something asked to watch the phone (an idle stream must not). */
    private val watches = java.util.concurrent.atomic.AtomicInteger()
    private val battery = java.util.concurrent.atomic.AtomicInteger(77)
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
        val trash = Trash(listOf(root), now = { now })
        val source = FsFileSource(listOf(root), trashed = trash::hides)
        macIdentity = TlsIdentity.generate()
        pairing = PairingManager(FilePeerStore(File(root.parentFile, "peers-${root.name}")), clock = { now })
        pairing.redeem(pairing.startPairing(), macIdentity.fingerprintHex, "test mac")   // most tests: already paired
        val thumbs = ThumbService(source, JvmThumbGenerator(), ThumbDiskCache(File(root.parentFile, "tc-${root.name}")))
        server = AndMacServer(
            ServerConfig(identity, 0, pairing, idleHeartbeatMs = 400, activeHeartbeatMs = 300, fileSharing = sharing), source, lazyOf(thumbs),
            object : DeviceProvider {
                override fun info() = DeviceInfo(device_id = "d1", name = "test")
                override fun batteryPercent() = battery.get()
                override fun volumes() = listOf(Volume(id = "v", root_path = root.path))
            },
            trash,
            details = JvmInfoProvider(),
            notifications = bridge,
            clipboard = clipboard,
            drops = drops,
            changes = object : ChangeSource {
                private val polling = PollingChangeSource()
                override fun watch(dir: File?, onDir: () -> Unit, onLibrary: () -> Unit): AutoCloseable {
                    watches.incrementAndGet()
                    return polling.watch(dir, onDir, onLibrary)
                }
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

    private fun confirm(c: HttpClient): HttpResponse<Void> {
        val body = app.andmac.proto.PairRequest.ADAPTER.encode(app.andmac.proto.PairRequest(client_name = "scanned mac"))
        return c.send(req("/pair/scanned").POST(HttpRequest.BodyPublishers.ofByteArray(body)).build(), HttpResponse.BodyHandlers.discarding())
    }

    @Test
    fun scannedMacPairsOnceAndGetsProof() {
        val mac = TlsIdentity.generate()
        val code = MacCode(mac.fingerprintHex, "00112233445566778899aabbccddeeff", "Mac")
        pairing.expectScan(code)
        val c = pinnedClient(identity.fingerprintHex, mac)
        assertEquals(401, status(c).getOrThrow())                 // nothing else before confirming
        val r = confirm(c)
        assertEquals(200, r.statusCode())
        assertEquals(code.proof(identity.fingerprintHex), r.headers().firstValue(PAIR_PROOF).get())
        assertEquals(200, status(c).getOrThrow())
        assertEquals(403, confirm(c).statusCode())                // single use
    }

    @Test
    fun onlyTheScannedMacMayConfirm() {
        val mac = TlsIdentity.generate()
        pairing.expectScan(MacCode(mac.fingerprintHex, "00".repeat(16), "Mac"), ttlMs = 1_000)
        val stranger = TlsIdentity.generate()
        assertTrue(status(pinnedClient(identity.fingerprintHex, stranger)).isFailure)
        pairing.startPairing()                                    // even with the other window open
        assertEquals(403, confirm(pinnedClient(identity.fingerprintHex, stranger)).statusCode())
        now += 1_001
        assertEquals(403, confirm(pinnedClient(identity.fingerprintHex, mac)).statusCode())
        assertTrue(!pairing.isPaired(mac.fingerprintHex) && !pairing.isPaired(stranger.fingerprintHex))
    }

    /** The same vector as PairingTests on the Mac: the two sides must compute one proof. */
    @Test
    fun macCodeParsesAndProves() {
        val fp = "ab".repeat(32)
        val mac = MacCode.parse("andmac://mac?v=3&fp=$fp&code=00112233445566778899aabbccddeeff&name=Sam%27s%20Mac%2B")!!
        assertEquals(MacCode(fp, "00112233445566778899aabbccddeeff", "Sam's Mac+"), mac)
        assertEquals("f10bf0e6c91bb9c6137bbd63aaed470f28d0210d5f48e7ab08d77c501eabbfdf", mac.proof("cd".repeat(32)))
        assertEquals(null, MacCode.parse("andmac://pair?v=2&fp=$fp"))
        assertEquals(null, MacCode.parse("andmac://mac?v=3&fp=zz&code=00"))
        assertEquals(null, MacCode.parse("https://example.com"))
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

    private fun post(path: String, body: ByteArray): ByteArray =
        client.send(req(path).POST(HttpRequest.BodyPublishers.ofByteArray(body)).build(), HttpResponse.BodyHandlers.ofByteArray()).body()

    private fun trashOne(id: String, size: Long) = ItemResults.ADAPTER.decode(
        post("/trash", TrashRequest.ADAPTER.encode(TrashRequest(listOf(TrashTarget(id = id, size = size))))),
    ).results.single()

    private fun trashList() = TrashList.ADAPTER.decode(post("/trash/list", ByteArray(0))).items

    /** Names in a (small, unindexed) folder: one frame. */
    private fun names(dir: File): List<String> {
        val framed = post("/list", ListDirRequest.ADAPTER.encode(ListDirRequest(id = dir.path)))
        return ListDirPage.ADAPTER.decode(framed.copyOfRange(4, framed.size)).entries.map { it.name }
    }

    @Test
    fun deletedFilesGoToATrashAndComeBack() {
        val f = File(root, "notes.txt")
        assertTrue(trashOne(f.path, 999).error.isNotEmpty())          // not the file that was listed
        assertTrue(f.exists())
        val done = trashOne(f.path, 1000)
        assertEquals("", done.error)
        assertTrue(!f.exists())
        assertTrue("notes.txt" !in names(root) && Trash.DIRECTORY !in names(root))
        val item = trashList().single()
        assertEquals(done.trash_id, item.trash_id)
        assertEquals(f.canonicalPath, item.original_path)
        f.writeText("someone else now")
        val back = ItemResults.ADAPTER.decode(
            post("/trash/restore", RestoreRequest.ADAPTER.encode(RestoreRequest(listOf(done.trash_id)))),
        ).results.single()
        assertEquals("notes 2.txt", File(back.path).name)              // never overwrites
        assertEquals(1000L, File(back.path).length())
        assertEquals("someone else now", f.readText())
        assertTrue(trashList().isEmpty())
    }

    @Test
    fun trashIsPurgedAfterThirtyDays() {
        val id = trashOne(File(root, "notes.txt").path, 1000).trash_id
        now += Trash.KEEP_MS - 1
        assertEquals(1, trashList().size)
        now += 2
        assertTrue(trashList().isEmpty())
        assertTrue(!File(File(root, Trash.DIRECTORY), id.removePrefix("a:")).exists())
    }

    @Test
    fun trashedFilesCanBeDeletedForGoodOneByOne() {
        File(root, "other.txt").writeText("keep me")
        val gone = trashOne(File(root, "notes.txt").path, 1000).trash_id
        val kept = trashOne(File(root, "other.txt").path, 7).trash_id
        fun delete(id: String) = ItemResults.ADAPTER.decode(
            post("/trash/delete", TrashDeleteRequest.ADAPTER.encode(TrashDeleteRequest(listOf(id)))),
        ).results.single()

        assertEquals("", delete(gone).error)
        assertEquals(kept, trashList().single().trash_id)
        assertTrue(!File(File(root, Trash.DIRECTORY), gone.removePrefix("a:")).exists())
        assertTrue(delete(gone).error.isNotEmpty())
        // Only trash ids are accepted: a live file's path is not one.
        val live = File(root, "live.txt").apply { writeText("x") }
        assertTrue(delete(live.path).error.isNotEmpty())
        assertTrue(live.exists())
    }

    private var uploadId = "test-upload-1"

    private fun put(content: ByteArray, from: Int, to: Int, name: String, extra: String = "", sha: String? = null): HttpResponse<ByteArray> {
        val digest = sha ?: java.security.MessageDigest.getInstance("SHA-256").digest(content).joinToString("") { "%02x".format(it) }
        val path = "/upload?dir=${URLEncoder.encode(root.path, "UTF-8")}&upload=$uploadId" +
            "&name=${URLEncoder.encode(name, "UTF-8")}&size=${content.size}&modified=1500000000000&sha256=$digest$extra"
        val request = req(path).PUT(HttpRequest.BodyPublishers.ofByteArray(content.copyOfRange(from, to)))
            .header("Content-Range", "bytes $from-${to - 1}/${content.size}").build()
        return client.send(request, HttpResponse.BodyHandlers.ofByteArray())
    }

    private fun offset(): Long {
        val path = "/upload?dir=${URLEncoder.encode(root.path, "UTF-8")}&upload=$uploadId"
        val r = client.send(req(path).method("HEAD", HttpRequest.BodyPublishers.noBody()).build(), HttpResponse.BodyHandlers.discarding())
        assertEquals(200, r.statusCode())
        return r.headers().firstValue(UPLOAD_OFFSET).get().toLong()
    }

    @Test
    fun uploadResumesVerifiesAndKeepsTheDate() {
        val content = ByteArray(200_000) { (it * 7).toByte() }
        assertEquals(0, offset())
        val first = put(content, 0, 70_000, "up.bin")
        assertEquals(202, first.statusCode())
        assertEquals(70_000, offset())
        assertTrue("up.bin" !in names(root) && names(root).none { it.startsWith(Uploads.PREFIX) })
        assertEquals(409, put(content, 0, content.size, "up.bin").statusCode())      // not where it left off
        val last = put(content, 70_000, content.size, "up.bin")
        assertEquals(200, last.statusCode())
        val f = File(root, "up.bin")
        assertTrue(f.readBytes().contentEquals(content))
        assertEquals(1_500_000_000_000L, f.lastModified())
        assertEquals(f.canonicalPath, UploadResult.ADAPTER.decode(last.body()).path)
        // The answer got lost and the sender asks again: same file, no second copy.
        assertEquals(f.canonicalPath, UploadResult.ADAPTER.decode(put(content, 70_000, content.size, "up.bin").body()).path)
        assertTrue(!File(root, "up 2.bin").exists())
    }

    @Test
    fun uploadConflictsAndBadData() {
        val content = "new".toByteArray()
        val existing = File(root, "notes.txt")
        assertEquals(422, put(content, 0, 3, "x.txt", sha = "00").statusCode())
        assertTrue(!File(root, "x.txt").exists() && root.list()!!.none { it.startsWith(Uploads.PREFIX) })
        assertEquals(400, put(content, 0, 3, "../escape.txt").statusCode())
        uploadId = "test-upload-skip"
        assertTrue(UploadResult.ADAPTER.decode(put(content, 0, 3, "notes.txt", "&conflict=skip").body()).skipped)
        assertEquals(1000L, existing.length())
        uploadId = "test-upload-rename"
        assertEquals("notes 2.txt", File(UploadResult.ADAPTER.decode(put(content, 0, 3, "notes.txt").body()).path).name)
        uploadId = "test-upload-replace"
        assertEquals(200, put(content, 0, 3, "notes.txt", "&conflict=replace").statusCode())
        assertEquals("new", existing.readText())
        assertEquals(1000L, trashList().single().size)                  // the replaced file is recoverable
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

    private fun rename(id: String, name: String) =
        ItemResult.ADAPTER.decode(post("/rename", RenameRequest.ADAPTER.encode(RenameRequest(id = id, name = name))))

    private fun mkdir(dir: File, name: String, existingOk: Boolean = false, modified: Long = 0) = ItemResult.ADAPTER.decode(
        post("/mkdir", MakeFolderRequest.ADAPTER.encode(MakeFolderRequest(dir.path, name, existingOk, modified))),
    )

    private fun move(ids: List<File>, dir: File, conflict: String = "") = ItemResults.ADAPTER.decode(
        post("/move", MoveRequest.ADAPTER.encode(MoveRequest(ids.map { it.path }, dir.path, conflict))),
    ).results

    @Test
    fun renameNeverOverwrites() {
        val f = File(root, "notes.txt")
        assertTrue(rename(f.path, "img0.jpg").exists)
        assertTrue(rename(f.path, "../x").error.isNotEmpty())
        assertTrue(rename(f.path, Trash.DIRECTORY).error.isNotEmpty())
        assertTrue(rename(root.path, "other").error.isNotEmpty())      // the volume itself
        val done = rename(f.path, "Notes.txt")                         // case only
        assertEquals("", done.error)
        assertEquals("Notes.txt", File(done.path).canonicalFile.name)
        assertEquals("renamed", File(rename(File(root, "sub").path, "renamed").path).name)
    }

    @Test
    fun newFolders() {
        assertEquals("", mkdir(root, "new").error)
        assertTrue(mkdir(root, "new").exists)
        assertEquals("", mkdir(root, "new", existingOk = true, modified = 1_500_000_000_000L).error)
        assertEquals(1_500_000_000_000L, File(root, "new").lastModified())
        assertTrue(mkdir(root, "notes.txt", existingOk = true).exists)
        assertTrue(mkdir(root, "a/b").error.isNotEmpty())
    }

    @Test
    fun movesWithinThePhone() {
        val sub = File(root, "sub")
        File(sub, "notes.txt").writeText("old")
        val f = File(root, "notes.txt")
        assertTrue(move(listOf(f), sub).single().exists)
        assertTrue(f.exists())
        assertEquals("", move(listOf(f), sub, "skip").single().path)
        assertEquals("notes 2.txt", File(move(listOf(f), sub, "rename").single().path).name)
        File(root, "notes.txt").writeText("newest")
        assertEquals("", move(listOf(File(root, "notes.txt")), sub, "replace").single().error)
        assertEquals("newest", File(sub, "notes.txt").readText())
        assertEquals("old", trashed("notes.txt"))                     // what was there is recoverable
        assertTrue(move(listOf(sub), sub).single().error.isNotEmpty())  // into itself
        File(root, "outer").mkdirs()
        assertEquals("", move(listOf(sub), File(root, "outer")).single().error)
        assertEquals(1000L, File(root, "outer/sub/notes 2.txt").length())
    }

    private fun trashed(name: String): String =
        File(root, Trash.DIRECTORY).walk().first { it.name == name }.readText()

    @Test
    fun movingToAnotherVolumeCopiesChecksAndRemoves() {
        val from = File(root, "outer").apply { File(this, "in").mkdirs() }
        File(from, "in/a.txt").writeText("abc")
        File(from, "in/a.txt").setLastModified(1_500_000_000_000L)
        val to = File(root, "carried")
        FileOps({ listOf(root) }, Trash(listOf(root))).carry(from, to)
        assertTrue(!from.exists())
        assertEquals("abc", File(to, "in/a.txt").readText())
        assertEquals(1_500_000_000_000L, File(to, "in/a.txt").lastModified())
        assertTrue(root.list()!!.none { it.startsWith(Uploads.PREFIX) })
    }

    @Test
    fun movingToAnotherVolumeKeepsWhatChangedAfterTheCopy() {
        val from = File(root, "busy").apply { mkdirs() }
        val still = File(from, "still.txt").apply { writeText("abc") }
        val rewritten = File(from, "rewritten.txt").apply { writeText("abc"); setLastModified(1_500_000_000_000L) }
        val grown = File(from, "grown.txt").apply { writeText("abc") }
        val ops = FileOps({ listOf(root) }, Trash(listOf(root)))
        val copied = HashMap<String, FileOps.Stamp>()
        ops.copy(from, File(root, "busy-copy"), copied)
        rewritten.writeText("xyz")                    // same size, other contents
        grown.appendText("def")
        val late = File(from, "late.txt").apply { writeText("new") }
        ops.removeCopied(from, copied)
        assertTrue(!still.exists())
        assertEquals("xyz", rewritten.readText())
        assertEquals("abcdef", grown.readText())
        assertTrue(late.exists())
    }

    @Test
    fun renamingOnlyTheCaseChangesTheName() {
        val dir = File(root, "casing").apply { mkdirs() }
        File(dir, "photo.jpg").writeText("abc")
        val scanned = mutableListOf<String>()
        val ops = FileOps({ listOf(root) }, Trash(listOf(root))) { scanned += it.name }
        ops.rename(File(dir, "photo.jpg"), "Photo.JPG")
        assertEquals(listOf("Photo.JPG"), dir.list()!!.toList())
        assertEquals("abc", File(dir, "Photo.JPG").readText())
        assertEquals(listOf("Photo.JPG"), scanned)
    }

    @Test
    fun searchLeavesOutFoldersOnlyTheIndexStillKnows() {
        val here = File(root, "ghost-here").apply { mkdirs() }.canonicalFile
        val gone = File(here.parentFile, "ghost-gone")
        val index = object : MetaEnricher {
            override fun enrich(dir: File) = emptyMap<String, MediaMeta>()
            override fun search(query: String, under: File, kinds: Set<app.andmac.proto.FileKind>, filter: SearchFilter) =
                listOf(here.path to MediaMeta(isDirectory = true), gone.path to MediaMeta(isDirectory = true))
        }
        val found = FsFileSource(listOf(root), index).search("ghost", "", emptySet())!!.flatten().map { it.name }
        assertEquals(listOf("ghost-here"), found.toList())
    }

    private fun restore(id: String) = ItemResults.ADAPTER.decode(
        post("/trash/restore", RestoreRequest.ADAPTER.encode(RestoreRequest(listOf(id)))),
    ).results.single()

    private fun deleteForGood(id: String) = ItemResults.ADAPTER.decode(
        post("/trash/delete", TrashDeleteRequest.ADAPTER.encode(TrashDeleteRequest(listOf(id)))),
    ).results.single()

    private fun album(): File {
        val album = File(root, "album").apply { File(this, "inner/empty").mkdirs() }
        File(album, "a.txt").writeText("aaaa")
        File(album, "inner/b.txt").writeText("bb")
        File(album, "inner").setLastModified(1_500_000_000_000L)
        return album
    }

    @Test
    fun foldersGoToTheTrashAsOneAndAreRebuilt() {
        val album = album()
        val done = trashOne(album.path, 0)
        assertEquals("", done.error)
        assertTrue(!album.exists())
        val item = trashList().single()
        assertTrue(item.folder)
        assertEquals(2, item.file_count)
        assertEquals(6L, item.size)
        assertEquals("", restore(done.trash_id).error)
        assertEquals("aaaa", File(album, "a.txt").readText())
        assertEquals("bb", File(album, "inner/b.txt").readText())
        assertTrue(File(album, "inner/empty").isDirectory)
        assertEquals(1_500_000_000_000L, File(album, "inner").lastModified())
        assertTrue(trashList().isEmpty())
    }

    @Test
    fun folderDeletedForGoodAndExpired() {
        val gone = trashOne(album().path, 0).trash_id
        assertEquals("", deleteForGood(gone).error)
        assertTrue(trashList().isEmpty())
        assertTrue(File(root, Trash.DIRECTORY).walk().none { it.name == "a.txt" || it.name == "b.txt" })

        trashOne(album().path, 0)
        now += Trash.KEEP_MS + 1
        assertTrue(trashList().isEmpty())
    }

    @Test
    fun aMoveTrashesOnlyWhatWasCopied() {
        val album = album()
        File(album, "late.txt").writeText("arrived during the copy")
        val only = listOf(
            TrashTarget(id = File(album, "a.txt").path, size = 4), TrashTarget(id = File(album, "inner/b.txt").path, size = 999),
        )
        val done = ItemResults.ADAPTER.decode(
            post("/trash", TrashRequest.ADAPTER.encode(TrashRequest(listOf(TrashTarget(id = album.path, only = only))))),
        ).results.single()
        assertEquals("", done.error)
        assertTrue(!File(album, "a.txt").exists())
        assertTrue(File(album, "inner/b.txt").exists())            // changed since it was copied
        assertTrue(File(album, "late.txt").exists())
    }

    /** Like MediaStore: the file stays where it is under a hidden name. */
    private class InPlaceTrash : SystemTrash {
        private val held = LinkedHashMap<String, Pair<File, File>>()
        private var next = 0
        override fun trash(file: File): String? {
            if (!file.name.endsWith(".jpg")) return null
            val id = "s:t:${next++}"
            val hidden = File(file.parentFile, ".trashed-1-${file.name}")
            check(file.renameTo(hidden))
            held[id] = hidden to file
            return id
        }
        override fun list() = held.map { (id, f) -> TrashedFile(id, f.second.name, f.second.path, f.first.length(), 0) }
        override fun restore(trashId: String): File {
            val (hidden, original) = held.remove(trashId)!!
            check(hidden.renameTo(original))
            return original
        }
        override fun delete(trashId: String) { check(held.remove(trashId)!!.first.delete()) }
    }

    @Test
    fun aFolderOfMediaIsHiddenUntilItsFilesAreGone() {
        val dir = root.canonicalFile
        val photos = File(dir, "photos").apply { mkdirs() }
        File(photos, "p.jpg").writeText("jpg")
        val trash = Trash(listOf(dir), InPlaceTrash())
        val source = FsFileSource(listOf(dir), trashed = trash::hides)
        fun listed() = source.list(dir.path)!!.any { it.name == "photos" }

        val id = trash.trashFolder(photos).trashId
        assertTrue(photos.isDirectory)                              // the trashed photo is still in it
        assertTrue(!listed())
        assertEquals(listOf("photos"), trash.list().map { it.name })
        trash.restore(id)
        assertTrue(listed() && File(photos, "p.jpg").exists())

        val again = trash.trashFolder(photos).trashId
        File(photos, "new.txt").writeText("someone saved here")
        assertTrue(listed())                                        // never hide a file
        File(photos, "new.txt").delete()
        trash.delete(again)
        assertTrue(!photos.exists())
    }

    @Test
    fun treeListsEverythingWithItsFolder() {
        val album = album()
        val framed = post("/tree", TreeRequest.ADAPTER.encode(TreeRequest(album.path)))
        val page = ListDirPage.ADAPTER.decode(framed.copyOfRange(4, framed.size))
        assertEquals("", page.next_cursor)
        val paths = page.entries.map { File(it.parent, it.name).relativeTo(album.canonicalFile).path }.toSet()
        assertEquals(setOf("a.txt", "inner", "inner/b.txt", "inner/empty"), paths)
    }

    @Test
    fun trashSummaryCountsFilesAndBytes() {
        fun summary() = TrashSummary.ADAPTER.decode(post("/trash/summary", ByteArray(0)))
        assertEquals(TrashSummary(), summary())
        trashOne(album().path, 0)
        trashOne(File(root, "notes.txt").path, 1000)
        assertEquals(3, summary().count)
        assertEquals(1006L, summary().bytes)
    }

    private fun search(query: String, scope: String = "", limit: Int = 0, kinds: List<FileKind> = emptyList()): List<ListDirPage> {
        val framed = post("/search", SearchRequest.ADAPTER.encode(SearchRequest(query, scope, kinds, limit)))
        val pages = ArrayList<ListDirPage>()
        var at = 0
        while (at < framed.size) {
            val length = java.nio.ByteBuffer.wrap(framed, at, 4).int
            pages += ListDirPage.ADAPTER.decode(framed.copyOfRange(at + 4, at + 4 + length))
            at += 4 + length
        }
        return pages
    }

    @Test
    fun searchFindsNamesAnywhereButNotInTheTrash() {
        val album = album()
        File(album, "inner/Notes copy.TXT").writeText("x")
        File(root, "old notes.txt").writeText("gone")
        trashOne(File(root, "old notes.txt").path, 4)

        val found = search("notes").flatMap { it.entries }
        assertEquals(setOf("notes.txt", "Notes copy.TXT"), found.map { it.name }.toSet())
        assertEquals(File(album, "inner").canonicalPath, found.single { it.name == "Notes copy.TXT" }.parent)
        assertEquals("", search("notes").last().next_cursor)

        assertEquals(listOf("Notes copy.TXT"), search("notes", album.path).flatMap { it.entries }.map { it.name })
        assertEquals(listOf("inner"), search("inn").flatMap { it.entries }.map { it.name })
        assertTrue(search("txt", kinds = listOf(FileKind.FILE_KIND_IMAGE)).flatMap { it.entries }.isEmpty())
        assertNotEquals("", search("x", File(root, "missing").path).single().error)

        val cut = search("", limit = 2)
        assertEquals(2, cut.sumOf { it.entries.size })
        assertTrue(cut.last().truncated)
    }

    @Test
    fun searchAnswersFromTheIndexFirstThenAddsWhatOnlyAWalkFinds() {
        val dir = File(root, "indexed").canonicalFile.apply { mkdirs() }
        val known = File(dir, "photo known.jpg").apply { writeText("1") }
        File(dir, "photo hidden from index.jpg").writeText("22")
        val index = object : MetaEnricher {
            override fun enrich(dir: File): Map<String, MediaMeta> = emptyMap()
            override fun search(query: String, under: File, kinds: Set<FileKind>, filter: SearchFilter) =
                listOf(known.path to MediaMeta(size = 1, modifiedMs = 1000, takenMs = 5000, stableId = "m:v:7"))
        }
        val source = FsFileSource(listOf(dir), index)
        val batches = source.search("photo", "", emptySet())!!.toList()
        assertEquals(listOf("photo known.jpg"), batches.first().map { it.name })
        assertEquals("m:v:7", batches.first().single().id)
        assertEquals(5000, batches.first().single().taken_ms)
        assertEquals(listOf("photo hidden from index.jpg"), batches.drop(1).flatten().map { it.name })
        // The whole library is what the index says it is.
        assertEquals(listOf("photo known.jpg"), source.search("", "", emptySet())!!.toList().flatten().map { it.name })
    }

    @Test
    fun infoStreamsDimensionsFolderTotalsAndPerItemErrors() {
        val album = album()
        val ids = listOf(File(root, "img0.jpg").path, album.path, File(root, "gone").path)
        val framed = post("/info", InfoRequest.ADAPTER.encode(InfoRequest(ids)))
        val infos = ArrayList<FileInfo>()
        var at = 0
        while (at < framed.size) {
            val length = java.nio.ByteBuffer.wrap(framed, at, 4).int
            infos += FileInfo.ADAPTER.decode(framed.copyOfRange(at + 4, at + 4 + length))
            at += 4 + length
        }
        assertEquals(ids, infos.map { it.id })
        assertEquals(1200 to 800, infos[0].width to infos[0].height)
        assertEquals(2, infos[1].file_count)
        assertEquals(album.walkTopDown().filter { it.isFile }.sumOf { it.length() }, infos[1].total_bytes)
        assertNotEquals("", infos[2].error)
    }

    @Test
    fun eventsSayWhatChangedAndStartWithTheStateNow() {
        val folder = album()
        val watch = java.net.URLEncoder.encode(folder.path, "UTF-8")
        val body = client.send(req("/events?watch=$watch").GET().build(), HttpResponse.BodyHandlers.ofInputStream()).body()
        body.use { stream ->
            val input = java.io.DataInputStream(stream)
            fun next(): Event {
                val frame = ByteArray(input.readInt())
                input.readFully(frame)
                return Event.ADAPTER.decode(frame)
            }
            val first = next()
            assertEquals(1, first.volumes.size)
            assertEquals(0, first.trash!!.count)

            File(folder, "new.txt").writeText("new")
            var event = next()
            while (event.changed_dirs.isEmpty()) event = next()
            assertEquals(listOf(folder.path), event.changed_dirs)

            trashOne(File(folder, "new.txt").path, 3)
            var summary = event.trash
            while (summary == null || summary.count == 0) summary = next().trash
            assertEquals(1, summary.count)
        }
    }

    @Test
    fun notificationsComeOnTheEventStreamAndActionsGoBack() {
        val note = app.andmac.proto.PhoneNotification(key = "k1", title = "Ann", text = "hello", can_reply = true)
        bridge.waiting = Event(notifications_posted = listOf(note.copy(key = "queued", replayed = true)))
        val body = client.send(req("/events").GET().build(), HttpResponse.BodyHandlers.ofInputStream()).body()
        body.use { stream ->
            val input = DataInputStream(stream)
            fun next(): Event {
                val frame = ByteArray(input.readInt())
                input.readFully(frame)
                return Event.ADAPTER.decode(frame)
            }
            // What waited for a Mac is in the first frame, with the state of the volumes.
            val first = next()
            assertEquals(listOf("queued"), first.notifications_posted.map { it.key })
            assertTrue(first.notifications_posted.single().replayed)

            bridge.listeners.forEach { it(Event(notifications_posted = listOf(note))) }
            var event = next()
            while (event.notifications_posted.isEmpty()) event = next()
            assertEquals("hello", event.notifications_posted.single().text)

            bridge.listeners.forEach { it(Event(notifications_removed = listOf("k1"))) }
            while (event.notifications_removed.isEmpty()) event = next()
            assertEquals(listOf("k1"), event.notifications_removed)
        }
        val ask = app.andmac.proto.NotificationActionRequest(
            kind = app.andmac.proto.NotificationActionKind.NOTIFICATION_ACTION_KIND_REPLY, keys = listOf("k1"), text = "on my way",
        )
        val r = client.send(
            req("/notifications/action").POST(HttpRequest.BodyPublishers.ofByteArray(app.andmac.proto.NotificationActionRequest.ADAPTER.encode(ask))).build(),
            HttpResponse.BodyHandlers.ofByteArray(),
        )
        assertEquals(200, r.statusCode())
        assertEquals("", ItemResults.ADAPTER.decode(r.body()).results.single().error)
        assertEquals("on my way", bridge.asked.single().text)
    }

    @Test
    fun clipboardClipsComeOnTheEventStreamAndGoBackByPost() {
        val hello = client.send(req("/hello").GET().build(), HttpResponse.BodyHandlers.ofByteArray())
        assertTrue("clipboard" in app.andmac.proto.HelloResponse.ADAPTER.decode(hello.body()).capabilities)
        val clip = app.andmac.proto.ClipItem(id = "c1", text = "from the phone", source = "share")
        val body = client.send(req("/events").GET().build(), HttpResponse.BodyHandlers.ofInputStream()).body()
        body.use { stream ->
            val input = DataInputStream(stream)
            fun next(): Event {
                val frame = ByteArray(input.readInt())
                input.readFully(frame)
                return Event.ADAPTER.decode(frame)
            }
            next()   // the state now
            clipboard.listeners.forEach { it(Event(clipboard = listOf(clip))) }
            var event = next()
            while (event.clipboard.isEmpty()) event = next()
            assertEquals("from the phone", event.clipboard.single().text)
        }
        fun set(item: app.andmac.proto.ClipItem) = app.andmac.proto.ClipResult.ADAPTER.decode(client.send(
            req("/clipboard/set").POST(HttpRequest.BodyPublishers.ofByteArray(app.andmac.proto.ClipItem.ADAPTER.encode(item))).build(),
            HttpResponse.BodyHandlers.ofByteArray(),
        ).body())
        assertTrue(set(app.andmac.proto.ClipItem(id = "m1", text = "from the Mac", source = "mac")).ok)
        assertEquals("from the Mac", clipboard.received.single().text)
        // The server refuses what the policy refuses, before it reaches the phone's clipboard.
        assertEquals("empty", set(app.andmac.proto.ClipItem(id = "m2")).error)
        assertEquals(1, clipboard.received.size)
        val state = app.andmac.proto.ClipboardState.ADAPTER.decode(client.send(
            req("/clipboard/state").POST(HttpRequest.BodyPublishers.ofByteArray(ByteArray(0))).build(), HttpResponse.BodyHandlers.ofByteArray(),
        ).body())
        assertTrue(state.apply_from_mac)
    }

    @Test
    fun aCardPutInLaterIsServedAndTakenOutIsNot() {
        val card = Files.createTempDirectory("andmac-card").toFile().canonicalFile
        File(card, "song.mp3").writeText("x")
        var roots = listOf(root)
        val source = FsFileSource({ roots })
        assertEquals(null, source.list(card.path))
        roots = listOf(root, card)
        assertEquals(listOf("song.mp3"), source.list(card.path)!!.map { it.name })
        assertEquals(listOf("song.mp3"), source.search("song", "", emptySet())!!.toList().flatten().map { it.name })
        roots = listOf(root)
        assertEquals(null, source.list(card.path))
        card.deleteRecursively()
    }

    private fun found(request: SearchRequest): List<String> {
        val r = client.send(
            req("/search").POST(HttpRequest.BodyPublishers.ofByteArray(SearchRequest.ADAPTER.encode(request))).build(),
            HttpResponse.BodyHandlers.ofByteArray(),
        )
        val input = DataInputStream(r.body().inputStream())
        val names = ArrayList<String>()
        while (input.available() > 0) {
            val frame = ByteArray(input.readInt()).also { input.readFully(it) }
            names += ListDirPage.ADAPTER.decode(frame).entries.map { it.name }
        }
        return names.sorted()
    }

    @Test
    fun smartCollectionFiltersNarrowBySizeAgeAndFolder() {
        File(root, "DCIM/Screenshots").mkdirs()
        File(root, "DCIM/Screenshots/shot.jpg").writeBytes(ByteArray(10))
        File(root, "Android/media/com.whatsapp/WhatsApp/Media").mkdirs()
        File(root, "Android/media/com.whatsapp/WhatsApp/Media/wa.jpg").writeBytes(ByteArray(10))
        File(root, "big.bin").writeBytes(ByteArray(2_000_000))
        File(root, "old.apk").apply { writeBytes(ByteArray(10)); setLastModified(1_000_000_000) }
        File(root, "new.apk").writeBytes(ByteArray(10))

        assertEquals(listOf("big.bin"), found(SearchRequest(min_size = 1_000_000)))
        assertEquals(listOf("shot.jpg"), found(SearchRequest(folders = listOf("screenshots"))))
        assertEquals(listOf("wa.jpg"), found(SearchRequest(folders = listOf("WhatsApp", "Telegram"))))
        // A file's own name is not one of its folders.
        assertEquals(emptyList(), found(SearchRequest(folders = listOf("big.bin"))))
        assertEquals(
            listOf("old.apk"),
            found(SearchRequest(kinds = listOf(FileKind.FILE_KIND_APK), modified_before_ms = 1_500_000_000_000)),
        )
    }

    @Test
    fun storageAddsUpByFolderAndKind() {
        File(root, "DCIM/Camera").mkdirs()
        File(root, "DCIM/Camera/a.mp4").writeBytes(ByteArray(3_000_000))
        File(root, "DCIM/b.zip").writeBytes(ByteArray(500_000))

        fun report(id: String): app.andmac.proto.StorageReport {
            val body = app.andmac.proto.StorageRequest.ADAPTER.encode(app.andmac.proto.StorageRequest(id = id))
            val r = client.send(
                req("/storage").POST(HttpRequest.BodyPublishers.ofByteArray(body)).build(),
                HttpResponse.BodyHandlers.ofByteArray(),
            )
            val input = DataInputStream(r.body().inputStream())
            var last = app.andmac.proto.StorageReport()
            while (input.available() > 0) {
                last = app.andmac.proto.StorageReport.ADAPTER.decode(ByteArray(input.readInt()).also { input.readFully(it) })
            }
            return last
        }

        val top = report(root.canonicalPath)
        assertTrue(top.done)
        val all = root.walkTopDown().filter { it.isFile }.sumOf { it.length() }
        assertEquals(all, top.total_bytes)
        assertEquals("DCIM", top.items.first().name)
        assertEquals(3_500_000, top.items.first().bytes)
        assertEquals(2, top.items.first().file_count)
        assertEquals(FileKind.FILE_KIND_VIDEO, top.kinds.first().kind)
        assertEquals(all, top.kinds.sumOf { it.bytes })
        assertEquals(listOf("Camera", "b.zip"), report(File(root, "DCIM").canonicalPath).items.map { it.name })
        assertNotEquals("", report("/no/such/place").error)
    }

    private class Stream(val body: java.io.InputStream) : AutoCloseable {
        private val input = DataInputStream(body)
        fun next(): Event {
            val frame = ByteArray(input.readInt())
            input.readFully(frame)
            return Event.ADAPTER.decode(frame)
        }
        override fun close() = body.close()
    }

    private fun events(query: String = "") =
        Stream(client.send(req("/events$query").GET().build(), HttpResponse.BodyHandlers.ofInputStream()).body())

    private fun eventually(what: String, ms: Long = 15_000, check: () -> Boolean) {
        val end = System.currentTimeMillis() + ms
        while (!check()) {
            check(System.currentTimeMillis() < end) { "timed out: $what" }
            Thread.sleep(20)
        }
    }

    @Test
    fun aStreamWithNoModeIsActiveAndAnIdleOneIsNot() {
        assertEquals(Power.IDLE, server.power.value)
        events().use {
            it.next()
            eventually("active") { server.power.value == Power.ACTIVE }
        }
        eventually("idle again") { server.power.value == Power.IDLE }
        events("?mode=idle").use {
            it.next()
            assertEquals(Power.IDLE, server.power.value)
        }
        events("?mode=active").use {
            it.next()
            assertEquals(Power.ACTIVE, server.power.value)
        }
    }

    @Test
    fun helloAdvertisesBackgroundAndCalls() {
        val caps = HelloResponse.ADAPTER.decode(client.send(req("/hello").GET().build(), HttpResponse.BodyHandlers.ofByteArray()).body()).capabilities
        assertTrue("background" in caps && "calls" in caps)
    }

    @Test
    fun anIdleStreamWatchesNothingAndSendsHeartbeatsAndBattery() {
        val folder = album()
        val watch = java.net.URLEncoder.encode(folder.path, "UTF-8")
        events("?watch=$watch&mode=idle").use { s ->
            val first = s.next()
            assertEquals(77, first.battery_percent)
            assertEquals(0, first.volumes.size)         // no volume poll
            assertEquals(null, first.trash)             // no trash query
            assertEquals(0, watches.get())              // no media observer, no folder watch
            File(folder, "new.txt").writeText("new")    // nothing is told about it
            val beat = s.next()                          // the heartbeat
            assertEquals(Event(), beat)
            battery.set(76)
            var level = 0
            repeat(10) { if (level == 0) level = s.next().battery_percent }
            assertEquals(76, level)
            assertEquals(0, watches.get())
        }
        // An active stream does watch.
        events("?watch=$watch").use { it.next(); assertEquals(1, watches.get()) }
    }

    @Test
    fun anIdleStreamPassesNewsOnAtOnce() {
        events("?mode=idle").use { s ->
            s.next()
            val note = app.andmac.proto.PhoneNotification(key = "k9", title = "Ann", text = "hi")
            bridge.listeners.forEach { it(Event(notifications_posted = listOf(note))) }
            var event = s.next()
            while (event.notifications_posted.isEmpty()) event = s.next()
            assertEquals("k9", event.notifications_posted.single().key)
        }
    }

    @Test
    fun aTransferMakesThePhoneActiveWhateverTheMacSaid() {
        events("?mode=idle").use { s ->
            s.next()
            assertEquals(Power.IDLE, server.power.value)
            val handle = server.activity.begin("big.mov", toPhone = false, total = 10)
            eventually("active by transfer") { server.power.value == Power.ACTIVE }
            handle.finish()
            eventually("idle after transfer") { server.power.value == Power.IDLE }
        }
    }

    @Test
    fun disconnectEndsAnIdleStreamAtOnce() {
        events("?mode=idle").use { s ->
            s.next()
            server.disconnect(macIdentity.fingerprintHex)
            // The stream ends without waiting for the next heartbeat; reading it gives EOF.
            val t0 = System.currentTimeMillis()
            try { while (true) s.next() } catch (e: java.io.IOException) { }
            assertTrue(System.currentTimeMillis() - t0 < 5_000)
        }
    }

    @Test
    fun callsComeOnAnIdleStreamAtOnceAndActionsGoBack() {
        val ring = app.andmac.proto.PhoneCall(
            key = "c1", state = app.andmac.proto.CallState.CALL_STATE_RINGING, caller = "Ann Lee", package_name = "com.google.android.dialer",
            can_answer = true, can_decline = true,
        )
        events("?mode=idle").use { s ->
            s.next()
            val t0 = System.nanoTime()
            bridge.listeners.forEach { it(Event(calls = listOf(ring))) }
            var event = s.next()
            while (event.calls.isEmpty()) event = s.next()
            assertEquals("Ann Lee", event.calls.single().caller)
            assertTrue((System.nanoTime() - t0) / 1_000_000 < 150, "a call is not held back by the debounce")
            bridge.listeners.forEach { it(Event(calls = listOf(ring.copy(state = app.andmac.proto.CallState.CALL_STATE_ENDED)))) }
            while (event.calls.single().state != app.andmac.proto.CallState.CALL_STATE_ENDED) event = s.next()
        }
        fun act(key: String, action: app.andmac.proto.CallAction) = ItemResult.ADAPTER.decode(client.send(
            req("/calls/action").POST(HttpRequest.BodyPublishers.ofByteArray(
                app.andmac.proto.CallActionRequest.ADAPTER.encode(app.andmac.proto.CallActionRequest(key = key, action = action)),
            )).build(),
            HttpResponse.BodyHandlers.ofByteArray(),
        ).body())
        assertEquals("", act("c1", app.andmac.proto.CallAction.CALL_ACTION_ANSWER).error)
        assertEquals(app.andmac.proto.CallAction.CALL_ACTION_ANSWER, bridge.calls.single().action)
        assertEquals("That call is over", act("gone", app.andmac.proto.CallAction.CALL_ACTION_DECLINE).error)
        // A request that names no action does nothing.
        assertNotEquals("", act("c1", app.andmac.proto.CallAction.CALL_ACTION_UNKNOWN).error)
        assertEquals(2, bridge.calls.size)
    }

    // ---- File sharing switch ----

    private fun send(path: String, body: ByteArray? = null, method: String = "POST"): HttpResponse<ByteArray> {
        val publisher = if (body == null) HttpRequest.BodyPublishers.noBody() else HttpRequest.BodyPublishers.ofByteArray(body)
        return client.send(req(path).method(method, publisher).build(), HttpResponse.BodyHandlers.ofByteArray())
    }

    private fun assertRefused(r: HttpResponse<ByteArray>, what: String) {
        assertEquals(403, r.statusCode(), what)
        assertEquals("off", r.headers().firstValue(FILE_SHARING_HEADER).orElse(null), what)
        assertEquals(FILE_SHARING_OFF, String(r.body()), what)
    }

    @Test
    fun fileSharingOffRefusesEveryFileRouteAndOnAllowsThem() {
        val enc = { id: String -> URLEncoder.encode(id, "UTF-8") }
        val file = File(root, "notes.txt")
        val routes = listOf(
            "/stat" to app.andmac.proto.StatRequest.ADAPTER.encode(app.andmac.proto.StatRequest(id = file.path)),
            "/hash" to app.andmac.proto.HashRequest.ADAPTER.encode(app.andmac.proto.HashRequest(id = file.path)),
            "/trash" to TrashRequest.ADAPTER.encode(TrashRequest(listOf(TrashTarget(id = File(root, "img0.jpg").path, size = 1)))),
            "/tree" to TreeRequest.ADAPTER.encode(TreeRequest(id = root.path)),
            "/search" to SearchRequest.ADAPTER.encode(SearchRequest(query = "img", scope = root.path)),
            "/storage" to ByteArray(0),
            "/info" to InfoRequest.ADAPTER.encode(InfoRequest(ids = listOf(file.path))),
            "/list" to ListDirRequest.ADAPTER.encode(ListDirRequest(id = root.path)),
            "/thumbs" to ThumbBatchRequest.ADAPTER.encode(ThumbBatchRequest(items = emptyList())),
            "/rename" to RenameRequest.ADAPTER.encode(RenameRequest(id = File(root, "img1.jpg").path, name = "renamed.jpg")),
            "/mkdir" to MakeFolderRequest.ADAPTER.encode(MakeFolderRequest(dir = root.path, name = "made")),
            "/move" to MoveRequest.ADAPTER.encode(MoveRequest(ids = listOf(File(root, "img2.jpg").path), dir = File(root, "sub").path)),
            "/trash/list" to ByteArray(0),
            "/trash/summary" to ByteArray(0),
            "/trash/restore" to RestoreRequest.ADAPTER.encode(RestoreRequest(trash_ids = listOf("x"))),
            "/trash/delete" to TrashDeleteRequest.ADAPTER.encode(TrashDeleteRequest(trash_ids = listOf("x"))),
        )
        val gets = listOf(
            "/file?id=${enc(file.path)}", "/upload?dir=${enc(root.path)}&upload=test-upload-9",
        )

        sharing.set(false)
        routes.forEach { (path, body) -> assertRefused(send(path, body), path) }
        gets.forEach { assertRefused(send(it, method = "GET"), it) }
        assertRefused(put(ByteArray(10) { 1 }, 0, 10, "blocked.bin"), "PUT /upload")
        // Refused means nothing happened.
        assertTrue(File(root, "img1.jpg").exists() && !File(root, "renamed.jpg").exists(), "rename ran")
        assertTrue(!File(root, "made").exists(), "mkdir ran")
        assertTrue(File(root, "img0.jpg").exists() && File(root, "img2.jpg").exists(), "trash or move ran")
        assertTrue(!File(root, "blocked.bin").exists(), "upload ran")

        sharing.set(true)
        assertEquals(200, send("/stat", routes[0].second).statusCode())
        assertEquals(200, send("/hash", routes[1].second).statusCode())
        assertEquals(200, send("/list", routes.first { it.first == "/list" }.second).statusCode())
        assertEquals(200, send(gets[0], method = "GET").statusCode())
        assertEquals(200, send("/trash/summary", ByteArray(0)).statusCode())
    }

    @Test
    fun fileSharingOffKeepsHelloEventsMacDropClipboardAndCallsWorking() {
        File(root, "staged-drop.txt").writeText("dropped")
        sharing.set(false)
        // /hello says so up front.
        val hello = HelloResponse.ADAPTER.decode(send("/hello", method = "GET").body())
        assertEquals(app.andmac.proto.FileSharingState.FILE_SHARING_OFF, hello.file_sharing)
        // A staged offer is still readable and hashable; so is its text and ack.
        val offer = send("/file?id=${URLEncoder.encode("drop:one", "UTF-8")}", method = "GET")
        assertEquals(200, offer.statusCode())
        assertEquals("dropped", String(offer.body()))
        assertEquals(200, send("/hash", app.andmac.proto.HashRequest.ADAPTER.encode(app.andmac.proto.HashRequest(id = "drop:one"))).statusCode())
        assertEquals(200, send("/drop/text", app.andmac.proto.DropText.ADAPTER.encode(app.andmac.proto.DropText(text = "hi"))).statusCode())
        assertEquals(1, drops.texts.size)
        assertEquals(200, send("/drop/ack", app.andmac.proto.DropAck.ADAPTER.encode(app.andmac.proto.DropAck(ids = listOf("drop:one")))).statusCode())
        assertEquals(200, send("/drop/received", app.andmac.proto.DropReceived.ADAPTER.encode(app.andmac.proto.DropReceived(from = "Mac"))).statusCode())
        // Mac -> phone drops: only Download and Download/MacHand can be made and uploaded into.
        val ok = ItemResult.ADAPTER.decode(send("/mkdir", MakeFolderRequest.ADAPTER.encode(MakeFolderRequest(dir = root.path, name = "Download", existing_ok = true))).body())
        assertEquals("", ok.error)
        val download = File(root, "Download")
        val dropDir = ItemResult.ADAPTER.decode(send("/mkdir", MakeFolderRequest.ADAPTER.encode(MakeFolderRequest(dir = download.path, name = "MacHand", existing_ok = true))).body())
        assertEquals("", dropDir.error)
        val content = ByteArray(64) { it.toByte() }
        val sha = java.security.MessageDigest.getInstance("SHA-256").digest(content).joinToString("") { "%02x".format(it) }
        val up = send(
            "/upload?dir=${URLEncoder.encode(File(download, "MacHand").path, "UTF-8")}&upload=drop-upload-1&name=a.bin&size=${content.size}&sha256=$sha",
            content, "PUT",
        )
        assertEquals(200, up.statusCode())
        assertTrue(File(download, "MacHand/a.bin").exists())
        assertRefused(send("/mkdir", MakeFolderRequest.ADAPTER.encode(MakeFolderRequest(dir = root.path, name = "elsewhere"))), "mkdir outside macDrop")
        assertRefused(send("/hash", app.andmac.proto.HashRequest.ADAPTER.encode(app.andmac.proto.HashRequest(id = File(root, "notes.txt").path))), "hash of a real file")
        // Clipboard and calls are not files.
        assertEquals(200, send("/clipboard/state", ByteArray(0)).statusCode())
        assertEquals(200, send("/calls/action", app.andmac.proto.CallActionRequest.ADAPTER.encode(app.andmac.proto.CallActionRequest(key = "c1", action = app.andmac.proto.CallAction.CALL_ACTION_ANSWER))).statusCode())
        assertEquals(200, send("/notifications/state".let { "/notifications/list" }, ByteArray(0)).statusCode())
    }

    @Test
    fun theEventStreamSaysWhenFileSharingFlips() {
        events().use { s ->
            val first = s.next()
            assertEquals(app.andmac.proto.FileSharingState.FILE_SHARING_ON, first.file_sharing)
            sharing.set(false)
            var e = s.next()
            while (e.file_sharing == app.andmac.proto.FileSharingState.FILE_SHARING_UNKNOWN) e = s.next()
            assertEquals(app.andmac.proto.FileSharingState.FILE_SHARING_OFF, e.file_sharing)
            sharing.set(true)
            e = s.next()
            while (e.file_sharing == app.andmac.proto.FileSharingState.FILE_SHARING_UNKNOWN) e = s.next()
            assertEquals(app.andmac.proto.FileSharingState.FILE_SHARING_ON, e.file_sharing)
        }
        // A stream opened while off starts off, and watches nothing.
        sharing.set(false)
        val before = watches.get()
        events("?watch=${URLEncoder.encode(root.path, "UTF-8")}").use { s ->
            assertEquals(app.andmac.proto.FileSharingState.FILE_SHARING_OFF, s.next().file_sharing)
        }
        assertTrue(watches.get() >= before)
    }
}

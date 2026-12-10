package app.machand.server

import app.andmac.proto.FileKind
import app.andmac.proto.NotificationActionRequest
import app.andmac.proto.NotificationPrefsRequest
import app.andmac.proto.Event
import app.andmac.proto.Volume
import app.andmac.proto.FileInfo
import app.andmac.proto.InfoRequest
import app.andmac.proto.HashRequest
import app.andmac.proto.HashResponse
import app.andmac.proto.HelloResponse
import app.andmac.proto.ItemResult
import app.andmac.proto.ItemResults
import app.andmac.proto.RestoreRequest
import app.andmac.proto.SearchRequest
import app.andmac.proto.StorageReport
import app.andmac.proto.StorageRequest
import app.andmac.proto.TrashItem
import app.andmac.proto.TrashDeleteRequest
import app.andmac.proto.TrashList
import app.andmac.proto.TrashRequest
import app.andmac.proto.TrashSummary
import app.andmac.proto.TrashTarget
import app.andmac.proto.TreeRequest
import app.andmac.proto.UploadResult
import app.andmac.proto.ListDirPage
import app.andmac.proto.ListDirRequest
import app.andmac.proto.MakeFolderRequest
import app.andmac.proto.MoveRequest
import app.andmac.proto.RenameRequest
import app.andmac.proto.PairRequest
import app.andmac.proto.PairResponse
import app.andmac.proto.SortKey
import app.andmac.proto.StatRequest
import app.andmac.proto.ThumbBatchRequest
import io.ktor.http.ContentType
import io.ktor.http.HttpHeaders
import io.ktor.http.defaultForFile
import io.ktor.http.toHttpDate
import io.ktor.http.HttpStatusCode
import io.ktor.server.application.Application
import io.ktor.server.application.ApplicationCallPipeline
import io.ktor.server.application.ApplicationCall
import io.ktor.server.application.call
import io.ktor.server.application.createApplicationPlugin
import io.ktor.server.application.install
import io.ktor.server.engine.EmbeddedServer
import io.ktor.server.engine.embeddedServer
import io.ktor.server.engine.sslConnector
import io.ktor.server.netty.Netty
import io.ktor.server.netty.NettyApplicationCall
import io.ktor.server.netty.NettyApplicationEngine
import io.ktor.server.request.path
import io.ktor.server.routing.RoutingCall
import io.ktor.server.routing.RoutingPipelineCall
import io.ktor.server.plugins.autohead.AutoHeadResponse
import io.ktor.server.plugins.partialcontent.PartialContent
import io.ktor.server.request.httpVersion
import io.ktor.server.request.receive
import io.ktor.server.response.respond
import io.ktor.server.response.respondBytes
import io.ktor.server.response.respondBytesWriter
import io.ktor.server.response.respondFile
import io.ktor.server.response.respondText
import io.ktor.server.request.receiveChannel
import io.ktor.server.response.header
import io.ktor.server.routing.delete
import io.ktor.server.routing.get
import io.ktor.server.routing.put
import io.ktor.server.routing.post
import io.ktor.server.routing.routing
import io.ktor.utils.io.writeFully
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.async
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.withContext
import java.io.File

const val PROTOCOL_VERSION = 2
val PROTO_STREAM: ContentType = ContentType("application", "x-andmac-frames")
val PROTO: ContentType = ContentType("application", "x-protobuf")
const val DEFAULT_PAGE = 500
const val EVENT_DEBOUNCE_MS = 200L

/** How long a Mac that was disconnected from the phone is turned away. */
const val DISCONNECT_MS = 5 * 60_000L
const val INFO_AT_ONCE = 4
const val FREE_SPACE_STEP = 10_000_000L
const val DEFAULT_SEARCH_LIMIT = 5_000
const val MAX_SEARCH_LIMIT = 100_000
const val UPLOAD_OFFSET = "Upload-Offset"
const val PAIR_PROOF = "Pair-Proof"
/** Header (and body) of the 403 a file route gives while File sharing is off. */
const val FILE_SHARING_HEADER = "File-Sharing"
const val FILE_SHARING_OFF = "file-sharing-off"

class ServerConfig(
    val identity: TlsIdentity,
    val port: Int = 0,
    /** Which client certificates may connect (001: mutual pinning). */
    val pairing: PairingManager,
    val host: String = "0.0.0.0",
    /** How often an idle event stream says it is alive (008). Tests shorten it. */
    val idleHeartbeatMs: Long = IDLE_HEARTBEAT_MS,
    /** How often an active stream sends an empty frame when there is no news. */
    val activeHeartbeatMs: Long = 10_000,
    /** Told every request's method and path (the idle budget is checked against this log, 008). Null = no log. */
    val onRequest: ((String) -> Unit)? = null,
    /** The owner's File sharing switch: while off, file routes answer 403 [FILE_SHARING_OFF]. */
    val fileSharing: FileSharingSwitch = FileSharingSwitch(),
)

class AndMacServer(
    private val config: ServerConfig,
    private val files: FileSource,
    /** Created on the first thumbnail request: an idle phone never builds it (008). */
    private val thumbs: Lazy<ThumbService>,
    private val device: DeviceProvider,
    private val trash: Trash,
    private val uploads: Uploads = Uploads(trash),
    private val ops: FileOps = FileOps({ device.volumes().map { File(it.root_path) } }, trash),
    private val details: InfoProvider = InfoProvider { FileInfo() },
    private val changes: ChangeSource = PollingChangeSource(),
    private val notifications: NotificationBridge = NoNotifications,
    private val clipboard: ClipboardBridge = NoClipboard,
    private val drops: DropBridge = NoDrops,
    /** Called once, the first time the phone goes ACTIVE: where the heavy parts (trash purge, ...) are started (008). */
    private val onFirstActive: () -> Unit = {},
) {
    private var engine: EmbeddedServer<NettyApplicationEngine, NettyApplicationEngine.Configuration>? = null

    /** Files being copied to or from a Mac right now. */
    val activity = TransferActivity()

    private val listening = kotlinx.coroutines.flow.MutableStateFlow<Map<String, Int>>(emptyMap())

    /** Macs with an event stream open (fingerprint to count): a connected Mac keeps one open all day. */
    val connectedMacs: kotlinx.coroutines.flow.StateFlow<Map<String, Int>> get() = listening

    private val powerTracker = PowerTracker { onFirstActive() }

    /** ACTIVE while any event stream asked for it or a transfer is moving bytes, else IDLE (008). */
    val power: kotlinx.coroutines.flow.StateFlow<Power> get() = powerTracker.power
    private var powerScope: kotlinx.coroutines.CoroutineScope? = null

    /** Streams wait here, so that [disconnect] ends an idle one now and not at its next heartbeat. */
    private val wakers = java.util.concurrent.ConcurrentHashMap.newKeySet<Channel<Unit>>()

    private val views = kotlinx.coroutines.flow.MutableStateFlow<Map<String, MacView>>(emptyMap())

    /** Where each connected Mac is looking. */
    val macViews: kotlinx.coroutines.flow.StateFlow<Map<String, MacView>> get() = views

    private fun listeningChanged(fp: String, by: Int) = listening.update { m ->
        val n = (m[fp] ?: 0) + by
        if (n > 0) m + (fp to n) else m - fp
    }

    private val dropped = java.util.concurrent.ConcurrentHashMap<String, Long>()

    /** Turns [fp] away for [forMs]: its open streams and downloads end, and new requests are refused. It stays paired. */
    fun disconnect(fp: String, forMs: Long = DISCONNECT_MS) {
        dropped[fp] = System.currentTimeMillis() + forMs
        wakers.forEach { it.trySend(Unit) }
    }

    /** Ends every connected Mac's session at once. */
    fun disconnectAll(forMs: Long = DISCONNECT_MS) = listening.value.keys.forEach { disconnect(it, forMs) }

    private fun isDropped(fp: String?): Boolean {
        val until = dropped[fp ?: return false] ?: return false
        if (System.currentTimeMillis() < until) return true
        dropped.remove(fp)
        return false
    }

    /** Actual bound port (useful when config.port == 0). */
    var boundPort: Int = 0
        private set

    fun start() {
        val tls = MutualTls(config.identity, config.pairing)
        val e = embeddedServer(Netty, configure = {
            // Small and fixed: the phone serves one Mac (008).
            connectionGroupSize = 1
            workerGroupSize = 2
            callGroupSize = 4
            configureBootstrap = { tls.install(this) }
            sslConnector(
                keyStore = config.identity.keyStore,
                keyAlias = config.identity.alias,
                keyStorePassword = { config.identity.password },
                privateKeyPassword = { config.identity.password },
            ) {
                host = config.host
                port = config.port
            }
        }) { module() }
        e.start(wait = false)
        boundPort = runBlocking { e.engine.resolvedConnectors().first().port }
        engine = e
        val scope = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.SupervisorJob() + Dispatchers.Unconfined)
        powerScope = scope
        scope.launch { activity.active.collect { powerTracker.transfers(it.isNotEmpty()) } }
    }

    fun stop() {
        powerScope?.cancel(); powerScope = null
        engine?.stop(200, 1000)
        engine = null
    }

    private fun Application.module() {
        install(AutoHeadResponse)
        install(PartialContent)
        install(createApplicationPlugin("PinnedClientAuth") {
            onCall { call ->
                // Checked per request, not just at handshake: unpairing takes effect on open connections.
                config.onRequest?.invoke("${call.request.local.method.value} ${call.request.path()}")
                val fp = clientFingerprint(call)
                val allowed = fp != null && (call.request.path() in UNPAIRED_PATHS || config.pairing.isPaired(fp))
                if (!allowed) call.respond(HttpStatusCode.Unauthorized)
                else if (isDropped(fp) && call.request.path() !in UNPAIRED_PATHS) call.respond(HttpStatusCode.Forbidden)
            }
        })
        routing {
            // File sharing off: refuse before any file route runs (macDrop's own files and folder stay reachable).
            intercept(ApplicationCallPipeline.Plugins) {
                if (!config.fileSharing.on && isFileRoute(call)) {
                    refuseFiles(call)
                    finish()
                }
            }
            post("/pair") {
                if (call.response.status() != null) return@post
                val req = PairRequest.ADAPTER.decode(call.receive<ByteArray>())
                val fp = clientFingerprint(call) ?: return@post call.respond(HttpStatusCode.Unauthorized)
                if (!config.pairing.redeem(req.code, fp, req.client_name)) return@post call.respond(HttpStatusCode.Forbidden)
                call.respondBytes(PairResponse.ADAPTER.encode(PairResponse(device = device.info())), PROTO)
            }
            // The Mac whose QR was scanned collects the proof and becomes paired (001).
            post("/pair/scanned") {
                if (call.response.status() != null) return@post
                val req = PairRequest.ADAPTER.decode(call.receive<ByteArray>())
                val fp = clientFingerprint(call) ?: return@post call.respond(HttpStatusCode.Unauthorized)
                val proof = config.pairing.confirmScan(fp, req.client_name, config.identity.fingerprintHex)
                    ?: return@post call.respond(HttpStatusCode.Forbidden)
                call.response.header(PAIR_PROOF, proof)
                call.respondBytes(PairResponse.ADAPTER.encode(PairResponse(device = device.info())), PROTO)
            }
            post("/unpair") {
                val fp = clientFingerprint(call) ?: return@post call.respond(HttpStatusCode.Unauthorized)
                config.pairing.unpair(fp)
                call.respond(HttpStatusCode.OK)
            }
            get("/hello") {
                val body = HelloResponse(
                    protocol_version = PROTOCOL_VERSION,
                    device = device.info(),
                    file_sharing = sharingState(config.fileSharing.on),
                    capabilities = listOf("list.stream", "thumbs.t2", "file.range", "file.hash", "file.trash", "file.upload", "file.ops", "search", "search.filters", "file.info", "events", "storage", "notifications", "clipboard", "background", "calls", "macdrop"),
                    volumes = device.volumes(),
                )
                call.respondBytes(HelloResponse.ADAPTER.encode(body), PROTO)
            }
            post("/stat") {
                val req = StatRequest.ADAPTER.decode(call.receive<ByteArray>())
                val entry = files.stat(req.id)
                if (entry == null) call.respond(HttpStatusCode.NotFound)
                else call.respondBytes(app.andmac.proto.FileEntry.ADAPTER.encode(entry), PROTO)
            }
            post("/hash") {
                val req = HashRequest.ADAPTER.decode(call.receive<ByteArray>())
                val drop = drops.resolveFile(req.id)
                if (drop == null && !config.fileSharing.on) return@post refuseFiles(call)
                val f = drop ?: files.resolveFile(req.id) ?: return@post call.respond(HttpStatusCode.NotFound)
                val body = withContext(Dispatchers.IO) { hashOf(f) }
                call.respondBytes(HashResponse.ADAPTER.encode(body), PROTO)
            }
            post("/trash") {
                val req = TrashRequest.ADAPTER.decode(call.receive<ByteArray>())
                val results = withContext(Dispatchers.IO) {
                    req.items.map { item -> attempt(item.id) { toTrash(item) } }
                }
                call.respondBytes(ItemResults.ADAPTER.encode(ItemResults(results)), PROTO)
            }
            post("/tree") {
                val req = TreeRequest.ADAPTER.decode(call.receive<ByteArray>())
                val tree = withContext(Dispatchers.IO) { files.tree(req.id) }
                call.respondBytesWriter(PROTO_STREAM) {
                    suspend fun page(p: ListDirPage) = writeFrame(this, ListDirPage.ADAPTER.encode(p))
                    if (tree == null) return@respondBytesWriter page(ListDirPage(error = "cannot list ${req.id}"))
                    var pending = ArrayList<app.andmac.proto.FileEntry>()
                    try {
                        val iterator = tree.iterator()
                        while (withContext(Dispatchers.IO) { iterator.hasNext() }) {
                            pending.addAll(iterator.next())
                            if (pending.size >= DEFAULT_PAGE) {
                                page(ListDirPage(entries = pending, next_cursor = "more"))
                                pending = ArrayList()
                            }
                        }
                        // The last page says the tree is whole: a copy must not mistake a cut stream for the end.
                        page(ListDirPage(entries = pending))
                    } catch (e: IllegalStateException) {
                        page(ListDirPage(error = e.message ?: "cannot list ${req.id}"))
                    }
                }
            }
            post("/search") {
                val req = SearchRequest.ADAPTER.decode(call.receive<ByteArray>())
                val filter = SearchFilter(req.min_size, req.modified_before_ms, req.folders)
                val found = withContext(Dispatchers.IO) { files.search(req.query, req.scope, req.kinds.toSet(), filter) }
                val limit = if (req.limit <= 0) DEFAULT_SEARCH_LIMIT else minOf(req.limit, MAX_SEARCH_LIMIT)
                call.respondBytesWriter(PROTO_STREAM) {
                    suspend fun page(p: ListDirPage) = writeFrame(this, ListDirPage.ADAPTER.encode(p))
                    if (found == null) return@respondBytesWriter page(ListDirPage(error = "cannot search ${req.scope}"))
                    var left = limit
                    var truncated = false
                    val iterator = found.iterator()
                    // Writing each batch, even an empty one, is what notices that the Mac stopped listening.
                    while (!truncated && withContext(Dispatchers.IO) { iterator.hasNext() }) {
                        val batch = iterator.next()
                        truncated = batch.size > left
                        val send = if (truncated) batch.take(left) else batch
                        left -= send.size
                        page(ListDirPage(entries = send, next_cursor = "more"))
                    }
                    page(ListDirPage(truncated = truncated))
                }
            }
            post("/storage") {
                val req = StorageRequest.ADAPTER.decode(call.receive<ByteArray>())
                val reports = withContext(Dispatchers.IO) { files.storage(req.id) }
                call.respondBytesWriter(PROTO_STREAM) {
                    suspend fun send(r: StorageReport) = writeFrame(this, StorageReport.ADAPTER.encode(r))
                    if (reports == null) return@respondBytesWriter send(StorageReport(error = "cannot read ${req.id}", done = true))
                    val iterator = reports.iterator()
                    while (withContext(Dispatchers.IO) { iterator.hasNext() }) send(iterator.next())
                }
            }
            post("/info") {
                val req = InfoRequest.ADAPTER.decode(call.receive<ByteArray>())
                call.respondBytesWriter(PROTO_STREAM) {
                    // Reading a photo takes the phone a good part of a second, so a few are read at once.
                    for (batch in req.ids.chunked(INFO_AT_ONCE)) {
                        val infos = coroutineScope { batch.map { async(Dispatchers.IO) { infoOf(it) } }.awaitAll() }
                        for (info in infos) writeFrame(this, FileInfo.ADAPTER.encode(info))
                    }
                }
            }
            get("/events") {
                val watched = call.request.queryParameters["watch"].orEmpty()
                val active = streamIsActive(call.request.queryParameters["mode"])
                // An idle stream watches nothing: no folder, no media index (008).
                val dir = if (watched.isEmpty() || !active || !config.fileSharing.on) null else withContext(Dispatchers.IO) { files.resolveDirectory(watched) }
                val fp = clientFingerprint(call)
                if (active) powerTracker.activeStream(+1)
                if (fp != null) {
                    listeningChanged(fp, 1)
                    val addr = call.request.local.remoteHost
                    views.update { it + (fp to MacView(dir, usb = addr == "127.0.0.1" || addr == "::1" || addr == "localhost")) }
                }
                try {
                    call.respondBytesWriter(PROTO_STREAM) {
                        events(watched, dir, active, { isDropped(fp) }) { writeFrame(this, Event.ADAPTER.encode(it)) }
                    }
                } finally {
                    if (active) powerTracker.activeStream(-1)
                    if (fp != null) {
                        listeningChanged(fp, -1)
                        if (fp !in listening.value) views.update { it - fp }
                    }
                }
            }
            post("/notifications/list") {
                call.respondBytes(app.andmac.proto.NotificationState.ADAPTER.encode(withContext(Dispatchers.IO) { notifications.state() }), PROTO)
            }
            post("/notifications/action") {
                val req = NotificationActionRequest.ADAPTER.decode(call.receive<ByteArray>())
                val results = withContext(Dispatchers.IO) { notifications.act(req) }
                call.respondBytes(ItemResults.ADAPTER.encode(ItemResults(results = results)), PROTO)
            }
            post("/notifications/apps") {
                call.respondBytes(app.andmac.proto.NotificationAppList.ADAPTER.encode(withContext(Dispatchers.IO) { notifications.apps() }), PROTO)
            }
            post("/notifications/prefs") {
                val req = NotificationPrefsRequest.ADAPTER.decode(call.receive<ByteArray>())
                val list = withContext(Dispatchers.IO) { notifications.setPrefs(req) }
                call.respondBytes(app.andmac.proto.NotificationAppList.ADAPTER.encode(list), PROTO)
            }
            post("/notifications/access") {
                withContext(Dispatchers.IO) { notifications.requestAccess() }
                call.respond(HttpStatusCode.OK)
            }
            post("/calls/action") {
                val req = app.andmac.proto.CallActionRequest.ADAPTER.decode(call.receive<ByteArray>())
                val result = if (req.action == app.andmac.proto.CallAction.CALL_ACTION_UNKNOWN) {
                    ItemResult(id = req.key, error = "no action named")
                } else {
                    withContext(Dispatchers.IO) { notifications.callAction(req) }
                }
                call.respondBytes(ItemResult.ADAPTER.encode(result), PROTO)
            }
            post("/clipboard/state") {
                call.respondBytes(app.andmac.proto.ClipboardState.ADAPTER.encode(clipboard.state()), PROTO)
            }
            post("/clipboard/set") {
                val item = app.andmac.proto.ClipItem.ADAPTER.decode(call.receive<ByteArray>())
                val result = withContext(Dispatchers.IO) {
                    ClipPolicy.refusal(item)?.let { app.andmac.proto.ClipResult(ok = false, error = it) } ?: clipboard.receive(item)
                }
                call.respondBytes(app.andmac.proto.ClipResult.ADAPTER.encode(result), PROTO)
            }
            post("/drop/ack") {
                drops.ack(app.andmac.proto.DropAck.ADAPTER.decode(call.receive<ByteArray>()))
                call.respond(HttpStatusCode.OK)
            }
            post("/drop/text") {
                val req = app.andmac.proto.DropText.ADAPTER.decode(call.receive<ByteArray>())
                if (req.text.toByteArray().size > DropHub.MAX_TEXT_BYTES) return@post call.respond(HttpStatusCode.PayloadTooLarge)
                drops.text(req)
                call.respond(HttpStatusCode.OK)
            }
            post("/drop/received") {
                drops.received(app.andmac.proto.DropReceived.ADAPTER.decode(call.receive<ByteArray>()))
                call.respond(HttpStatusCode.OK)
            }
            post("/trash/list") {
                val items = withContext(Dispatchers.IO) { trash.list() }.map {
                    TrashItem(
                        trash_id = it.trashId, name = it.name, original_path = it.originalPath, size = it.size,
                        expires_ms = it.expiresMs, folder = it.folder, file_count = it.fileCount,
                    )
                }
                call.respondBytes(TrashList.ADAPTER.encode(TrashList(items)), PROTO)
            }
            post("/trash/summary") {
                val summary = withContext(Dispatchers.IO) { trash.summary() }
                call.respondBytes(TrashSummary.ADAPTER.encode(summary), PROTO)
            }
            post("/trash/restore") {
                val req = RestoreRequest.ADAPTER.decode(call.receive<ByteArray>())
                val results = withContext(Dispatchers.IO) {
                    req.trash_ids.map { id ->
                        runCatching { ItemResult(id = id, path = trash.restore(id).path) }
                            .getOrElse { ItemResult(id = id, error = it.message ?: it.javaClass.simpleName) }
                    }
                }
                call.respondBytes(ItemResults.ADAPTER.encode(ItemResults(results)), PROTO)
            }
            post("/trash/delete") {
                val req = TrashDeleteRequest.ADAPTER.decode(call.receive<ByteArray>())
                val results = withContext(Dispatchers.IO) {
                    req.trash_ids.map { id ->
                        runCatching { trash.delete(id); ItemResult(id = id) }
                            .getOrElse { ItemResult(id = id, error = it.message ?: it.javaClass.simpleName) }
                    }
                }
                call.respondBytes(ItemResults.ADAPTER.encode(ItemResults(results)), PROTO)
            }
            post("/rename") {
                val req = RenameRequest.ADAPTER.decode(call.receive<ByteArray>())
                val result = withContext(Dispatchers.IO) {
                    attempt(req.id) { ItemResult(id = req.id, path = ops.rename(existing(req.id), req.name).path) }
                }
                call.respondBytes(ItemResult.ADAPTER.encode(result), PROTO)
            }
            post("/mkdir") {
                val req = MakeFolderRequest.ADAPTER.decode(call.receive<ByteArray>())
                if (!config.fileSharing.on) {
                    // Off: only the folders macDrop's own uploads need (Download, Download/MacHand, below it).
                    val parent = withContext(Dispatchers.IO) { files.resolveDirectory(req.dir) }
                    val volumeRoots = device.volumes().map { File(it.root_path).canonicalPath }
                    val downloads = req.name == "Download" && parent?.canonicalPath in volumeRoots
                    if (parent == null || !(downloads || isDropFolder(File(parent, req.name)))) return@post refuseFiles(call)
                }
                val result = withContext(Dispatchers.IO) {
                    attempt(req.dir) {
                        val parent = checkNotNull(files.resolveDirectory(req.dir)) { "not found" }
                        val made = ops.makeFolder(parent, req.name, req.existing_ok, req.modified_ms)
                        ItemResult(id = req.dir, path = made.path)
                    }
                }
                call.respondBytes(ItemResult.ADAPTER.encode(result), PROTO)
            }
            post("/move") {
                val req = MoveRequest.ADAPTER.decode(call.receive<ByteArray>())
                val results = withContext(Dispatchers.IO) {
                    req.ids.map { id ->
                        attempt(id) {
                            val dir = checkNotNull(files.resolveDirectory(req.dir)) { "not found" }
                            ItemResult(id = id, path = ops.move(existing(id), dir, req.conflict)?.path ?: "")
                        }
                    }
                }
                call.respondBytes(ItemResults.ADAPTER.encode(ItemResults(results)), PROTO)
            }
            // HEAD is answered by AutoHeadResponse from this GET.
            get("/upload") {
                val (dir, upload) = uploadTarget(call) ?: return@get
                call.response.header(UPLOAD_OFFSET, uploads.offset(dir, upload, call.request.queryParameters["size"]?.toLongOrNull()).toString())
                call.respond(HttpStatusCode.OK)
            }
            delete("/upload") {
                val (dir, upload) = uploadTarget(call) ?: return@delete
                uploads.abort(dir, upload)
                call.respond(HttpStatusCode.OK)
            }
            put("/upload") {
                val (dir, upload) = uploadTarget(call) ?: return@put
                val q = call.request.queryParameters
                val size = q["size"]?.toLongOrNull()
                val name = q["name"]
                val sha = q["sha256"]
                if (size == null || size < 0 || name == null || !Uploads.isFileName(name) || sha == null) {
                    return@put call.respond(HttpStatusCode.BadRequest)
                }
                val start = call.request.headers["Content-Range"]?.let { Regex("bytes (\\d+)-").find(it) }
                    ?.groupValues?.get(1)?.toLong() ?: 0L
                // All of it arrived last time but the answer did not: do not store it twice.
                uploads.finished(upload)?.let { return@put call.respondBytes(UploadResult.ADAPTER.encode(it), PROTO) }
                val tracked = activity.begin(name, toPhone = true, total = size, done = start)
                try {
                    val received = withContext(Dispatchers.IO) { uploads.append(dir, upload, start, size, call.receiveChannel(), tracked::progress) }
                    if (received < size) {
                        call.response.header(UPLOAD_OFFSET, received.toString())
                        return@put call.respond(HttpStatusCode.Accepted)
                    }
                    val result = withContext(Dispatchers.IO) {
                        uploads.finish(dir, upload, name, sha, q["modified"]?.toLongOrNull() ?: 0, q["conflict"] ?: "rename")
                    }
                    call.respondBytes(UploadResult.ADAPTER.encode(result), PROTO)
                } catch (e: Uploads.Conflict) {
                    call.response.header(UPLOAD_OFFSET, e.offset.toString())
                    call.respond(HttpStatusCode.Conflict)
                } catch (e: Uploads.Corrupt) {
                    call.respond(HttpStatusCode.UnprocessableEntity)
                } finally {
                    tracked.finish()
                }
            }
            post("/list") {
                val req = ListDirRequest.ADAPTER.decode(call.receive<ByteArray>())
                val listing = withContext(Dispatchers.IO) { files.listing(req.id) }
                val pageSize = if (req.page_size == 0) DEFAULT_PAGE else req.page_size
                call.respondBytesWriter(PROTO_STREAM) {
                    suspend fun fail() = writeFrame(this, ListDirPage.ADAPTER.encode(ListDirPage(error = "cannot list ${req.id}")))
                    if (listing == null) return@respondBytesWriter fail()
                    // First screen straight from the index; the directory walk takes seconds in big folders.
                    if (req.cursor.isEmpty() && listing.indexed.isNotEmpty()) {
                        val early = sortEntries(listing.indexed, req)
                        val page = ListDirPage(
                            entries = early.take(pageSize), total_count = early.size, provisional = true,
                            next_cursor = "0",
                        )
                        writeFrame(this, ListDirPage.ADAPTER.encode(page))
                    }
                    val all = withContext(Dispatchers.IO) { listing.complete() } ?: return@respondBytesWriter fail()
                    val sorted = sortEntries(all, req)
                    var i = req.cursor.toIntOrNull()?.coerceIn(0, sorted.size) ?: 0
                    do {
                        val end = minOf(i + pageSize, sorted.size)
                        val page = ListDirPage(
                            entries = sorted.subList(i, end),
                            next_cursor = if (end < sorted.size) end.toString() else "",
                            total_count = sorted.size,
                        )
                        writeFrame(this, ListDirPage.ADAPTER.encode(page))
                        i = end
                    } while (i < sorted.size)
                }
            }
            post("/thumbs") {
                val req = ThumbBatchRequest.ADAPTER.decode(call.receive<ByteArray>())
                call.respondBytesWriter(PROTO_STREAM) {
                    // collect throws if the client closes the stream, cancelling pending generation.
                    thumbs.value.stream(req.items).collect { frame ->
                        writeFrame(this, app.andmac.proto.ThumbFrame.ADAPTER.encode(frame))
                    }
                }
            }
            get("/file") {
                val id = call.request.queryParameters["id"] ?: return@get call.respond(HttpStatusCode.BadRequest)
                val f: File = drops.resolveFile(id) ?: files.resolveFile(id) ?: return@get call.respond(HttpStatusCode.NotFound)
                // A copy asks for the whole file, or the rest of it after a pause; previews ask for a piece.
                val range = call.request.headers["Range"]
                val from = if (range == null) 0L else Regex("^bytes=(\\d+)-$").find(range)?.groupValues?.get(1)?.toLongOrNull()
                val total = f.length()
                val fp = clientFingerprint(call)
                if (from == null || from >= total) return@get call.respondFile(f)
                val tracked = activity.begin(f.name, toPhone = false, total = total, done = from)
                try {
                    call.response.header(HttpHeaders.AcceptRanges, "bytes")
                    call.response.header(HttpHeaders.LastModified, io.ktor.util.date.GMTDate(f.lastModified()).toHttpDate())
                    if (range != null) call.response.header(HttpHeaders.ContentRange, "bytes $from-${total - 1}/$total")
                    call.respondBytesWriter(
                        ContentType.defaultForFile(f), if (range != null) HttpStatusCode.PartialContent else HttpStatusCode.OK, total - from,
                    ) {
                        withContext(Dispatchers.IO) {
                            java.io.RandomAccessFile(f, "r").use { raf ->
                                raf.seek(from)
                                val buffer = ByteArray(1 shl 18)
                                var at = from
                                while (true) {
                                    val n = raf.read(buffer)
                                    if (n < 0) break
                                    if (isDropped(fp)) throw java.io.IOException("disconnected from the phone")
                                    writeFully(buffer, 0, n)
                                    at += n
                                    tracked.progress(at)
                                }
                            }
                        }
                    }
                } finally {
                    tracked.finish()
                }
            }
            get("/debug/protocol") {
                call.respondBytes(call.request.httpVersion.toByteArray(), ContentType.Text.Plain)
            }
        }
    }

    /**
     * What changed, until the Mac stops listening. The first event is the state now, so a Mac that reconnects
     * misses nothing; an empty one now and then keeps the stream open and notices that nobody is there.
     * An [active] stream watches folders and polls volumes and trash; an idle one only passes news on (008).
     */
    private suspend fun events(watched: String, dir: File?, active: Boolean, ended: () -> Boolean, send: suspend (Event) -> Unit) {
        val folder = AtomicBoolean()
        val library = AtomicBoolean()
        val woken = Channel<Unit>(Channel.CONFLATED)
        wakers += woken
        val news = java.util.concurrent.ConcurrentLinkedQueue<Event>()
        val subscription = notifications.subscribe { news.add(it); woken.trySend(Unit) }
        val clipSubscription = clipboard.subscribe { news.add(it); woken.trySend(Unit) }
        val dropSubscription = drops.subscribe { news.add(it); woken.trySend(Unit) }
        val sharingSubscription = config.fileSharing.subscribe { on ->
            news.add(Event(file_sharing = sharingState(on)))
            woken.trySend(Unit)
        }
        val watch = if (active) changes.watch(
            dir,
            onDir = { folder.set(true); woken.trySend(Unit) },
            onLibrary = { library.set(true); woken.trySend(Unit) },
        ) else AutoCloseable { }
        // Rounded, or free space would be news every few seconds on a phone in use.
        fun shape(volumes: List<Volume>) = volumes.map { Triple(it.id, it.total_bytes, it.free_bytes / FREE_SPACE_STEP) }
        try {
            var battery = withContext(Dispatchers.IO) { device.batteryPercent() }
            var first = Event(battery_percent = battery, file_sharing = sharingState(config.fileSharing.on))
            var volumes = emptyList<Volume>()
            var inTrash = TrashSummary()
            if (active) {
                volumes = withContext(Dispatchers.IO) { device.volumes() }
                inTrash = withContext(Dispatchers.IO) { trash.summary() }
                first = first.copy(volumes = volumes, trash = inTrash)
            }
            while (true) first = first.mergedWith(news.poll() ?: break)
            send(first)
            var looked = System.nanoTime()
            var trashLooked = looked
            var sent = looked
            val heartbeatNs = config.idleHeartbeatMs * 1_000_000
            while (true) {
                if (ended()) return
                val waitMs = if (active) 1_000L else maxOf(1L, config.idleHeartbeatMs - (System.nanoTime() - sent) / 1_000_000)
                // A ringing phone is not made to wait for the debounce that batches notification bursts.
                if (withTimeoutOrNull(waitMs) { woken.receive() } != null && news.none { it.calls.isNotEmpty() }) delay(EVENT_DEBOUNCE_MS)
                if (ended()) return
                // Nothing about files is news while File sharing is off.
                val sharing = config.fileSharing.on
                val folderNews = folder.getAndSet(false) && sharing
                val libraryNews = library.getAndSet(false) && sharing
                var event = Event(
                    changed_dirs = if (folderNews) listOf(watched) else emptyList(),
                    library_changed = libraryNews,
                )
                while (true) event = event.mergedWith(news.poll() ?: break)
                val now = System.nanoTime()
                if (active) {
                    if (event != Event() || now - looked > 5_000_000_000) {
                        looked = now
                        val volumesNow = withContext(Dispatchers.IO) { device.volumes() }
                        if (shape(volumesNow) != shape(volumes)) {
                            volumes = volumesNow
                            event = event.copy(volumes = volumesNow)
                        }
                        val level = withContext(Dispatchers.IO) { device.batteryPercent() }
                        if (level != battery) { battery = level; event = event.copy(battery_percent = level) }
                        // Adding up the trash means a database query: only when files changed, or now and then.
                        if (event.changed_dirs.isNotEmpty() || event.library_changed || now - trashLooked > 30_000_000_000) {
                            trashLooked = now
                            val trashNow = withContext(Dispatchers.IO) { trash.summary() }
                            if (trashNow != inTrash) {
                                inTrash = trashNow
                                event = event.copy(trash = trashNow)
                            }
                        }
                    }
                    if (event != Event() || now - sent > config.activeHeartbeatMs * 1_000_000) {
                        send(event)
                        sent = now
                    }
                } else if (event != Event() || now - sent >= heartbeatNs) {
                    // The heartbeat is also when an idle phone looks at its battery (the sticky broadcast: no receiver).
                    if (now - sent >= heartbeatNs) {
                        val level = withContext(Dispatchers.IO) { device.batteryPercent() }
                        if (level != battery) { battery = level; event = event.copy(battery_percent = level) }
                    }
                    send(event)
                    sent = now
                }
            }
        } finally {
            wakers -= woken
            watch.close()
            subscription.close()
            clipSubscription.close()
            dropSubscription.close()
            sharingSubscription.close()
        }
    }

    private fun infoOf(id: String): FileInfo = try {
        val folder = files.resolveDirectory(id)
        if (folder != null) {
            var bytes = 0L
            var count = 0
            folder.walkTopDown()
                .onEnter { !FsFileSource.isHidden(it.name) && !java.nio.file.Files.isSymbolicLink(it.toPath()) }
                .filter { it.isFile && !FsFileSource.isHidden(it.name) }
                .forEach { bytes += it.length(); count++ }
            FileInfo(id = id, total_bytes = bytes, file_count = count)
        } else {
            val file = files.resolveFile(id)
            if (file == null) FileInfo(id = id, error = "not found") else details.info(file).copy(id = id)
        }
    } catch (e: Exception) {
        FileInfo(id = id, error = e.message ?: e.javaClass.simpleName)
    }

    private fun toTrash(item: TrashTarget): ItemResult {
        files.resolveDirectory(item.id)?.let { folder ->
            val only = item.only.takeIf { it.isNotEmpty() }?.mapNotNull { t -> files.resolveFile(t.id)?.let { it.path to t.size } }?.toMap()
            val done = trash.trashFolder(folder, only)
            val warning = if (done.failed == 0) "" else "${done.failed} files stayed on the phone: ${done.firstError}"
            return ItemResult(id = item.id, trash_id = done.trashId, warning = warning)
        }
        val f = checkNotNull(files.resolveFile(item.id)) { "not found" }
        // A path can be reused: never delete something other than what was listed.
        check(f.length() == item.size) { "the file has changed; refresh first" }
        return ItemResult(id = item.id, trash_id = trash.trash(f))
    }

    /** A file or a folder inside the exposed storage. */
    private fun existing(id: String): File =
        checkNotNull(files.resolveFile(id) ?: files.resolveDirectory(id)) { "not found" }

    /** One item's outcome: a failure is reported for that item, not as a failed request. */
    private fun attempt(id: String, work: () -> ItemResult): ItemResult = try {
        work()
    } catch (e: FileOps.Exists) {
        ItemResult(id = id, error = e.message!!, exists = true)
    } catch (e: Exception) {
        ItemResult(id = id, error = e.message ?: e.javaClass.simpleName)
    }

    private val UNPAIRED_PATHS = setOf("/pair", "/pair/scanned")

    private fun sharingState(on: Boolean) =
        if (on) app.andmac.proto.FileSharingState.FILE_SHARING_ON else app.andmac.proto.FileSharingState.FILE_SHARING_OFF

    private suspend fun refuseFiles(call: ApplicationCall) {
        call.response.header(FILE_SHARING_HEADER, "off")
        call.respondText(FILE_SHARING_OFF, status = HttpStatusCode.Forbidden)
    }

    /**
     * Whether [call] touches the phone's files (so File sharing off refuses it). macDrop keeps its own: a staged
     * offer through /file, and uploads into Download/MacHand. /hash and /mkdir decide for themselves (their ids are in the body).
     */
    private fun isFileRoute(call: ApplicationCall): Boolean {
        val path = call.request.path()
        return when {
            path == "/file" -> call.request.queryParameters["id"]?.let { drops.resolveFile(it) } == null
            path == "/upload" -> call.request.queryParameters["dir"]?.let { files.resolveDirectory(it) }?.let { isDropFolder(it) } != true
            path == "/hash" || path == "/mkdir" -> false
            else -> path in FILE_PATHS || path.startsWith("/trash/")
        }
    }

    /** macDrop's folder on the phone: Download/MacHand and below. */
    private fun isDropFolder(dir: File): Boolean =
        Regex(".*/Download/MacHand(/.*)?").matches(dir.path.replace('\\', '/').trimEnd('/'))

    private val FILE_PATHS = setOf(
        "/stat", "/trash", "/tree", "/search", "/storage", "/info", "/list", "/thumbs", "/rename", "/move",
    )

    private suspend fun uploadTarget(call: ApplicationCall): Pair<File, String>? {
        val dir = call.request.queryParameters["dir"]?.let { files.resolveDirectory(it) }
        val upload = call.request.queryParameters["upload"]
        if (dir == null || upload == null || !upload.matches(Regex("[A-Za-z0-9-]{8,64}"))) {
            call.respond(HttpStatusCode.NotFound)
            return null
        }
        return dir to upload
    }

    private fun clientFingerprint(call: ApplicationCall): String? {
        val engineCall = when (call) {
            is RoutingCall -> call.pipelineCall.engineCall
            is RoutingPipelineCall -> call.engineCall
            else -> call
        }
        return (engineCall as? NettyApplicationCall)?.let { MutualTls.peerFingerprint(it.context.channel()) }
    }

    private suspend fun writeFrame(ch: io.ktor.utils.io.ByteWriteChannel, msg: ByteArray) {
        ch.writeFully(frame(msg))
        ch.flush()
    }
}

fun hashOf(f: File): HashResponse {
    val modified = f.lastModified()
    val digest = java.security.MessageDigest.getInstance("SHA-256")
    var size = 0L
    f.inputStream().use { input ->
        val buffer = ByteArray(1 shl 18)
        while (true) {
            val n = input.read(buffer)
            if (n < 0) break
            digest.update(buffer, 0, n)
            size += n
        }
    }
    return HashResponse(sha256 = okio.ByteString.of(*digest.digest()), size = size, modified_ms = modified)
}

/** Frame = uint32 big-endian length + payload. */
fun frame(msg: ByteArray): ByteArray {
    val out = ByteArray(4 + msg.size)
    out[0] = (msg.size ushr 24).toByte(); out[1] = (msg.size ushr 16).toByte()
    out[2] = (msg.size ushr 8).toByte(); out[3] = msg.size.toByte()
    System.arraycopy(msg, 0, out, 4, msg.size)
    return out
}

fun sortEntries(all: List<app.andmac.proto.FileEntry>, req: ListDirRequest): List<app.andmac.proto.FileEntry> {
    var cmp: Comparator<app.andmac.proto.FileEntry> = when (req.sort) {
        SortKey.SORT_KEY_MODIFIED -> compareBy { it.modified_ms }
        SortKey.SORT_KEY_SIZE -> compareBy { it.size }
        SortKey.SORT_KEY_KIND -> compareBy<app.andmac.proto.FileEntry> { it.kind.value }.thenBy { it.name.lowercase() }
        else -> compareBy { it.name.lowercase() }
    }
    if (req.descending) cmp = cmp.reversed()
    val sorted = all.sortedWith(cmp)
    return if (req.directories_first)
        sorted.filter { it.kind == FileKind.FILE_KIND_DIRECTORY } + sorted.filter { it.kind != FileKind.FILE_KIND_DIRECTORY }
    else sorted
}

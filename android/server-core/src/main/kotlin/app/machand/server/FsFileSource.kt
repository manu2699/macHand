package app.machand.server

import app.andmac.proto.FileEntry
import app.andmac.proto.FileKind
import app.andmac.proto.KindTotal
import app.andmac.proto.StorageItem
import app.andmac.proto.StorageReport
import java.io.File
import java.net.URLConnection

/**
 * [FileSource] over java.io.File, confined to [roots] (canonical-path check defeats `..` and symlink
 * escapes). On Android with All files access this sees all shared storage.
 */
class FsFileSource(
    /** Asked every time: a memory card can be put in or taken out while the Mac is connected. */
    private val roots: () -> List<File>,
    private val enricher: MetaEnricher? = null,
    /** Folders that are in the trash although still on disk. */
    private val trashed: (File) -> Boolean = { false },
) : FileSource {
    constructor(roots: List<File>, enricher: MetaEnricher? = null, trashed: (File) -> Boolean = { false }) :
        this({ roots }, enricher, trashed)

    private val canonicalRoots get() = roots().map { it.canonicalFile }

    private fun resolve(id: String): File? {
        if (id.isEmpty()) return null
        // Index ids are looked up fresh every time: a remembered path could by now name a different file.
        val f = File(if (id.startsWith(STABLE_ID_PREFIX)) enricher?.pathOf(id) ?: return null else id)
        val canon = runCatching { f.canonicalFile }.getOrNull() ?: return null
        val inside = canonicalRoots.any { canon == it || canon.path.startsWith(it.path + File.separator) }
        return if (inside) canon else null
    }

    override fun resolveFile(id: String): File? = resolve(id)?.takeIf { it.isFile }

    override fun resolveDirectory(id: String): File? = resolve(id)?.takeIf { it.isDirectory }

    override fun stat(id: String, withMeta: Boolean): FileEntry? {
        val f = resolve(id) ?: return null
        val attrs = readAttrs(f) ?: return null
        val meta = if (attrs.isDirectory || !withMeta) null else enricher?.enrich(f.parentFile ?: f)?.get(f.path)
        return toEntry(f, attrs.isDirectory, attrs.size(), attrs.lastModifiedTime().toMillis(), meta)
    }

    override fun listing(id: String): DirListing? {
        val dir = resolve(id) ?: return null
        if (!dir.isDirectory) return null
        val t0 = System.nanoTime()
        val meta = enricher?.enrich(dir) ?: emptyMap()
        val indexMs = (System.nanoTime() - t0) / 1_000_000
        return object : DirListing {
            override val indexed: List<FileEntry> = meta.mapNotNull { (path, m) ->
                if (isHidden(path.substringAfterLast('/'))) null
                else if (m.isDirectory && trashed(File(path))) null
                else if (m.isDirectory) toEntry(File(path), true, 0, maxOf(m.modifiedMs, 0), m)
                else if (m.size >= 0 && m.modifiedMs >= 0) toEntry(File(path), false, m.size, m.modifiedMs, m)
                else null
            }

            override fun complete() = walk(dir, meta, indexMs)
        }
    }

    override fun tree(id: String): Sequence<List<FileEntry>>? {
        val top = resolve(id)?.takeIf { it.isDirectory } ?: return null
        return sequence {
            val pending = ArrayDeque(listOf(top))
            while (pending.isNotEmpty()) {
                val dir = pending.removeFirst()
                // One folder that cannot be read would make the copy silently incomplete.
                val entries = checkNotNull(listing(dir.path)?.complete()) { "cannot read ${dir.name}" }
                for (e in entries) {
                    if (e.kind != FileKind.FILE_KIND_DIRECTORY) continue
                    val child = File(dir, e.name)
                    if (!java.nio.file.Files.isSymbolicLink(child.toPath())) pending.addLast(child)
                }
                yield(entries.map { it.copy(parent = dir.path) })
            }
        }
    }

    override fun search(query: String, scope: String, kinds: Set<FileKind>, filter: SearchFilter): Sequence<List<FileEntry>>? {
        val tops = if (scope.isEmpty()) canonicalRoots else listOf(resolveDirectory(scope) ?: return null)
        return sequence {
            var batch = ArrayList<FileEntry>()
            var sent = System.nanoTime()
            val seen = HashSet<String>()
            for (top in tops) {
                for ((path, m) in enricher?.search(query, top, kinds, filter).orEmpty()) {
                    if (!path.startsWith(top.path + File.separator)) continue
                    if (path.substring(top.path.length + 1).split(File.separatorChar).any(::isHidden)) continue
                    val file = File(path)
                    if (!file.name.contains(query, ignoreCase = true)) continue
                    val within = path.substring(top.path.length + 1).substringBeforeLast('/', "")
                    if (!filter.matchesFolder(within)) continue
                    val entry = when {
                        // The index keeps rows for folders that are gone.
                        m.isDirectory && (trashed(file) || !file.isDirectory) -> continue
                        m.isDirectory -> toEntry(file, true, 0, maxOf(m.modifiedMs, 0), m)
                        m.size >= 0 && m.modifiedMs >= 0 -> toEntry(file, false, m.size, m.modifiedMs, m)
                        else -> continue        // not scanned yet: the walk finds it
                    }
                    if (kinds.isNotEmpty() && entry.kind !in kinds) continue
                    if (!filter.isEmpty && (m.isDirectory || !filter.matches(m.size, m.modifiedMs))) continue
                    if (!seen.add(path)) continue
                    batch.add(entry.copy(parent = file.parent ?: ""))
                    if (batch.size >= SEARCH_BATCH) {
                        yield(batch)
                        batch = ArrayList()
                        sent = System.nanoTime()
                    }
                }
            }
            if (batch.isNotEmpty()) {
                yield(batch)
                batch = ArrayList()
                sent = System.nanoTime()
            }
            if (query.isEmpty() && filter.isEmpty && seen.isNotEmpty()) return@sequence

            // What the index does not have: `.nomedia` folders, files it has not scanned yet.
            val pending = ArrayDeque(tops)
            while (pending.isNotEmpty()) {
                val dir = pending.removeFirst()
                for (name in dir.list().orEmpty()) {
                    if (isHidden(name) || (query.isEmpty() && name.startsWith("."))) continue
                    val file = File(dir, name)
                    val matches = name.contains(query, ignoreCase = true) && file.path !in seen
                    val a = readAttrs(file, java.nio.file.LinkOption.NOFOLLOW_LINKS) ?: continue
                    if (a.isSymbolicLink) continue
                    if (a.isDirectory) {
                        if (trashed(file)) continue
                        pending.addLast(file)
                    }
                    if (!matches) continue
                    // Collections are made of files.
                    if (!filter.isEmpty && (a.isDirectory || !filter.matches(a.size(), a.lastModifiedTime().toMillis()) ||
                            !filter.matchesFolder(below(dir, tops)))
                    ) continue
                    val entry = toEntry(file, a.isDirectory, a.size(), a.lastModifiedTime().toMillis(), null)
                    if (kinds.isEmpty() || entry.kind in kinds) batch.add(entry.copy(parent = dir.path))
                }
                val quietMs = (System.nanoTime() - sent) / 1_000_000
                if (batch.size >= SEARCH_BATCH || (batch.isNotEmpty() && quietMs > 150) || quietMs > 1000) {
                    yield(batch)
                    batch = ArrayList()
                    sent = System.nanoTime()
                }
            }
            if (batch.isNotEmpty()) yield(batch)
        }
    }

    /** The path of [dir] below whichever of [tops] holds it. */
    private fun below(dir: File, tops: List<File>): String =
        tops.first { dir == it || dir.path.startsWith(it.path + File.separator) }.let { dir.path.removePrefix(it.path).trimStart('/') }

    override fun storage(id: String): Sequence<StorageReport>? {
        val top = resolve(id)?.takeIf { it.isDirectory } ?: return null
        return sequence {
            class Sum { var bytes = 0L; var count = 0 }
            val kinds = HashMap<FileKind, Sum>()
            val all = Sum()
            val folders = LinkedHashMap<File, Sum>()
            val files = ArrayList<StorageItem>()
            // Each pending folder with the child of `top` its files are counted under (null: `top` itself).
            val pending = ArrayDeque<Pair<File, File?>>()
            pending.addLast(top to null)
            var sent = System.nanoTime()

            fun report(done: Boolean): StorageReport {
                val largest = files.sortedByDescending { it.bytes }
                val rest = largest.drop(STORAGE_FILES)
                var items = folders.map { (dir, sum) ->
                    StorageItem(
                        id = dir.path, name = dir.name, folder = true, bytes = sum.bytes, file_count = sum.count,
                        kind = FileKind.FILE_KIND_DIRECTORY,
                    )
                } + largest.take(STORAGE_FILES)
                if (rest.isNotEmpty()) {
                    items = items + StorageItem(name = "${rest.size} smaller files", bytes = rest.sumOf { it.bytes }, file_count = rest.size)
                }
                return StorageReport(
                    items = items.sortedByDescending { it.bytes },
                    kinds = kinds.map { (k, s) -> KindTotal(kind = k, bytes = s.bytes, file_count = s.count) }
                        .sortedByDescending { it.bytes },
                    total_bytes = all.bytes, file_count = all.count, done = done,
                )
            }

            while (pending.isNotEmpty()) {
                val (dir, under) = pending.removeFirst()
                for (name in dir.list().orEmpty()) {
                    if (isHidden(name)) continue
                    val file = File(dir, name)
                    val a = readAttrs(file, java.nio.file.LinkOption.NOFOLLOW_LINKS) ?: continue
                    if (a.isSymbolicLink) continue
                    if (a.isDirectory) {
                        if (trashed(file)) continue
                        if (under == null) folders.getOrPut(file) { Sum() }
                        pending.addLast(file to (under ?: file))
                        continue
                    }
                    val kind = kindOf(name, guessMime(name))
                    for (sum in listOfNotNull(all, kinds.getOrPut(kind) { Sum() }, under?.let { folders.getValue(it) })) {
                        sum.bytes += a.size()
                        sum.count++
                    }
                    if (under == null) files += StorageItem(id = file.path, name = name, bytes = a.size(), file_count = 1, kind = kind)
                }
                // A big phone takes the best part of a minute: show how far it has got.
                if (System.nanoTime() - sent > STORAGE_EVERY_NS) {
                    yield(report(false))
                    sent = System.nanoTime()
                }
            }
            yield(report(true))
        }
    }

    private fun walk(dir: File, meta: Map<String, MediaMeta>, indexMs: Long): List<FileEntry>? {
        val t1 = System.nanoTime()
        val names = dir.list() ?: return null
        val t2 = System.nanoTime()
        var statted = 0
        val out = ArrayList<FileEntry>(names.size)
        for (name in names) {
            if (isHidden(name)) continue
            val f = File(dir, name)
            val m = meta[f.path]
            if (m != null && !m.isDirectory && m.size >= 0 && m.modifiedMs >= 0) {
                out += toEntry(f, false, m.size, m.modifiedMs, m)        // index hit: no stat
            } else {
                statted++
                val a = readAttrs(f) ?: continue
                if (a.isDirectory && trashed(f)) continue
                out += toEntry(f, a.isDirectory, a.size(), a.lastModifiedTime().toMillis(), m)
            }
        }
        val t3 = System.nanoTime()
        timing = "list ${names.size}: index=${indexMs}ms readdir=${(t2 - t1) / 1_000_000}ms " +
            "entries=${(t3 - t2) / 1_000_000}ms (index hits ${names.size - statted}, stat ${statted})"
        onTiming?.invoke(timing)
        return out
    }

    @Volatile var timing: String = ""
        private set
    var onTiming: ((String) -> Unit)? = null

    private fun readAttrs(f: File, vararg options: java.nio.file.LinkOption): java.nio.file.attribute.BasicFileAttributes? = try {
        java.nio.file.Files.readAttributes(f.toPath(), java.nio.file.attribute.BasicFileAttributes::class.java, *options)
    } catch (e: java.io.IOException) { null }

    private fun toEntry(f: File, isDir: Boolean, rawSize: Long, mtime0: Long, meta: MediaMeta?): FileEntry {
        val size = if (isDir) 0L else rawSize
        val mime = if (isDir) "" else meta?.mime?.takeIf { it.isNotEmpty() } ?: guessMime(f.name)
        val kind = if (isDir) FileKind.FILE_KIND_DIRECTORY else kindOf(f.name, mime)
        val mtime = mtime0 / 1000 * 1000
        // Empty files (e.g. aborted camera recordings, `.temp-*.mp4`) can never be thumbnailed.
        val thumbable = size > 0 && (kind == FileKind.FILE_KIND_IMAGE || kind == FileKind.FILE_KIND_VIDEO)
        return FileEntry(
            id = meta?.stableId?.takeIf { !isDir && it.isNotEmpty() } ?: f.path,
            name = f.name,
            kind = kind,
            size = size.toULongOrZero(),
            modified_ms = mtime,
            mime = mime,
            width = meta?.width ?: 0,
            height = meta?.height ?: 0,
            orientation = meta?.orientation ?: 0,
            duration_ms = (meta?.durationMs ?: 0).toULongOrZero(),
            thumb_version = if (thumbable) thumbVersion(mtime, size) else "",
            taken_ms = maxOf(meta?.takenMs ?: 0, 0),
        )
    }

    companion object {
        private const val SEARCH_BATCH = 200
        private const val STORAGE_FILES = 100
        private const val STORAGE_EVERY_NS = 500_000_000L

        /** Trashed files and half-received uploads are not part of a folder's contents. */
        fun isHidden(name: String): Boolean =
            name == Trash.DIRECTORY || name.startsWith(".trashed-") || name.startsWith(Uploads.PREFIX)

        fun thumbVersion(mtime: Long, size: Long): String = "%x-%x".format(mtime, size)

        fun guessMime(name: String): String =
            URLConnection.guessContentTypeFromName(name) ?: when (name.substringAfterLast('.', "").lowercase()) {
                "heic", "heif" -> "image/heic"
                "webp" -> "image/webp"
                "avif" -> "image/avif"
                "dng" -> "image/x-adobe-dng"
                "mkv" -> "video/x-matroska"
                "webm" -> "video/webm"
                "mp4", "m4v" -> "video/mp4"
                "mov" -> "video/quicktime"
                "3gp" -> "video/3gpp"
                "opus", "ogg" -> "audio/ogg"
                "m4a" -> "audio/mp4"
                "mp3" -> "audio/mpeg"
                "apk" -> "application/vnd.android.package-archive"
                else -> "application/octet-stream"
            }

        fun kindOf(name: String, mime: String): FileKind = when {
            mime.startsWith("image/") -> FileKind.FILE_KIND_IMAGE
            mime.startsWith("video/") -> FileKind.FILE_KIND_VIDEO
            mime.startsWith("audio/") -> FileKind.FILE_KIND_AUDIO
            name.endsWith(".apk", true) -> FileKind.FILE_KIND_APK
            mime == "application/pdf" || mime.startsWith("text/") ||
                name.substringAfterLast('.', "").lowercase() in DOC_EXT -> FileKind.FILE_KIND_DOCUMENT
            name.substringAfterLast('.', "").lowercase() in ARCHIVE_EXT -> FileKind.FILE_KIND_ARCHIVE
            else -> FileKind.FILE_KIND_OTHER
        }

        private val DOC_EXT = setOf("pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "md", "odt")
        private val ARCHIVE_EXT = setOf("zip", "rar", "7z", "tar", "gz", "bz2", "xz")
    }
}

internal fun Long.toULongOrZero(): Long = if (this < 0) 0 else this

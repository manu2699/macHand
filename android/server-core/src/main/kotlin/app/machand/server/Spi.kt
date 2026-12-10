package app.machand.server

import app.andmac.proto.DeviceInfo
import app.andmac.proto.FileEntry
import app.andmac.proto.FileInfo
import app.andmac.proto.FileKind
import app.andmac.proto.StorageReport
import app.andmac.proto.Volume
import java.io.File

/** Phone-side file access. Implemented by [FsFileSource]; Android adds MediaStore enrichment. */
interface FileSource {
    /** Null if the id does not exist or lies outside the exposed roots. */
    /** [withMeta] = false skips index enrichment (cheap; used by the thumbnail path). */
    fun stat(id: String, withMeta: Boolean = true): FileEntry?

    /** Opens a directory for listing; null if not a readable directory in the exposed roots. */
    fun listing(id: String): DirListing?

    /** Unsorted entries of a directory; null if not a readable directory in the exposed roots. */
    fun list(id: String): List<FileEntry>? = listing(id)?.complete()

    /** Everything under a folder, one list per directory with `parent` set, folders before what is in them. */
    fun tree(id: String): Sequence<List<FileEntry>>?

    /**
     * Items whose name contains [query] under [scope] (empty = all storage), of [kinds] (empty = any), with `parent`
     * set: first what the index knows, then what only a directory walk finds. An empty batch is a sign of life.
     * An empty [query] with an empty [filter] asks for the whole library, and walks only if the index has nothing.
     * Null if [scope] is not a folder.
     */
    fun search(query: String, scope: String, kinds: Set<FileKind>, filter: SearchFilter = SearchFilter()): Sequence<List<FileEntry>>?

    /** What [id] and everything under it takes, as it is added up; null if it is not a folder. */
    fun storage(id: String): Sequence<StorageReport>?

    /** The real file behind [id] for ranged reads; null if missing, a directory, or outside roots. */
    fun resolveFile(id: String): File?

    /** The directory behind [id]; null if missing, not a directory, or outside roots. */
    fun resolveDirectory(id: String): File?
}

/** What a smart collection asks beyond name and kind; the default asks nothing. */
data class SearchFilter(
    val minSize: Long = 0,
    /** 0 = any age. */
    val modifiedBeforeMs: Long = 0,
    /** Inside a folder with one of these names, at any depth below the searched folder (case ignored). */
    val folders: List<String> = emptyList(),
) {
    val isEmpty: Boolean get() = minSize <= 0 && modifiedBeforeMs <= 0 && folders.isEmpty()

    fun matches(size: Long, modifiedMs: Long): Boolean =
        size >= minSize && (modifiedBeforeMs <= 0 || modifiedMs < modifiedBeforeMs)

    /** [relative] is the path of the folder holding the file, below the searched one. */
    fun matchesFolder(relative: String): Boolean = folders.isEmpty() ||
        relative.split('/').any { part -> folders.any { it.equals(part, ignoreCase = true) } }
}

/** A directory listing in two steps: what the index knows (fast), then the real directory contents. */
interface DirListing {
    /** Entries from the index alone, without touching the file system. Possibly incomplete or stale. */
    val indexed: List<FileEntry>

    /** The authoritative entries (directory walk); null if the directory cannot be read. */
    fun complete(): List<FileEntry>?
}

/** Produces a JPEG thumbnail with long edge <= [maxEdge], or null if the file has none. */
interface ThumbGenerator {
    fun generate(file: File, entry: FileEntry, maxEdge: Int): ByteArray?

    /** T1: embedded EXIF/HEIF thumbnail bytes as stored (no decode), or null if the file has none. */
    fun embedded(file: File): ByteArray? = null
}

/** What one file says about itself (camera, dimensions, tags). `id` is filled in by the server. */
fun interface InfoProvider {
    fun info(file: File): FileInfo
}

interface DeviceProvider {
    fun info(): DeviceInfo
    fun volumes(): List<Volume>

    /** 1-100, or 0 when unknown. An idle phone reads it from the sticky battery broadcast, with no receiver (008). */
    fun batteryPercent(): Int = info().battery_percent
}

/** Optional per-directory metadata (dimensions, duration, orientation) from MediaStore/EXIF. */
data class MediaMeta(
    val width: Int = 0,
    val height: Int = 0,
    val orientation: Int = 0,
    val durationMs: Long = 0,
    val mime: String = "",
    /** From the index when known; lets listing skip a per-file stat. -1 = unknown. */
    val size: Long = -1,
    val modifiedMs: Long = -1,
    /** Opaque id that survives rename and move ([STABLE_ID_PREFIX]...); empty = identify by path. */
    val stableId: String = "",
    val isDirectory: Boolean = false,
    /** When the photo or video was taken, if known. */
    val takenMs: Long = 0,
)

/** The platform's own trash for media (004). */
interface SystemTrash {
    /** Moves a media file to the system trash and returns how to restore it; null if this is not media. */
    fun trash(file: File): String?

    fun list(): List<TrashedFile>

    /** Puts it back; returns where it is now. */
    fun restore(trashId: String): File

    /** Removes it for good. Throws, deleting nothing, unless it is still in the trash. */
    fun delete(trashId: String)
}

data class TrashedFile(
    val trashId: String, val name: String, val originalPath: String, val size: Long, val expiresMs: Long,
    val folder: Boolean = false,
    val fileCount: Int = 0,
)

/** Ids are either absolute paths (directories, unindexed files) or index ids with this prefix (005). */
const val STABLE_ID_PREFIX = "m:"

interface MetaEnricher {
    /** Metadata for files directly inside [dir], keyed by absolute path, for whatever the index knows. */
    fun enrich(dir: File): Map<String, MediaMeta>

    /** Current path of a [MediaMeta.stableId]; null if it no longer exists. */
    fun pathOf(stableId: String): String? = null

    /** Indexed items under [under] whose name contains [query], newest first, with their absolute paths. */
    fun search(query: String, under: File, kinds: Set<FileKind>, filter: SearchFilter = SearchFilter()):
        List<Pair<String, MediaMeta>> = emptyList()
}

/**
 * The owner's "File sharing" switch (on by default). While off, the server refuses every file route; the app flips
 * it and open event streams tell the Mac at once.
 */
class FileSharingSwitch(initial: Boolean = true) {
    @Volatile var on: Boolean = initial
        private set
    private val listeners = java.util.concurrent.CopyOnWriteArrayList<(Boolean) -> Unit>()

    fun set(value: Boolean) {
        if (on == value) return
        on = value
        listeners.forEach { it(value) }
    }

    fun subscribe(listener: (Boolean) -> Unit): AutoCloseable {
        listeners += listener
        return AutoCloseable { listeners -= listener }
    }
}

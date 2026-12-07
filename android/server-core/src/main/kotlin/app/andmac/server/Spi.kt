package app.andmac.server

import app.andmac.proto.DeviceInfo
import app.andmac.proto.FileEntry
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

    /** The real file behind [id] for ranged reads; null if missing, a directory, or outside roots. */
    fun resolveFile(id: String): File?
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

interface DeviceProvider {
    fun info(): DeviceInfo
    fun volumes(): List<Volume>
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
)

/** Ids are either absolute paths (directories, unindexed files) or index ids with this prefix (005). */
const val STABLE_ID_PREFIX = "m:"

interface MetaEnricher {
    /** Metadata for files directly inside [dir], keyed by absolute path, for whatever the index knows. */
    fun enrich(dir: File): Map<String, MediaMeta>

    /** Current path of a [MediaMeta.stableId]; null if it no longer exists. */
    fun pathOf(stableId: String): String? = null
}

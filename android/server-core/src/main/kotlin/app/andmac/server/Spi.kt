package app.andmac.server

import app.andmac.proto.DeviceInfo
import app.andmac.proto.FileEntry
import app.andmac.proto.Volume
import java.io.File

/** Phone-side file access. Implemented by [FsFileSource]; Android adds MediaStore enrichment. */
interface FileSource {
    /** Null if the id does not exist or lies outside the exposed roots. */
    fun stat(id: String): FileEntry?

    /** Unsorted entries of a directory; null if not a readable directory in the exposed roots. */
    fun list(id: String): List<FileEntry>?

    /** The real file behind [id] for ranged reads; null if missing, a directory, or outside roots. */
    fun resolveFile(id: String): File?
}

/** Produces a JPEG thumbnail with long edge <= [maxEdge], or null if the file has none. */
fun interface ThumbGenerator {
    fun generate(file: File, entry: FileEntry, maxEdge: Int): ByteArray?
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
)

fun interface MetaEnricher {
    /** Returns metadata keyed by absolute file path for any files it knows about. */
    fun enrich(dir: File, files: List<File>): Map<String, MediaMeta>
}

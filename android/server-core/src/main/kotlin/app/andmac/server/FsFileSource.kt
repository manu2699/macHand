package app.andmac.server

import app.andmac.proto.FileEntry
import app.andmac.proto.FileKind
import java.io.File
import java.net.URLConnection

/**
 * [FileSource] over java.io.File, confined to [roots] (canonical-path check defeats `..` and symlink
 * escapes). On Android with All files access this sees all shared storage.
 */
class FsFileSource(
    private val roots: List<File>,
    private val enricher: MetaEnricher? = null,
) : FileSource {
    private val canonicalRoots = roots.map { it.canonicalFile }

    private fun resolve(id: String): File? {
        if (id.isEmpty()) return null
        val f = File(id)
        val canon = runCatching { f.canonicalFile }.getOrNull() ?: return null
        val inside = canonicalRoots.any { canon == it || canon.path.startsWith(it.path + File.separator) }
        return if (inside) canon else null
    }

    override fun resolveFile(id: String): File? = resolve(id)?.takeIf { it.isFile }

    override fun stat(id: String): FileEntry? {
        val f = resolve(id) ?: return null
        if (!f.exists()) return null
        return toEntry(f, enricher?.enrich(f.parentFile ?: f, listOf(f))?.get(f.path))
    }

    override fun list(id: String): List<FileEntry>? {
        val dir = resolve(id) ?: return null
        if (!dir.isDirectory) return null
        val children = dir.listFiles() ?: return null
        val meta = enricher?.enrich(dir, children.filter { it.isFile }) ?: emptyMap()
        return children.map { toEntry(it, meta[it.path]) }
    }

    private fun toEntry(f: File, meta: MediaMeta?): FileEntry {
        val isDir = f.isDirectory
        val size = if (isDir) 0L else f.length()
        val mtime = f.lastModified()
        val mime = if (isDir) "" else meta?.mime?.takeIf { it.isNotEmpty() } ?: guessMime(f.name)
        val kind = if (isDir) FileKind.FILE_KIND_DIRECTORY else kindOf(f.name, mime)
        val thumbable = kind == FileKind.FILE_KIND_IMAGE || kind == FileKind.FILE_KIND_VIDEO
        return FileEntry(
            id = f.path,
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
        )
    }

    companion object {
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

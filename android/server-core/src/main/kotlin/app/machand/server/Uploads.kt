package app.machand.server

import app.andmac.proto.UploadResult
import io.ktor.utils.io.ByteReadChannel
import io.ktor.utils.io.readAvailable
import java.io.File
import java.io.RandomAccessFile
import java.nio.file.Files
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap

/**
 * Mac → phone (001, 004): bytes go to a hidden temp file beside the destination; once complete and matching the
 * sender's SHA-256 it gets its modification time, is renamed into place and handed to the media scanner.
 */
class Uploads(private val trash: Trash, private val scan: (File) -> Unit = {}) {
    class Conflict(val offset: Long) : Exception()
    class Corrupt : Exception("checksum mismatch")

    private val busy = ConcurrentHashMap.newKeySet<String>()
    private val finished = ConcurrentHashMap<String, UploadResult>()

    fun finished(uploadId: String): UploadResult? = finished[uploadId]

    fun part(dir: File, uploadId: String): File {
        require(uploadId.matches(Regex("[A-Za-z0-9-]{8,64}"))) { "bad upload id" }
        return File(dir, "$PREFIX$uploadId.part")
    }

    /** Bytes received so far; [size] once the upload is complete and in place. */
    fun offset(dir: File, uploadId: String, size: Long?): Long =
        if (size != null && finished.containsKey(uploadId)) size else part(dir, uploadId).length()

    fun abort(dir: File, uploadId: String) {
        part(dir, uploadId).delete()
    }

    /** Appends [body] at [start]. Returns the length now on disk (kept if the connection drops). */
    suspend fun append(dir: File, uploadId: String, start: Long, size: Long, body: ByteReadChannel, progress: (Long) -> Unit = {}): Long {
        val part = part(dir, uploadId)
        // A dropped request may still be draining when the sender is back.
        if (!busy.add(part.path)) throw Conflict(part.length())
        try {
            if (start != part.length() || start > size) throw Conflict(part.length())
            RandomAccessFile(part, "rw").use { out ->
                out.seek(start)
                val buffer = ByteArray(1 shl 18)
                var at = start
                while (true) {
                    val n = body.readAvailable(buffer, 0, buffer.size)
                    if (n < 0) break
                    require(at + n <= size) { "more bytes than announced" }
                    out.write(buffer, 0, n)
                    at += n
                    progress(at)
                }
                return at
            }
        } finally {
            busy.remove(part.path)
        }
    }

    /** Verifies the complete part and moves it into place according to [conflict]. */
    @Synchronized fun finish(dir: File, uploadId: String, name: String, sha256: String, modifiedMs: Long, conflict: String): UploadResult {
        require(isFileName(name)) { "bad file name" }
        val part = part(dir, uploadId)
        val actual = MessageDigest.getInstance("SHA-256").let { digest ->
            part.inputStream().use { input ->
                val buffer = ByteArray(1 shl 18)
                while (true) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    digest.update(buffer, 0, n)
                }
            }
            digest.digest().joinToString("") { "%02x".format(it) }
        }
        if (!actual.equals(sha256, ignoreCase = true)) {
            part.delete()
            throw Corrupt()
        }
        var target = File(dir, name)
        if (target.exists()) {
            when (conflict) {
                "skip" -> {
                    part.delete()
                    return UploadResult(path = target.path, skipped = true, modified_ms = target.lastModified())
                }
                // Replacing never destroys: the old file goes to the trash first.
                "replace" -> trash.trash(target)
                else -> target = Trash.freeName(target)
            }
        }
        if (modifiedMs > 0) part.setLastModified(modifiedMs)
        Files.move(part.toPath(), target.toPath())
        scan(target)
        return UploadResult(path = target.path, modified_ms = target.lastModified()).also { finished[uploadId] = it }
    }

    companion object {
        const val PREFIX = ".andmac-upload-"

        fun isFileName(name: String): Boolean =
            name.isNotEmpty() && name != "." && name != ".." && '/' !in name && '\u0000' !in name &&
                name.toByteArray().size <= 255 && !FsFileSource.isHidden(name)
    }
}

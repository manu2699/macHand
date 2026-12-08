package app.machand.companion

import android.content.ContentResolver
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Bundle
import android.provider.MediaStore
import android.provider.MediaStore.Files.FileColumns
import app.machand.server.SystemTrash
import app.machand.server.TrashedFile
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * 004: images, video and audio use MediaStore's own trash (`IS_TRASHED`: 30-day auto-purge, restorable on the
 * phone). The file stays in its folder, renamed to `.trashed-<expiry>-<name>`. Documents and other files that
 * some app trashed this way are listed, restored and deleted too: they take storage like the rest.
 */
class MediaStoreTrash(context: Context) : SystemTrash {
    private val resolver = context.contentResolver
    private val files = MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL)

    /** Only media goes into the system trash from here; everything else goes to our own folder (004). */
    override fun trash(file: File): String? {
        val (volume, type, row) = resolver.query(
            files, arrayOf(FileColumns.VOLUME_NAME, FileColumns.MEDIA_TYPE, FileColumns._ID),
            "${FileColumns.DATA} = ?", arrayOf(file.path), null,
        )?.use { if (it.moveToFirst()) Triple(it.getString(0), it.getInt(1), it.getLong(2)) else null } ?: return null
        if (type !in MEDIA) return null
        val uri = itemUri(volume, type, row)
        val rows = resolver.update(uri, trashed(true), null)
        check(rows == 1 && !file.exists()) { "the phone did not move it to the trash" }
        return "s:$volume:$type:$row"
    }

    override fun list(): List<TrashedFile> {
        val query = Bundle().apply {
            putInt(MediaStore.QUERY_ARG_MATCH_TRASHED, MediaStore.MATCH_ONLY)
        }
        val columns = arrayOf(
            FileColumns.VOLUME_NAME, FileColumns.MEDIA_TYPE, FileColumns._ID, FileColumns.DATA,
            FileColumns.SIZE, FileColumns.DATE_EXPIRES, "format",
        )
        val out = ArrayList<TrashedFile>()
        resolver.query(files, columns, query, null)?.use { c ->
            while (c.moveToNext()) {
                val path = File(c.getString(3) ?: continue)
                if (isSamsungBin(path.path) || c.getInt(6) == FORMAT_FOLDER || path.isDirectory) continue
                val name = path.name.replaceFirst(Regex("^\\.trashed-\\d+-"), "")
                out += TrashedFile(
                    trashId = "s:${c.getString(0)}:${c.getInt(1)}:${c.getLong(2)}", name = name,
                    originalPath = File(path.parentFile, name).path, size = c.getLong(4), expiresMs = c.getLong(5) * 1000,
                )
            }
        }
        return out
    }

    override fun restore(trashId: String): File {
        val uri = uriOf(trashId)
        val include = Bundle().apply { putInt(MediaStore.QUERY_ARG_MATCH_TRASHED, MediaStore.MATCH_INCLUDE) }
        check(resolver.update(uri, trashed(false), include) == 1) { "no longer in the trash" }
        val path = resolver.query(uri, arrayOf(FileColumns.DATA), include, null)
            ?.use { if (it.moveToFirst()) it.getString(0) else null }
        return File(checkNotNull(path) { "restored, but the phone does not say where" })
    }

    override fun delete(trashId: String) {
        val uri = uriOf(trashId)
        // A file restored since it was listed must never be deleted. MATCH_ONLY does not do that: MediaProvider
        // ignores it for a single-item uri (seen on Android 17), so IS_TRASHED is checked, and is also part of
        // the delete's own condition.
        val args = Bundle().apply {
            putInt(MediaStore.QUERY_ARG_MATCH_TRASHED, MediaStore.MATCH_INCLUDE)
            putString(ContentResolver.QUERY_ARG_SQL_SELECTION, "${MediaStore.MediaColumns.IS_TRASHED} = 1")
        }
        val path = resolver.query(uri, arrayOf(FileColumns.DATA, FileColumns.IS_TRASHED), args, null)
            ?.use { if (it.moveToFirst() && it.getInt(1) == 1) it.getString(0) else null }
        check(path != null) { "no longer in the trash" }
        check(!isSamsungBin(path)) { "this belongs to the Samsung Recycle bin" }
        check(resolver.delete(uri, args) == 1) { "the phone did not delete it" }
    }

    private fun uriOf(trashId: String): Uri {
        val parts = trashId.split(':')
        require(parts.size == 4 && parts[0] == "s") { "unknown trash id" }
        return itemUri(parts[1], parts[2].toInt(), parts[3].toLong())
    }

    /** Samsung Gallery's own bin. Only Gallery knows where those files came from, so we never touch them. */
    private fun isSamsungBin(path: String) = "/.trash-storage/" in path || "/Android/.Trash/" in path

    private fun trashed(value: Boolean) =
        ContentValues().apply { put(MediaStore.MediaColumns.IS_TRASHED, if (value) 1 else 0) }

    private fun itemUri(volume: String, type: Int, row: Long): Uri {
        val collection = when (type) {
            FileColumns.MEDIA_TYPE_IMAGE -> MediaStore.Images.Media.getContentUri(volume)
            FileColumns.MEDIA_TYPE_VIDEO -> MediaStore.Video.Media.getContentUri(volume)
            FileColumns.MEDIA_TYPE_AUDIO -> MediaStore.Audio.Media.getContentUri(volume)
            else -> MediaStore.Files.getContentUri(volume)
        }
        return ContentUris.withAppendedId(collection, row)
    }

    private companion object {
        val MEDIA = setOf(FileColumns.MEDIA_TYPE_IMAGE, FileColumns.MEDIA_TYPE_VIDEO, FileColumns.MEDIA_TYPE_AUDIO)
        /** MTP object format of a directory row. */
        const val FORMAT_FOLDER = 0x3001
    }
}

/** Tells MediaStore a path appeared or went away, and waits, so galleries are up to date when we answer. */
fun scanNow(context: Context, file: File) {
    val done = CountDownLatch(1)
    MediaScannerConnection.scanFile(context, arrayOf(file.path), null) { _, _ -> done.countDown() }
    done.await(10, TimeUnit.SECONDS)
}

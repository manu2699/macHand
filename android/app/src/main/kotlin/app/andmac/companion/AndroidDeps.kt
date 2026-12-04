package app.andmac.companion

import android.content.Context
import android.graphics.Bitmap
import android.media.ThumbnailUtils
import android.os.Build
import android.os.StatFs
import android.os.storage.StorageManager
import android.provider.MediaStore
import android.util.Size
import app.andmac.proto.DeviceInfo
import app.andmac.proto.FileEntry
import app.andmac.proto.FileKind
import app.andmac.proto.Volume
import app.andmac.server.DeviceProvider
import app.andmac.server.MediaMeta
import app.andmac.server.MetaEnricher
import app.andmac.server.ThumbGenerator
import java.io.ByteArrayOutputStream
import java.io.File

/** T2 generation via the platform's thumbnail utilities (handles HEIC, EXIF rotation, video frames). */
class AndroidThumbGenerator : ThumbGenerator {
    override fun generate(file: File, entry: FileEntry, maxEdge: Int): ByteArray? {
        val size = Size(maxEdge, maxEdge)
        val bmp: Bitmap = when (entry.kind) {
            FileKind.FILE_KIND_IMAGE -> ThumbnailUtils.createImageThumbnail(file, size, null)
            FileKind.FILE_KIND_VIDEO -> ThumbnailUtils.createVideoThumbnail(file, size, null)
            else -> return null
        }
        // createImageThumbnail may return slightly larger than requested; enforce the 384 px long edge.
        val scaled = if (maxOf(bmp.width, bmp.height) > maxEdge) {
            val s = maxEdge.toFloat() / maxOf(bmp.width, bmp.height)
            Bitmap.createScaledBitmap(bmp, (bmp.width * s).toInt().coerceAtLeast(1), (bmp.height * s).toInt().coerceAtLeast(1), true)
        } else bmp
        val out = ByteArrayOutputStream(24 * 1024)
        scaled.compress(Bitmap.CompressFormat.JPEG, 75, out)
        return out.toByteArray()
    }
}

/** One MediaStore.Files query per directory listing: dimensions, duration, orientation, MIME. */
class MediaStoreEnricher(private val context: Context) : MetaEnricher {
    override fun enrich(dir: File, files: List<File>): Map<String, MediaMeta> {
        if (files.isEmpty()) return emptyMap()
        val uri = MediaStore.Files.getContentUri("external")
        val prefix = escapeLike(dir.path.trimEnd('/') + "/")
        val projection = arrayOf(
            MediaStore.Files.FileColumns.DATA, MediaStore.Files.FileColumns.WIDTH,
            MediaStore.Files.FileColumns.HEIGHT, MediaStore.Files.FileColumns.ORIENTATION,
            MediaStore.Files.FileColumns.DURATION, MediaStore.Files.FileColumns.MIME_TYPE,
        )
        val out = HashMap<String, MediaMeta>()
        runCatching {
            context.contentResolver.query(
                uri, projection,
                "${MediaStore.Files.FileColumns.DATA} LIKE ? ESCAPE '\\' AND ${MediaStore.Files.FileColumns.DATA} NOT LIKE ? ESCAPE '\\'",
                arrayOf("$prefix%", "$prefix%/%"), null,
            )?.use { c ->
                while (c.moveToNext()) {
                    out[c.getString(0)] = MediaMeta(
                        width = c.getInt(1), height = c.getInt(2), orientation = exifFromDegrees(c.getInt(3)),
                        durationMs = c.getLong(4), mime = c.getString(5) ?: "",
                    )
                }
            }
        }
        return out
    }

    private fun escapeLike(s: String) = s.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")

    /** MediaStore stores rotation degrees; the protocol uses EXIF orientation values. */
    private fun exifFromDegrees(d: Int) = when (d) { 90 -> 6; 180 -> 3; 270 -> 8; 0 -> 1; else -> 0 }

    companion object {
        /** P0 check #2: does MediaStore.Files list everything a directory walk finds (incl. .nomedia dirs)? */
        fun coverage(context: Context, root: File): String {
            val walked = root.walkTopDown().onEnter { it.canRead() }.filter { it.isFile }.map { it.path }.toList()
            val inStore = HashSet<String>()
            val prefix = escape(root.path.trimEnd('/') + "/")
            context.contentResolver.query(
                MediaStore.Files.getContentUri("external"), arrayOf(MediaStore.Files.FileColumns.DATA),
                "${MediaStore.Files.FileColumns.DATA} LIKE ? ESCAPE '\\' AND format != 12289",
                arrayOf("$prefix%"), null,
            )?.use { while (it.moveToNext()) inStore += it.getString(0) }
            val missing = walked.filter { it !in inStore }
            val nomedia = missing.count { p -> generateSequence(File(p).parentFile) { it.parentFile }
                .takeWhile { it.path.startsWith(root.path) }.any { File(it, ".nomedia").exists() } }
            return "walk=${walked.size} mediastore=${inStore.size} missing=${missing.size} " +
                "(under .nomedia: $nomedia)\nsample missing: ${missing.take(8)}"
        }

        private fun escape(s: String) = s.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")
    }
}

class AndroidDeviceProvider(private val context: Context, private val deviceId: String) : DeviceProvider {
    override fun info() = DeviceInfo(
        device_id = deviceId,
        name = Build.MODEL,
        manufacturer = Build.MANUFACTURER,
        model = Build.MODEL,
        android_release = Build.VERSION.RELEASE,
        sdk_int = Build.VERSION.SDK_INT,
        app_version = BuildConfigCompat.VERSION,
    )

    override fun volumes(): List<Volume> {
        val sm = context.getSystemService(StorageManager::class.java)
        return sm.storageVolumes.mapNotNull { v ->
            val dir = v.directory ?: return@mapNotNull null
            val stat = runCatching { StatFs(dir.path) }.getOrNull()
            Volume(
                id = if (v.isPrimary) "external_primary" else (v.uuid ?: dir.name),
                label = v.getDescription(context),
                root_path = dir.path,
                total_bytes = stat?.totalBytes ?: 0,
                free_bytes = stat?.availableBytes ?: 0,
                removable = v.isRemovable,
            )
        }
    }
}

object BuildConfigCompat { const val VERSION = "0.0.1-p0" }

package app.machand.companion

import android.content.Context
import android.graphics.Bitmap
import android.media.ThumbnailUtils
import android.os.Build
import android.os.Environment
import android.os.StatFs
import android.os.storage.StorageManager
import android.provider.MediaStore
import android.util.Size
import app.andmac.proto.DeviceInfo
import app.andmac.proto.FileEntry
import app.andmac.proto.FileKind
import app.andmac.proto.Volume
import app.machand.server.DeviceProvider
import app.machand.server.MediaMeta
import app.machand.server.MetaEnricher
import app.machand.server.STABLE_ID_PREFIX
import app.machand.server.SearchFilter
import app.machand.server.ThumbGenerator
import java.io.ByteArrayOutputStream
import java.io.File

/** T2 generation via the platform's thumbnail utilities (handles HEIC, EXIF rotation, video frames). */
class AndroidThumbGenerator(private val context: Context) : ThumbGenerator {
    /** 003 source #2: MediaProvider's own thumbnail cache (cheap when Gallery already produced it). */
    private fun viaMediaProvider(file: File, size: Size): Bitmap? = runCatching {
        val uri = MediaStore.Files.getContentUri("external")
        val id = context.contentResolver.query(
            uri, arrayOf(MediaStore.Files.FileColumns._ID), "${MediaStore.Files.FileColumns.DATA} = ?", arrayOf(file.path), null,
        )?.use { if (it.moveToFirst()) it.getLong(0) else null } ?: return null
        val item = android.content.ContentUris.withAppendedId(uri, id)
        context.contentResolver.loadThumbnail(item, size, null)
    }.getOrNull()

    /** Exif thumbnail bytes as stored. Works for JPEG; recent Samsung HEIC files expose none via public APIs. */
    override fun embedded(file: File): ByteArray? = try {
        val exif = android.media.ExifInterface(file)
        if (exif.hasThumbnail()) exif.thumbnailBytes else null
    } catch (e: Exception) { null }

    override fun generate(file: File, entry: FileEntry, maxEdge: Int): ByteArray? {
        val size = Size(maxEdge, maxEdge)
        val bmp: Bitmap = viaMediaProvider(file, size) ?: when (entry.kind) {
            // ImageDecoder with a target size uses scaled decoding (much cheaper than full decode + resize).
            FileKind.FILE_KIND_IMAGE -> try { decodeScaled(file, maxEdge) } catch (e: Throwable) {
                try { ThumbnailUtils.createImageThumbnail(file, size, null) }
                catch (e2: Throwable) { throw java.io.IOException("decode: ${e.message}; fallback: ${e2.message}") }
            }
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

private fun decodeScaled(file: File, maxEdge: Int): Bitmap =
    android.graphics.ImageDecoder.decodeBitmap(android.graphics.ImageDecoder.createSource(file)) { decoder, info, _ ->
        val s = maxEdge.toFloat() / maxOf(info.size.width, info.size.height)
        if (s < 1f) decoder.setTargetSize((info.size.width * s).toInt().coerceAtLeast(1), (info.size.height * s).toInt().coerceAtLeast(1))
        decoder.allocator = android.graphics.ImageDecoder.ALLOCATOR_SOFTWARE
    }

/**
 * One MediaStore.Files query per directory: size, mtime, dimensions, duration, orientation, MIME.
 * Primary volume uses RELATIVE_PATH equality (direct children only); other volumes fall back to `_data LIKE`.
 * NOTE: MediaStore does not index files under `.nomedia` directories (P0 check #2) - callers must still
 * stat anything the index does not return.
 */
class MediaStoreEnricher(private val context: Context) : MetaEnricher {
    override fun enrich(dir: File): Map<String, MediaMeta> {
        val uri = MediaStore.Files.getContentUri("external")
        val primary = Environment.getExternalStorageDirectory().path.trimEnd('/') + "/"
        val dirPath = dir.path.trimEnd('/') + "/"
        val (selection, args) = if (dirPath.startsWith(primary)) {
            "${MediaStore.Files.FileColumns.RELATIVE_PATH} = ? AND ${MediaStore.Files.FileColumns.VOLUME_NAME} = ?" to
                arrayOf(dirPath.removePrefix(primary), MediaStore.VOLUME_EXTERNAL_PRIMARY)
        } else {
            val prefix = escapeLike(dirPath)
            "${MediaStore.Files.FileColumns.DATA} LIKE ? ESCAPE '\\' AND ${MediaStore.Files.FileColumns.DATA} NOT LIKE ? ESCAPE '\\'" to
                arrayOf("$prefix%", "$prefix%/%")
        }
        val out = HashMap<String, MediaMeta>()
        val ids = idPrefix()   // once per listing: getVersion is a binder call
        runCatching {
            context.contentResolver.query(uri, PROJECTION, selection, args, null)?.use { c ->
                while (c.moveToNext()) {
                    val name = c.getString(0) ?: continue
                    out[dirPath + name] = meta(c, ids)
                }
            }
        }
        return out
    }

    /** The row's metadata; columns as in [PROJECTION]. */
    private fun meta(c: android.database.Cursor, ids: String) = MediaMeta(
        width = c.getInt(1), height = c.getInt(2), orientation = exifFromDegrees(c.getInt(3)),
        durationMs = c.getLong(4), mime = c.getString(5) ?: "",
        // NULL until MediaProvider has scanned a fresh file: -1 makes the lister stat it.
        size = if (c.isNull(6)) -1 else c.getLong(6),
        modifiedMs = if (c.isNull(7)) -1 else c.getLong(7) * 1000,
        stableId = ids + c.getLong(8),
        isDirectory = c.getInt(9) == FORMAT_ASSOCIATION,
        takenMs = c.getLong(10),
    )

    override fun search(query: String, under: File, kinds: Set<FileKind>, filter: SearchFilter): List<Pair<String, MediaMeta>> {
        val where = StringBuilder("${MediaStore.Files.FileColumns.DATA} LIKE ? ESCAPE '\\'")
        val args = mutableListOf(escapeLike(under.path.trimEnd('/') + "/") + "%")
        if (query.isNotEmpty()) {
            where.append(" AND ${MediaStore.Files.FileColumns.DISPLAY_NAME} LIKE ? ESCAPE '\\'")
            args += "%" + escapeLike(query) + "%"
        }
        if (filter.minSize > 0) {
            where.append(" AND ${MediaStore.Files.FileColumns.SIZE} >= ?")
            args += filter.minSize.toString()
        }
        if (filter.modifiedBeforeMs > 0) {
            where.append(" AND ${MediaStore.Files.FileColumns.DATE_MODIFIED} < ?")
            args += (filter.modifiedBeforeMs / 1000).toString()
        }
        if (filter.folders.isNotEmpty()) {
            val any = filter.folders.joinToString(" OR ") { "${MediaStore.Files.FileColumns.DATA} LIKE ? ESCAPE '\\'" }
            where.append(" AND ($any)")
            args += filter.folders.map { "%/" + escapeLike(it) + "/%" }
        }
        if (kinds == setOf(FileKind.FILE_KIND_APK)) where.append(" AND ${MediaStore.Files.FileColumns.DISPLAY_NAME} LIKE '%.apk'")
        // Narrow in the database when only media is wanted; the server checks the kind again.
        val types = kinds.mapNotNull {
            when (it) {
                FileKind.FILE_KIND_IMAGE -> MediaStore.Files.FileColumns.MEDIA_TYPE_IMAGE
                FileKind.FILE_KIND_VIDEO -> MediaStore.Files.FileColumns.MEDIA_TYPE_VIDEO
                FileKind.FILE_KIND_AUDIO -> MediaStore.Files.FileColumns.MEDIA_TYPE_AUDIO
                else -> null
            }
        }
        if (types.isNotEmpty() && types.size == kinds.size) {
            where.append(" AND ${MediaStore.Files.FileColumns.MEDIA_TYPE} IN (${types.joinToString(",")})")
        }
        val ids = idPrefix()
        val out = ArrayList<Pair<String, MediaMeta>>()
        runCatching {
            context.contentResolver.query(
                MediaStore.Files.getContentUri("external"), PROJECTION + MediaStore.Files.FileColumns.DATA,
                where.toString(), args.toTypedArray(), "${MediaStore.Files.FileColumns.DATE_MODIFIED} DESC",
            )?.use { c ->
                while (c.moveToNext()) out += (c.getString(PROJECTION.size) ?: continue) to meta(c, ids)
            }
        }
        return out
    }

    /** MediaStore ids are only meaningful while [MediaStore.getVersion] is unchanged, so it is part of the id. */
    private fun idPrefix(): String = STABLE_ID_PREFIX +
        Integer.toHexString(MediaStore.getVersion(context, MediaStore.VOLUME_EXTERNAL).hashCode()) + ":"

    override fun pathOf(stableId: String): String? {
        val prefix = idPrefix()
        if (!stableId.startsWith(prefix)) return null
        val row = stableId.removePrefix(prefix).toLongOrNull() ?: return null
        val uri = android.content.ContentUris.withAppendedId(MediaStore.Files.getContentUri("external"), row)
        return runCatching {
            context.contentResolver.query(uri, arrayOf(MediaStore.Files.FileColumns.DATA), null, null, null)
                ?.use { if (it.moveToFirst()) it.getString(0) else null }
        }.getOrNull()
    }

    private fun escapeLike(s: String) = s.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")

    /** MediaStore stores rotation degrees; the protocol uses EXIF orientation values. */
    private fun exifFromDegrees(d: Int) = when (d) { 90 -> 6; 180 -> 3; 270 -> 8; 0 -> 1; else -> 0 }

    companion object {
        /** MTP object format of a directory row. */
        private const val FORMAT_ASSOCIATION = 0x3001

        private val PROJECTION = arrayOf(
            MediaStore.Files.FileColumns.DISPLAY_NAME, MediaStore.Files.FileColumns.WIDTH,
            MediaStore.Files.FileColumns.HEIGHT, MediaStore.Files.FileColumns.ORIENTATION,
            MediaStore.Files.FileColumns.DURATION, MediaStore.Files.FileColumns.MIME_TYPE,
            MediaStore.Files.FileColumns.SIZE, MediaStore.Files.FileColumns.DATE_MODIFIED,
            MediaStore.Files.FileColumns._ID, "format", MediaStore.Files.FileColumns.DATE_TAKEN,
        )
    }
}

class AndroidDeviceProvider(private val context: Context, private val deviceId: String) : DeviceProvider {
    override fun info() = DeviceInfo(
        device_id = deviceId,
        name = deviceName(context),
        manufacturer = Build.MANUFACTURER,
        model = Build.MODEL,
        android_release = Build.VERSION.RELEASE,
        sdk_int = Build.VERSION.SDK_INT,
        app_version = BuildConfigCompat.VERSION,
        battery_percent = batteryPercent(),
    )


    /** 1-100, or 0 when the phone will not say. The sticky broadcast: nothing is registered, nothing wakes us (008). */
    override fun batteryPercent(): Int {
        val sticky = context.registerReceiver(null, android.content.IntentFilter(android.content.Intent.ACTION_BATTERY_CHANGED))
        val level = sticky?.getIntExtra(android.os.BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = sticky?.getIntExtra(android.os.BatteryManager.EXTRA_SCALE, -1) ?: -1
        return if (level >= 0 && scale > 0) (level * 100 / scale).takeIf { it in 1..100 } ?: 0 else 0
    }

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

/** Built when first asked: an idle phone never lists a folder (008). */
class LazyEnricher(factory: () -> MetaEnricher) : MetaEnricher {
    private val inner by lazy(factory)
    override fun enrich(dir: File) = inner.enrich(dir)
    override fun pathOf(stableId: String) = inner.pathOf(stableId)
    override fun search(query: String, under: File, kinds: Set<FileKind>, filter: SearchFilter) = inner.search(query, under, kinds, filter)
}

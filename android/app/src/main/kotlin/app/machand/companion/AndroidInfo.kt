package app.machand.companion

import android.graphics.BitmapFactory
import android.media.ExifInterface
import android.media.MediaMetadataRetriever
import app.andmac.proto.FileInfo
import app.andmac.proto.FileKind
import app.machand.server.FsFileSource
import app.machand.server.InfoProvider
import java.io.File
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.TimeZone

/**
 * What the file says about itself: EXIF for pictures, the container's tags for video and audio. Location is only
 * there when the owner allowed ACCESS_MEDIA_LOCATION; otherwise Android blanks it.
 */
class AndroidInfoProvider : InfoProvider {
    override fun info(file: File): FileInfo {
        val mime = FsFileSource.guessMime(file.name)
        return when (FsFileSource.kindOf(file.name, mime)) {
            FileKind.FILE_KIND_IMAGE -> picture(file)
            FileKind.FILE_KIND_VIDEO, FileKind.FILE_KIND_AUDIO -> media(file)
            else -> FileInfo()
        }
    }

    private fun picture(file: File): FileInfo {
        val exif = runCatching { ExifInterface(file) }.getOrNull()
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, bounds)
        var width = bounds.outWidth.takeIf { it > 0 } ?: exif?.getAttributeInt(ExifInterface.TAG_IMAGE_WIDTH, 0) ?: 0
        var height = bounds.outHeight.takeIf { it > 0 } ?: exif?.getAttributeInt(ExifInterface.TAG_IMAGE_LENGTH, 0) ?: 0
        // As it is shown, not as it is stored.
        if ((exif?.getAttributeInt(ExifInterface.TAG_ORIENTATION, 1) ?: 1) in 5..8) width = height.also { height = width }
        val place = FloatArray(2)
        val located = exif?.getLatLong(place) == true && (place[0] != 0f || place[1] != 0f)
        fun text(tag: String) = exif?.getAttribute(tag)?.trim()?.trimEnd('\u0000') ?: ""
        fun number(tag: String) = exif?.getAttributeDouble(tag, 0.0) ?: 0.0
        return FileInfo(
            width = width, height = height,
            taken_ms = exifTime(text(ExifInterface.TAG_DATETIME_ORIGINAL), text(ExifInterface.TAG_OFFSET_TIME_ORIGINAL)),
            camera_make = text(ExifInterface.TAG_MAKE), camera_model = text(ExifInterface.TAG_MODEL),
            lens = text("LensModel"),
            iso = exif?.getAttributeInt(ExifInterface.TAG_ISO_SPEED_RATINGS, 0) ?: 0,
            exposure_s = number(ExifInterface.TAG_EXPOSURE_TIME),
            f_number = number(ExifInterface.TAG_F_NUMBER),
            focal_mm = number(ExifInterface.TAG_FOCAL_LENGTH),
            has_location = located,
            latitude = if (located) place[0].toDouble() else 0.0,
            longitude = if (located) place[1].toDouble() else 0.0,
        )
    }

    /** EXIF writes local time, with the zone in a tag of its own; without one the phone's zone is the best guess. */
    private fun exifTime(time: String, offset: String): Long {
        if (time.isEmpty()) return 0
        val format = SimpleDateFormat("yyyy:MM:dd HH:mm:ss", Locale.US)
        format.timeZone = if (offset.isEmpty()) TimeZone.getDefault() else TimeZone.getTimeZone("GMT$offset")
        return runCatching { format.parse(time)?.time }.getOrNull()?.takeIf { it > 0 } ?: 0
    }

    private fun media(file: File): FileInfo {
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(file.path)
            fun text(key: Int) = retriever.extractMetadata(key) ?: ""
            var width = text(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH).toIntOrNull() ?: 0
            var height = text(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT).toIntOrNull() ?: 0
            val rotation = text(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION).toIntOrNull() ?: 0
            if (rotation == 90 || rotation == 270) width = height.also { height = width }
            // ISO 6709: "+12.9716+077.5946/"
            val place = Regex("([+-][0-9.]+)([+-][0-9.]+)").find(text(MediaMetadataRetriever.METADATA_KEY_LOCATION))
            val latitude = place?.groupValues?.get(1)?.toDoubleOrNull()
            val longitude = place?.groupValues?.get(2)?.toDoubleOrNull()
            FileInfo(
                width = width, height = height,
                duration_ms = text(MediaMetadataRetriever.METADATA_KEY_DURATION).toLongOrNull() ?: 0,
                taken_ms = containerTime(text(MediaMetadataRetriever.METADATA_KEY_DATE)),
                has_location = latitude != null && longitude != null && (latitude != 0.0 || longitude != 0.0),
                latitude = latitude ?: 0.0, longitude = longitude ?: 0.0,
                artist = text(MediaMetadataRetriever.METADATA_KEY_ARTIST),
                album = text(MediaMetadataRetriever.METADATA_KEY_ALBUM),
                title = text(MediaMetadataRetriever.METADATA_KEY_TITLE),
            )
        } catch (e: RuntimeException) {
            FileInfo(error = "unreadable")
        } finally {
            retriever.release()
        }
    }

    /** "20240102T030405.000Z"; recorders that do not know the date write 1904. */
    private fun containerTime(date: String): Long {
        val format = SimpleDateFormat("yyyyMMdd'T'HHmmss", Locale.US)
        format.timeZone = TimeZone.getTimeZone("UTC")
        return runCatching { format.parse(date)?.time }.getOrNull()?.takeIf { it > 0 } ?: 0
    }
}

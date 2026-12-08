package app.machand.server

import java.awt.RenderingHints
import java.awt.image.BufferedImage
import java.io.ByteArrayOutputStream
import java.io.File
import javax.imageio.IIOImage
import javax.imageio.ImageIO
import javax.imageio.ImageWriteParam

/** Desktop-JVM metadata: picture dimensions only. Android reads EXIF and container tags. */
class JvmInfoProvider : InfoProvider {
    override fun info(file: File): app.andmac.proto.FileInfo {
        ImageIO.createImageInputStream(file)?.use { input ->
            val reader = ImageIO.getImageReaders(input).asSequence().firstOrNull() ?: return app.andmac.proto.FileInfo()
            try {
                reader.input = input
                return app.andmac.proto.FileInfo(width = reader.getWidth(0), height = reader.getHeight(0))
            } finally {
                reader.dispose()
            }
        }
        return app.andmac.proto.FileInfo()
    }
}

/** Desktop-JVM thumbnail generator (ImageIO). Used by tests and the dev server; Android uses its own. */
class JvmThumbGenerator : ThumbGenerator {
    override fun generate(file: File, entry: app.andmac.proto.FileEntry, maxEdge: Int): ByteArray? {
        val src = ImageIO.read(file) ?: return null
        val scale = maxEdge.toDouble() / maxOf(src.width, src.height)
        val w = maxOf(1, (src.width * minOf(1.0, scale)).toInt())
        val h = maxOf(1, (src.height * minOf(1.0, scale)).toInt())
        val dst = BufferedImage(w, h, BufferedImage.TYPE_INT_RGB)
        val g = dst.createGraphics()
        g.setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BILINEAR)
        g.drawImage(src, 0, 0, w, h, null)
        g.dispose()
        return encodeJpeg(dst, 0.75f)
    }

    companion object {
        fun encodeJpeg(img: BufferedImage, quality: Float): ByteArray {
            val writer = ImageIO.getImageWritersByFormatName("jpeg").next()
            val param = writer.defaultWriteParam.apply {
                compressionMode = ImageWriteParam.MODE_EXPLICIT
                compressionQuality = quality
            }
            val bos = ByteArrayOutputStream()
            ImageIO.createImageOutputStream(bos).use { ios ->
                writer.output = ios
                writer.write(null, IIOImage(img, null, null), param)
            }
            writer.dispose()
            return bos.toByteArray()
        }
    }
}

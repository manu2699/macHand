package app.machand.server

import app.andmac.proto.ClipItem
import app.andmac.proto.ClipKind
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class ClipPolicyTest {
    @Test
    fun aFlaggedClipIsSensitiveWhoeverSentIt() {
        assertTrue(ClipPolicy.isSensitive(true, null))
        assertTrue(ClipPolicy.isSensitive(true, "com.example.notes"))
    }

    @Test
    fun aPasswordManagerIsSensitiveEvenWithoutTheFlag() {
        assertTrue(ClipPolicy.isSensitive(false, "com.x8bit.bitwarden"))
        assertTrue(ClipPolicy.isSensitive(false, "com.agilebits.onepassword"))
        assertTrue(ClipPolicy.isSensitive(false, "org.keepassdroid"))
    }

    @Test
    fun anOrdinaryAppIsNot() {
        assertFalse(ClipPolicy.isSensitive(false, "com.google.android.apps.messaging"))
        assertFalse(ClipPolicy.isSensitive(false, null))
    }

    @Test
    fun textLimits() {
        assertNull(ClipPolicy.refusal(ClipItem(text = "hello")))
        assertEquals("empty", ClipPolicy.refusal(ClipItem(text = "")))
        assertEquals("too large", ClipPolicy.refusal(ClipItem(text = "x".repeat(ClipPolicy.MAX_TEXT_CHARS + 1))))
        assertNull(ClipPolicy.refusal(ClipItem(text = "x".repeat(ClipPolicy.MAX_TEXT_CHARS))))
    }

    @Test
    fun imageLimitsAndTypes() {
        val png = okio.ByteString.of(*ByteArray(10))
        assertNull(ClipPolicy.refusal(ClipItem(kind = ClipKind.CLIP_KIND_IMAGE, image = png, mime = "image/png")))
        assertEquals("unsupported image", ClipPolicy.refusal(ClipItem(kind = ClipKind.CLIP_KIND_IMAGE, image = png, mime = "image/gif")))
        assertEquals("empty", ClipPolicy.refusal(ClipItem(kind = ClipKind.CLIP_KIND_IMAGE, mime = "image/png")))
        val big = okio.ByteString.of(*ByteArray(ClipPolicy.MAX_IMAGE_BYTES + 1))
        assertEquals("too large", ClipPolicy.refusal(ClipItem(kind = ClipKind.CLIP_KIND_IMAGE, image = big, mime = "image/png")))
    }

    @Test
    fun clipsMergeIntoOneEvent() {
        val a = app.andmac.proto.Event(clipboard = listOf(ClipItem(id = "1", text = "a")))
        val b = app.andmac.proto.Event(clipboard = listOf(ClipItem(id = "2", text = "b")))
        assertEquals(listOf("1", "2"), a.mergedWith(b).clipboard.map { it.id })
    }
}

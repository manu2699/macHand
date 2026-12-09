package app.machand.server

import app.andmac.proto.ClipItem
import app.andmac.proto.ClipKind
import app.andmac.proto.ClipResult
import app.andmac.proto.ClipboardState
import app.andmac.proto.Event

/** The phone's clipboard as the server sees it (007). Implemented on Android; [NoClipboard] elsewhere. */
interface ClipboardBridge {
    /** Starts sending [Event]s that carry clips the owner sent from the phone. Close to stop. */
    fun subscribe(onEvent: (Event) -> Unit): AutoCloseable

    fun state(): ClipboardState

    /** Puts a clip from the Mac on the phone's clipboard. */
    fun receive(item: ClipItem): ClipResult
}

object NoClipboard : ClipboardBridge {
    override fun subscribe(onEvent: (Event) -> Unit) = AutoCloseable { }
    override fun state() = ClipboardState()
    override fun receive(item: ClipItem) = ClipResult(ok = false, error = "off")
}

/**
 * What may cross, either way (007). Pure so it can be tested on a JVM: the Android side only supplies the facts
 * (is the clip flagged sensitive, which app is it from).
 */
object ClipPolicy {
    const val MAX_TEXT_CHARS = 1_000_000
    const val MAX_IMAGE_BYTES = 8 * 1024 * 1024

    /** Password managers: what they copy is never shared, even when they forget to flag it. */
    val passwordManagers = setOf(
        "com.x8bit.bitwarden", "com.bitwarden.authenticator", "com.agilebits.onepassword", "com.onepassword.android",
        "com.lastpass.lpandroid", "com.keepersecurity.passwordmanager", "com.dashlane", "me.proton.android.pass",
        "org.keepassdroid", "keepass2android.keepass2android", "keepass2android.keepass2android_nonet",
        "com.kunzisoft.keepass.free", "com.kunzisoft.keepass.libre", "com.enpass.android", "com.roboform.android",
        "com.google.android.apps.authenticator2", "com.authy.authy", "com.samsung.android.authfw",
        "com.samsung.android.samsungpass", "io.github.dimkarakostas.dashlane",
    )

    /** `flagged`: the clip's description carries `EXTRA_IS_SENSITIVE`. */
    fun isSensitive(flagged: Boolean, sourcePackage: String?): Boolean =
        flagged || (sourcePackage != null && sourcePackage in passwordManagers)

    /** Why the clip must not go anywhere, or null. */
    fun refusal(item: ClipItem): String? = when (item.kind) {
        ClipKind.CLIP_KIND_TEXT -> when {
            item.text.isEmpty() -> "empty"
            item.text.length > MAX_TEXT_CHARS -> "too large"
            else -> null
        }
        ClipKind.CLIP_KIND_IMAGE -> when {
            item.image.size == 0 -> "empty"
            item.image.size > MAX_IMAGE_BYTES -> "too large"
            item.mime != "image/png" && item.mime != "image/jpeg" -> "unsupported image"
            else -> null
        }
    }
}

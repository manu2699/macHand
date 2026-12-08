package app.machand.companion

import android.content.Context
import android.database.ContentObserver
import android.os.FileObserver
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import app.machand.server.ChangeSource
import java.io.File

/** A FileObserver on the folder the Mac is showing, and the media index for everything else. */
class AndroidChangeSource(private val context: Context) : ChangeSource {
    override fun watch(dir: File?, onDir: () -> Unit, onLibrary: () -> Unit): AutoCloseable {
        val files = dir?.let {
            object : FileObserver(it, MASK) {
                override fun onEvent(event: Int, path: String?) = onDir()
            }.apply { startWatching() }
        }
        val index = object : ContentObserver(Handler(Looper.getMainLooper())) {
            override fun onChange(selfChange: Boolean) = onLibrary()
        }
        context.contentResolver.registerContentObserver(MediaStore.Files.getContentUri("external"), true, index)
        return AutoCloseable {
            files?.stopWatching()
            context.contentResolver.unregisterContentObserver(index)
        }
    }

    private companion object {
        const val MASK = FileObserver.CREATE or FileObserver.DELETE or FileObserver.MOVED_FROM or
            FileObserver.MOVED_TO or FileObserver.CLOSE_WRITE or FileObserver.ATTRIB or FileObserver.DELETE_SELF
    }
}

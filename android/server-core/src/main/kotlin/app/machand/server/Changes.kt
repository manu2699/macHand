package app.machand.server

import java.io.File
import kotlin.concurrent.thread

/** Tells the server that something on the phone changed (001: events). */
interface ChangeSource {
    /**
     * Calls [onDir] when something directly inside [dir] changes (null: nothing in particular to watch) and
     * [onLibrary] when the media index changes anywhere. Close to stop.
     */
    fun watch(dir: File?, onDir: () -> Unit, onLibrary: () -> Unit): AutoCloseable
}

/** Looks again twice a second: for the desktop dev server and tests. The phone is told by the system. */
class PollingChangeSource(private val everyMs: Long = 500) : ChangeSource {
    override fun watch(dir: File?, onDir: () -> Unit, onLibrary: () -> Unit): AutoCloseable {
        if (dir == null) return AutoCloseable { }
        var seen = look(dir)
        val poller = thread(name = "andmac-watch", isDaemon = true) {
            try {
                while (true) {
                    Thread.sleep(everyMs)
                    val now = look(dir)
                    if (now != seen) {
                        seen = now
                        onDir()
                    }
                }
            } catch (stopped: InterruptedException) {
            }
        }
        return AutoCloseable { poller.interrupt() }
    }

    private fun look(dir: File): Set<String> =
        dir.listFiles().orEmpty().mapTo(HashSet()) { "${it.name}/${it.length()}/${it.lastModified()}" }
}

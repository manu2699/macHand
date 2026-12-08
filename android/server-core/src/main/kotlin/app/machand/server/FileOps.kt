package app.machand.server

import java.io.File
import java.nio.file.AtomicMoveNotSupportedException
import java.nio.file.FileAlreadyExistsException
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.StandardCopyOption
import java.security.MessageDigest
import java.util.UUID

/**
 * Rename, new folder and move within the phone. Nothing is ever overwritten: a taken name is reported, numbered,
 * skipped, or — for `replace` — the old item goes to the trash first.
 *
 * A move on one volume is a rename, so MediaStore keeps its row and the file keeps its id (005). Across volumes the
 * file is copied, verified by SHA-256 and only then removed. [changed] tells the media index about both paths.
 */
class FileOps(
    private val roots: () -> List<File>,
    private val trash: Trash,
    private val changed: (File) -> Unit = {},
) {
    class Exists : Exception("an item with that name already exists")

    private fun canonicalRoots() = roots().map { it.canonicalFile }

    /** Not a volume root, not outside storage, not part of the trash. */
    private fun movable(f: File): File {
        val c = f.canonicalFile
        require(canonicalRoots().any { c.path.startsWith(it.path + File.separator) }) { "this can’t be changed" }
        require(!inTrash(c)) { "this is in the Trash" }
        require(c.exists()) { "not found" }
        return c
    }

    private fun inTrash(f: File) = f.path.split(File.separatorChar).any { it == Trash.DIRECTORY }

    @Synchronized fun rename(file: File, name: String): File {
        require(Uploads.isFileName(name)) { "that name can’t be used" }
        val from = movable(file)
        val to = File(from.parentFile, name)
        if (from.name == name) return from
        // Android storage ignores case, so "a" -> "A" finds itself at the target.
        if (to.exists() && !Files.isSameFile(from.toPath(), to.toPath())) throw Exists()
        if (from.name.equals(name, ignoreCase = true)) {
            // Android storage reports such a rename done and changes nothing, so it goes by way of another name.
            val aside = Trash.freeName(File(from.parentFile, "renaming-$name"))
            check(from.renameTo(aside)) { "the phone did not rename it" }
            if (!aside.renameTo(to)) {
                aside.renameTo(from)
                error("the phone did not rename it")
            }
            changed(to)     // not `from`: that path now means the same file under its old spelling
        } else {
            check(from.renameTo(to)) { "the phone did not rename it" }
            notify(from, to)
        }
        return to
    }

    @Synchronized fun makeFolder(parent: File, name: String, existingOk: Boolean, modifiedMs: Long): File {
        require(Uploads.isFileName(name)) { "that name can’t be used" }
        require(!inTrash(parent.canonicalFile)) { "this is in the Trash" }
        val dir = File(parent, name)
        if (dir.exists()) {
            if (!existingOk || !dir.isDirectory) throw Exists()
        } else {
            check(dir.mkdir()) { "the phone did not create the folder" }
            changed(dir)
        }
        if (modifiedMs > 0) dir.setLastModified(modifiedMs)
        return dir
    }

    /** Returns where it is now, or null if skipped. */
    @Synchronized fun move(file: File, into: File, conflict: String): File? {
        val from = movable(file)
        val dir = into.canonicalFile
        require(dir.isDirectory && !inTrash(dir)) { "not a folder" }
        require(dir != from && !dir.path.startsWith(from.path + File.separator)) { "a folder can’t go inside itself" }
        if (from.parentFile == dir) return from
        var to = File(dir, from.name)
        if (to.exists()) {
            when (conflict) {
                "rename" -> to = Trash.freeName(to)
                "skip" -> return null
                "replace" -> {
                    require(!from.path.startsWith(to.canonicalPath + File.separator)) { "that would replace its own folder" }
                    if (to.isDirectory) trash.trashFolder(to) else trash.trash(to)
                    // Media in a trashed folder stays on disk until it expires, so the name may still be taken.
                    if (to.exists()) to = Trash.freeName(to)
                }
                else -> throw Exists()
            }
        }
        try {
            Files.move(from.toPath(), to.toPath(), StandardCopyOption.ATOMIC_MOVE)
        } catch (e: AtomicMoveNotSupportedException) {
            carry(from, to)
        }
        notify(from, to)
        return to
    }

    /** To another volume: copy everything, check it, then remove the originals. */
    internal fun carry(from: File, to: File) {
        val staging = File(to.parentFile, "${Uploads.PREFIX}${UUID.randomUUID()}.part")
        val copied = HashMap<String, Stamp>()
        try {
            copy(from, staging, copied)
            if (to.exists()) throw FileAlreadyExistsException(to.path)
            check(staging.renameTo(to)) { "the phone did not move it" }
        } catch (e: Exception) {
            staging.deleteRecursively()
            throw e
        }
        removeCopied(from, copied)
    }

    /** A file as it was just before it was read: what the copy is a copy of. */
    internal data class Stamp(val size: Long, val modifiedMs: Long)

    private fun stamp(f: File) = Stamp(f.length(), f.lastModified())

    internal fun copy(from: File, to: File, copied: MutableMap<String, Stamp>) {
        require(!Files.isSymbolicLink(from.toPath())) { "links can’t be moved to another volume" }
        if (from.isDirectory) {
            check(to.mkdir()) { "the phone did not create a folder" }
            for (child in checkNotNull(from.listFiles()) { "cannot read the folder" }) copy(child, File(to, child.name), copied)
        } else {
            val before = stamp(from)
            Files.copy(from.toPath(), to.toPath(), LinkOption.NOFOLLOW_LINKS)
            check(from.length() == to.length() && digest(from).contentEquals(digest(to))) { "the copy does not match" }
            copied[from.path] = before
        }
        to.setLastModified(from.lastModified())
    }

    /**
     * Only what was copied, and only as it was copied: anything new or written to since stays where it is.
     */
    internal fun removeCopied(original: File, copied: Map<String, Stamp>) {
        if (original.isDirectory) {
            for (child in original.listFiles().orEmpty()) removeCopied(child, copied)
            original.delete()          // fails, harmlessly, if something is left
        } else if (copied[original.path] == stamp(original)) {
            original.delete()
        }
    }

    private fun digest(f: File): ByteArray {
        val d = MessageDigest.getInstance("SHA-256")
        f.inputStream().use { input ->
            val buffer = ByteArray(1 shl 18)
            while (true) {
                val n = input.read(buffer)
                if (n < 0) break
                d.update(buffer, 0, n)
            }
        }
        return d.digest()
    }

    private fun notify(from: File, to: File) {
        changed(from)
        changed(to)
    }
}

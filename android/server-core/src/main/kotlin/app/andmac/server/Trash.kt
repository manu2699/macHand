package app.andmac.server

import java.io.File
import java.net.URLDecoder
import java.net.URLEncoder
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.UUID

/**
 * One recoverable trash made of two mechanisms (004): media goes to the system's MediaStore trash; everything
 * else is moved to `.andmac-trash/` at the root of its volume, with a manifest of original paths, restore, and
 * a 30-day purge.
 */
class Trash(
    roots: List<File>,
    private val system: SystemTrash? = null,
    private val onChanged: (File) -> Unit = {},
    private val now: () -> Long = System::currentTimeMillis,
) {
    private val roots = roots.map { it.canonicalFile }

    private data class Row(val id: String, val trashedMs: Long, val originalPath: String)

    /** Returns the trash id. Throws, leaving the file where it was, if it cannot be done. */
    @Synchronized fun trash(file: File): String {
        val f = file.canonicalFile
        require(f.isFile) { "only files can be deleted" }
        val root = requireNotNull(roots.firstOrNull { f.path.startsWith(it.path + File.separator) }) { "outside the storage" }
        require(!f.path.startsWith(File(root, DIRECTORY).path + File.separator)) { "already in the trash" }
        system?.trash(f)?.let { return it }

        val dir = File(root, DIRECTORY)
        val id = APP + UUID.randomUUID().toString()
        val holder = File(dir, id.removePrefix(APP))
        check(holder.mkdirs()) { "cannot create the trash folder" }
        File(dir, ".nomedia").createNewFile()
        val rows = rows(dir)
        // Manifest first: a crash in between leaves a row without a file, never a file nobody can restore.
        write(dir, rows + Row(id, now(), f.path))
        try {
            Files.move(f.toPath(), File(holder, f.name).toPath(), StandardCopyOption.ATOMIC_MOVE)
        } catch (e: Exception) {
            write(dir, rows)
            holder.delete()
            throw e
        }
        onChanged(f)
        return id
    }

    @Synchronized fun list(): List<TrashedFile> {
        purge()
        val app = roots.flatMap { root ->
            val dir = File(root, DIRECTORY)
            rows(dir).mapNotNull { row ->
                val stored = stored(dir, row)
                if (!stored.isFile) null
                else TrashedFile(row.id, stored.name, row.originalPath, stored.length(), row.trashedMs + KEEP_MS)
            }
        }
        return (app + (system?.list() ?: emptyList())).sortedByDescending { it.expiresMs }
    }

    /** Puts a trashed file back (under a numbered name if its place is taken) and returns where it is. */
    @Synchronized fun restore(trashId: String): File {
        if (!trashId.startsWith(APP)) return requireNotNull(system) { "unknown trash id" }.restore(trashId).also(onChanged)
        for (root in roots) {
            val dir = File(root, DIRECTORY)
            val rows = rows(dir)
            val row = rows.firstOrNull { it.id == trashId } ?: continue
            val stored = stored(dir, row)
            check(stored.isFile) { "no longer in the trash" }
            val original = File(row.originalPath)
            original.parentFile?.mkdirs()
            val target = freeName(original)
            Files.move(stored.toPath(), target.toPath())
            write(dir, rows - row)
            stored.parentFile?.delete()
            onChanged(target)
            return target
        }
        error("no longer in the trash")
    }

    /** Removes one trashed item for good. Throws if it is not in the trash. */
    @Synchronized fun delete(trashId: String) {
        if (!trashId.startsWith(APP)) return requireNotNull(system) { "unknown trash id" }.delete(trashId)
        for (root in roots) {
            val dir = File(root, DIRECTORY)
            val rows = rows(dir)
            val row = rows.firstOrNull { it.id == trashId } ?: continue
            val stored = stored(dir, row)
            check(stored.isFile) { "no longer in the trash" }
            // File first: a crash in between leaves a row without a file, which the purge drops.
            check(stored.delete()) { "the phone did not delete it" }
            write(dir, rows - row)
            stored.parentFile?.delete()
            return
        }
        error("no longer in the trash")
    }

    /** Removes app-trash entries older than 30 days (the system purges its own). */
    @Synchronized fun purge() {
        for (root in roots) {
            val dir = File(root, DIRECTORY)
            val rows = rows(dir)
            val (expired, kept) = rows.partition { now() - it.trashedMs > KEEP_MS || !stored(dir, it).isFile }
            if (expired.isEmpty()) continue
            for (row in expired) {
                stored(dir, row).delete()
                stored(dir, row).parentFile?.delete()
            }
            write(dir, kept)
        }
    }

    private fun stored(dir: File, row: Row) = File(File(dir, row.id.removePrefix(APP)), File(row.originalPath).name)

    private fun rows(dir: File): List<Row> {
        val manifest = File(dir, MANIFEST)
        if (!manifest.isFile) return emptyList()
        return manifest.readLines().mapNotNull { line ->
            val p = line.split('\t')
            if (p.size != 3) null else Row(p[0], p[1].toLongOrNull() ?: return@mapNotNull null, URLDecoder.decode(p[2], "UTF-8"))
        }
    }

    private fun write(dir: File, rows: List<Row>) {
        val temp = File(dir, "$MANIFEST.new")
        temp.writeText(rows.joinToString("") { "${it.id}\t${it.trashedMs}\t${URLEncoder.encode(it.originalPath, "UTF-8")}\n" })
        Files.move(temp.toPath(), File(dir, MANIFEST).toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
    }

    companion object {
        const val DIRECTORY = ".andmac-trash"
        private const val MANIFEST = "manifest.tsv"
        private const val APP = "a:"
        const val KEEP_MS = 30L * 24 * 60 * 60 * 1000

        /** [file] itself if free, else "name 2.ext", "name 3.ext", ... */
        fun freeName(file: File): File {
            if (!file.exists()) return file
            val dot = file.name.lastIndexOf('.')
            val stem = if (dot > 0) file.name.substring(0, dot) else file.name
            val ext = if (dot > 0) file.name.substring(dot) else ""
            return generateSequence(2) { it + 1 }.map { File(file.parentFile, "$stem $it$ext") }.first { !it.exists() }
        }
    }
}

package app.machand.server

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
 *
 * A folder is its files, each trashed that way, plus a record of its layout so it can be rebuilt. MediaStore
 * leaves a trashed file in place under a `.trashed-` name, so a folder that held media cannot be removed yet:
 * while it holds nothing else it is hidden ([hides]), and it goes once those files are gone.
 */
class Trash(
    private val volumeRoots: () -> List<File>,
    private val system: SystemTrash? = null,
    private val onChanged: (File) -> Unit = {},
    private val now: () -> Long = System::currentTimeMillis,
) {
    constructor(roots: List<File>, system: SystemTrash? = null, onChanged: (File) -> Unit = {}, now: () -> Long = System::currentTimeMillis) :
        this({ roots }, system, onChanged, now)

    private val roots get() = volumeRoots().map { it.canonicalFile }

    /** A trashed folder: every directory in it (relative, "" is itself) with its date, and what was trashed. */
    private data class Folder(
        val id: String, val trashedMs: Long, val originalPath: String,
        val dirs: List<Pair<String, Long>>, val children: List<String>,
    )

    /** What trashing a folder did: how to get it back, and how many files stayed behind. */
    data class FolderResult(val trashId: String, val failed: Int, val firstError: String)

    private data class Row(val id: String, val trashedMs: Long, val originalPath: String)

    private fun rootOf(f: File): File {
        val root = requireNotNull(roots.firstOrNull { f.path.startsWith(it.path + File.separator) }) { "outside the storage" }
        require(!f.path.startsWith(File(root, DIRECTORY).path + File.separator) && f != File(root, DIRECTORY)) { "already in the trash" }
        return root
    }

    /** Returns the trash id. Throws, leaving the file where it was, if it cannot be done. */
    fun trash(file: File): String = synchronized(LOCK) {
        val f = file.canonicalFile
        require(f.isFile) { "not a file" }
        val root = rootOf(f)
        system?.trash(f) ?: appTrash(root, listOf(f)).let { (moved, error) -> moved[f] ?: throw checkNotNull(error) }
    }

    /** Moves files into `.andmac-trash/` with one manifest write. Returns the ids of those that went. */
    private fun appTrash(root: File, files: List<File>): Pair<Map<File, String>, Exception?> {
        val dir = File(root, DIRECTORY)
        check(dir.isDirectory || dir.mkdirs()) { "cannot create the trash folder" }
        File(dir, ".nomedia").createNewFile()
        val before = rows(dir)
        val planned = files.map { it to Row(APP + UUID.randomUUID().toString(), now(), it.path) }
        // Manifest first: a crash in between leaves a row without a file, never a file nobody can restore.
        write(dir, before + planned.map { it.second })
        val moved = LinkedHashMap<File, String>()
        var error: Exception? = null
        for ((f, row) in planned) {
            val holder = File(dir, row.id.removePrefix(APP))
            try {
                check(holder.mkdir()) { "cannot create the trash folder" }
                Files.move(f.toPath(), File(holder, f.name).toPath(), StandardCopyOption.ATOMIC_MOVE)
                moved[f] = row.id
            } catch (e: Exception) {
                holder.delete()
                error = e
            }
        }
        if (moved.size < files.size) write(dir, before + planned.filter { it.first in moved }.map { it.second })
        moved.keys.forEach(onChanged)
        return moved to error
    }

    /**
     * Everything in [folder] goes to the trash, as one item. With [only] (path to size), just those files, and
     * only while they still have that size: a move trashes exactly what it copied.
     */
    fun trashFolder(folder: File, only: Map<String, Long>? = null): FolderResult = synchronized(LOCK) {
        val top = folder.canonicalFile
        require(top.isDirectory) { "not a folder" }
        val root = rootOf(top)
        require(top != File(root, "Android")) { "Android needs this folder" }

        val dirs = ArrayList<File>()
        val files = ArrayList<File>()
        fun walk(d: File) {
            dirs += d
            for (child in checkNotNull(d.listFiles()) { "cannot read ${d.name}" }.sortedBy { it.name }) {
                if (Files.isSymbolicLink(child.toPath())) continue
                if (child.isDirectory) walk(child)
                else if (!child.name.startsWith(".trashed-") && !child.name.startsWith(Uploads.PREFIX) &&
                    (only == null || only[child.path] == child.length())
                ) files += child
            }
        }
        walk(top)
        val dated = dirs.map { it.path.removePrefix(top.path).removePrefix("/") to it.lastModified() }

        val children = ArrayList<String>()
        val rest = ArrayList<File>()
        var failed = 0
        var firstError = ""
        // `.nomedia` last: moving it first would make the media beside it look new to the index.
        for (f in files.sortedBy { it.name == ".nomedia" }) {
            try {
                val id = system?.trash(f)
                if (id != null) children += id else rest += f
            } catch (e: Exception) {
                failed++
                if (firstError.isEmpty()) firstError = e.message ?: e.javaClass.simpleName
            }
        }
        if (rest.isNotEmpty()) {
            val (moved, error) = appTrash(root, rest)
            children += moved.values
            failed += rest.size - moved.size
            if (error != null && firstError.isEmpty()) firstError = error.message ?: error.javaClass.simpleName
        }
        check(children.isNotEmpty() || failed == 0) { firstError }

        val id = FOLDER + UUID.randomUUID().toString()
        val dir = File(root, DIRECTORY)
        check(dir.isDirectory || dir.mkdirs()) { "cannot create the trash folder" }
        writeFolders(dir, folders(dir) + Folder(id, now(), top.path, dated, children))
        removeEmpty(top, dated)
        onChanged(top)
        FolderResult(id, failed, firstError)
    }

    private fun removeEmpty(top: File, dirs: List<Pair<String, Long>>) {
        // Deepest first; `delete` refuses anything that still holds something.
        for ((relative, _) in dirs.sortedByDescending { it.first.length }) at(top, relative).delete()
    }

    private fun at(top: File, relative: String) = if (relative.isEmpty()) top else File(top, relative)

    /** True for a folder that was trashed but is still on disk only because trashed media sits in it. */
    fun hides(dir: File): Boolean {
        val path = dir.path
        if (roots.none { path in trashedDirs(File(it, DIRECTORY)) }) return false
        return holdsOnlyTrash(dir)
    }

    private fun holdsOnlyTrash(dir: File): Boolean {
        val children = dir.listFiles() ?: return false
        return children.all { if (it.isDirectory) holdsOnlyTrash(it) else it.name.startsWith(".trashed-") }
    }

    private var dirCache = HashMap<String, Pair<String, Set<String>>>()

    private fun trashedDirs(trashDir: File): Set<String> = synchronized(LOCK) {
        val manifest = File(trashDir, FOLDERS)
        val stamp = "${manifest.lastModified()}:${manifest.length()}"
        dirCache[manifest.path]?.takeIf { it.first == stamp }?.second ?: folders(trashDir)
            .flatMap { f -> f.dirs.map { at(File(f.originalPath), it.first).path } }.toSet()
            .also { dirCache[manifest.path] = stamp to it }
    }

    fun list(): List<TrashedFile> = synchronized(LOCK) {
        purge()
        val single = LinkedHashMap<String, TrashedFile>()
        for (root in roots) {
            val dir = File(root, DIRECTORY)
            for (row in rows(dir)) {
                val stored = stored(dir, row)
                if (stored.isFile) single[row.id] = TrashedFile(row.id, stored.name, row.originalPath, stored.length(), row.trashedMs + KEEP_MS)
            }
        }
        for (item in system?.list() ?: emptyList()) single[item.trashId] = item
        val grouped = roots.flatMap { folders(File(it, DIRECTORY)) }.map { folder ->
            val present = folder.children.mapNotNull { single.remove(it) }
            TrashedFile(
                folder.id, File(folder.originalPath).name, folder.originalPath, present.sumOf { it.size },
                folder.trashedMs + KEEP_MS, folder = true, fileCount = present.size,
            )
        }
        (grouped + single.values).sortedByDescending { it.expiresMs }
    }

    /** How many files the trash holds and how much storage they still take. */
    fun summary(): app.andmac.proto.TrashSummary {
        val items = list()
        return app.andmac.proto.TrashSummary(
            count = items.sumOf { if (it.folder) it.fileCount else 1 }, bytes = items.sumOf { it.size },
        )
    }

    /** Puts a trashed item back (under a numbered name if its place is taken) and returns where it is. */
    fun restore(trashId: String): File = synchronized(LOCK) {
        if (trashId.startsWith(FOLDER)) return restoreFolder(trashId)
        if (!trashId.startsWith(APP)) return requireNotNull(system) { "unknown trash id" }.restore(trashId).also(onChanged)
        val (restored, error) = restoreApp(setOf(trashId))
        restored[trashId] ?: throw error ?: IllegalStateException("no longer in the trash")
    }

    private fun restoreApp(ids: Set<String>): Pair<Map<String, File>, Exception?> {
        val restored = HashMap<String, File>()
        var error: Exception? = null
        for (root in roots) {
            val dir = File(root, DIRECTORY)
            val rows = rows(dir)
            val wanted = rows.filter { it.id in ids }
            if (wanted.isEmpty()) continue
            for (row in wanted) {
                try {
                    val stored = stored(dir, row)
                    check(stored.isFile) { "no longer in the trash" }
                    val original = File(row.originalPath)
                    original.parentFile?.mkdirs()
                    val target = freeName(original)
                    Files.move(stored.toPath(), target.toPath())
                    stored.parentFile?.delete()
                    restored[row.id] = target
                } catch (e: Exception) {
                    error = e
                }
            }
            write(dir, rows.filter { it.id !in restored })
            restored.values.forEach(onChanged)
        }
        return restored to error
    }

    private fun findFolder(id: String): Pair<File, Folder> {
        for (root in roots) {
            val dir = File(root, DIRECTORY)
            folders(dir).firstOrNull { it.id == id }?.let { return dir to it }
        }
        error("no longer in the trash")
    }

    /** The children of [folder] that are still in the trash. */
    private fun present(folder: Folder): List<String> {
        val app = roots.flatMap { root ->
            val dir = File(root, DIRECTORY)
            rows(dir).filter { stored(dir, it).isFile }.map { it.id }
        }
        val all = (app + (system?.list()?.map { it.trashId } ?: emptyList())).toSet()
        return folder.children.filter { it in all }
    }

    private fun restoreFolder(trashId: String): File {
        val (dir, folder) = findFolder(trashId)
        val top = File(folder.originalPath)
        for ((relative, _) in folder.dirs) {
            val d = at(top, relative)
            check(d.isDirectory || d.mkdirs()) { "cannot recreate ${d.name}" }
        }
        val children = present(folder)
        val (restored, appError) = restoreApp(children.filter { it.startsWith(APP) }.toSet())
        var error = appError
        var back = restored.size
        for (id in children.filter { !it.startsWith(APP) }) {
            try {
                onChanged(requireNotNull(system) { "unknown trash id" }.restore(id))
                back++
            } catch (e: Exception) {
                error = e
            }
        }
        for ((relative, modified) in folder.dirs.sortedByDescending { it.first.length }) {
            if (modified > 0) at(top, relative).setLastModified(modified)
        }
        onChanged(top)
        // What could not come back stays listed under the folder, so it can be tried again.
        if (back < children.size) {
            throw IllegalStateException("${children.size - back} of ${children.size} files could not be put back: ${error?.message}")
        }
        writeFolders(dir, folders(dir).filter { it.id != trashId })
        return top
    }

    /** Removes one trashed item for good. Throws if it is not in the trash. */
    fun delete(trashId: String): Unit = synchronized(LOCK) {
        if (trashId.startsWith(FOLDER)) return deleteFolder(trashId)
        if (!trashId.startsWith(APP)) return requireNotNull(system) { "unknown trash id" }.delete(trashId)
        check(deleteApp(setOf(trashId)) == 1) { "no longer in the trash" }
    }

    private fun deleteApp(ids: Set<String>): Int {
        var deleted = 0
        for (root in roots) {
            val dir = File(root, DIRECTORY)
            val rows = rows(dir)
            // File first: a crash in between leaves a row without a file, which the purge drops.
            val gone = rows.filter { it.id in ids }.filter { row ->
                val stored = stored(dir, row)
                stored.isFile && stored.delete().also { if (it) stored.parentFile?.delete() }
            }.toSet()
            if (gone.isEmpty()) continue
            write(dir, rows - gone)
            deleted += gone.size
        }
        return deleted
    }

    private fun deleteFolder(trashId: String) {
        val (dir, folder) = findFolder(trashId)
        val children = present(folder)
        val app = children.filter { it.startsWith(APP) }.toSet()
        var left = app.size - deleteApp(app)
        var error: Exception? = null
        for (id in children - app) {
            try {
                requireNotNull(system) { "unknown trash id" }.delete(id)
            } catch (e: Exception) {
                error = e
                left++
            }
        }
        check(left == 0) { "$left files could not be deleted: ${error?.message ?: "the phone refused"}" }
        writeFolders(dir, folders(dir).filter { it.id != trashId })
        removeEmpty(File(folder.originalPath), folder.dirs)
    }

    /** Removes app-trash entries older than 30 days (the system purges its own), and spent folder records. */
    fun purge(): Unit = synchronized(LOCK) {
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
        for (root in roots) {
            val dir = File(root, DIRECTORY)
            val all = folders(dir)
            // Spent: too old, or it had files and none is left in the trash.
            val spent = all.filter { now() - it.trashedMs > KEEP_MS || (it.children.isNotEmpty() && present(it).isEmpty()) }
            if (spent.isEmpty()) continue
            writeFolders(dir, all - spent.toSet())
            spent.forEach { removeEmpty(File(it.originalPath), it.dirs) }
        }
    }

    private fun folders(dir: File): List<Folder> {
        val manifest = File(dir, FOLDERS)
        if (!manifest.isFile) return emptyList()
        fun decode(s: String) = URLDecoder.decode(s, "UTF-8")
        return manifest.readLines().mapNotNull { line ->
            val p = line.split('\t')
            if (p.size != 5) return@mapNotNull null
            Folder(
                p[0], p[1].toLongOrNull() ?: return@mapNotNull null, decode(p[2]),
                p[3].split(',').filter { it.isNotEmpty() }.map {
                    decode(it.substringBeforeLast(':')) to (it.substringAfterLast(':').toLongOrNull() ?: 0)
                },
                p[4].split(',').filter { it.isNotEmpty() }.map(::decode),
            )
        }
    }

    private fun writeFolders(dir: File, folders: List<Folder>) {
        fun encode(s: String) = URLEncoder.encode(s, "UTF-8")
        val temp = File(dir, "$FOLDERS.new")
        temp.writeText(folders.joinToString("") { f ->
            val dirs = f.dirs.joinToString(",") { "${encode(it.first)}:${it.second}" }
            "${f.id}\t${f.trashedMs}\t${encode(f.originalPath)}\t$dirs\t${f.children.joinToString(",", transform = ::encode)}\n"
        })
        Files.move(temp.toPath(), File(dir, FOLDERS).toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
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
        private const val FOLDERS = "folders.tsv"
        private const val APP = "a:"
        private const val FOLDER = "f:"
        /** One for the process: the daily purge job works on the same files as the server. */
        private val LOCK = Any()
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

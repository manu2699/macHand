package app.andmac.companion

import android.content.Context
import android.os.Environment
import android.os.storage.StorageManager
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import app.andmac.server.Trash
import java.io.File
import java.util.concurrent.TimeUnit

/** Every volume the phone has mounted, the built-in one first. */
fun storageRoots(context: Context): List<File> {
    val primary = Environment.getExternalStorageDirectory()
    val others = context.getSystemService(StorageManager::class.java).storageVolumes
        .filter { !it.isPrimary }.mapNotNull { it.directory }
    return listOf(primary) + others
}

/**
 * Once a day, whether or not a Mac ever connects again: removes what has been in `.andmac-trash/` for 30 days.
 * Android purges its own trash itself.
 */
class PurgeWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result {
        // Without All files access there is nothing this app can see, let alone purge.
        if (!Environment.isExternalStorageManager()) return Result.success()
        return runCatching {
            Trash(storageRoots(applicationContext), MediaStoreTrash(applicationContext)).purge()
            Result.success()
        }.getOrElse { Result.retry() }
    }

    companion object {
        fun schedule(context: Context) {
            WorkManager.getInstance(context).enqueueUniquePeriodicWork(
                "trash-purge", ExistingPeriodicWorkPolicy.KEEP,
                PeriodicWorkRequestBuilder<PurgeWorker>(1, TimeUnit.DAYS).build(),
            )
        }
    }
}

package dev.jouleon.jouleon

import android.content.Context
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Background sync of the Git workspace (Git support G4): runs `backgroundSyncMain`
 * (lib/src/features/workspace/background_sync.dart) in a Flutter engine without a view. It holds
 * no Git logic; it starts the engine, answers its questions and ends with it.
 *
 * App and worker live in one process and must not use the repository at the same time:
 * [stop] blocks new runs and reports back when a running one has ended. All state of the
 * companion is used on the main thread only.
 */
class SyncWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {

    // NonCancellable: a cancelled run still ends its current Git call; Dart asks "stopped"
    // before every step. A call that takes longer than MAX_RUN_MS (or an engine that never
    // answers) does not hold up the app: the engine is destroyed, so no further step follows,
    // and the write lock in jouleon-ffi (vcs.rs) keeps the app's calls behind the one that is
    // still running.
    override suspend fun doWork(): Result = withContext(NonCancellable + Dispatchers.Main) {
        if (blocked || running || isStopped) return@withContext Result.success()
        running = true
        var engine: FlutterEngine? = null
        try {
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(applicationContext)
            loader.ensureInitializationComplete(applicationContext, null)
            val done = CompletableDeferred<Unit>()
            engine = FlutterEngine(applicationContext).also { e ->
                val messenger = e.dartExecutor.binaryMessenger
                MethodChannel(messenger, MainActivity.CHANNEL).setMethodCallHandler { call, result ->
                    when (call.method) {
                        "dirs" -> result.success(
                            mapOf(
                                "files" to applicationContext.filesDir.absolutePath,
                                "cache" to applicationContext.cacheDir.absolutePath,
                            )
                        )
                        else -> result.notImplemented()
                    }
                }
                MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
                    when (call.method) {
                        "stopped" -> result.success(blocked || isStopped)
                        "done" -> {
                            result.success(null)
                            done.complete(Unit)
                        }
                        else -> result.notImplemented()
                    }
                }
                e.dartExecutor.executeDartEntrypoint(
                    DartExecutor.DartEntrypoint(loader.findAppBundlePath(), LIBRARY, ENTRY_POINT)
                )
            }
            withTimeoutOrNull(MAX_RUN_MS) { done.await() }
        } finally {
            engine?.destroy()
            running = false
            waiting.toList().also { waiting.clear() }.forEach { it() }
        }
        // The next period tries again after a failure (offline, sign-in expired).
        Result.success()
    }

    companion object {
        private const val CHANNEL = "dev.jouleon/background"
        private const val LIBRARY = "package:jouleon/src/features/workspace/background_sync.dart"
        private const val ENTRY_POINT = "backgroundSyncMain"
        private const val WORK = "git-sync"
        private const val PERIOD_MINUTES = 60L
        private const val DELAY_SECONDS = 30L
        private const val MAX_RUN_MS = 5 * 60 * 1000L

        /** The app is on screen and syncs itself. `false` in a process started for the work. */
        private var blocked = false
        private var running = false
        private val waiting = mutableListOf<() -> Unit>()

        /** Schedules the sync: soon after the app left the screen, then about every hour. */
        fun start(context: Context) {
            blocked = false
            val request =
                PeriodicWorkRequestBuilder<SyncWorker>(PERIOD_MINUTES, TimeUnit.MINUTES)
                    .setInitialDelay(DELAY_SECONDS, TimeUnit.SECONDS)
                    .setConstraints(
                        Constraints.Builder()
                            .setRequiredNetworkType(NetworkType.CONNECTED)
                            .setRequiresBatteryNotLow(true)
                            .build()
                    )
                    .build()
            WorkManager.getInstance(context)
                .enqueueUniquePeriodicWork(WORK, ExistingPeriodicWorkPolicy.UPDATE, request)
        }

        /** Cancels the sync; [ended] is called when no run uses the repository any more. */
        fun stop(context: Context, ended: () -> Unit) {
            blocked = true
            WorkManager.getInstance(context).cancelUniqueWork(WORK)
            if (running) waiting += ended else ended()
        }
    }
}

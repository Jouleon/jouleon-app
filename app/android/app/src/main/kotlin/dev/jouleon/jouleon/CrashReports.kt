package dev.jouleon.jouleon

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import android.util.Log
import java.io.File
import java.util.concurrent.TimeUnit

/**
 * Crashes that end the app process, so the Dart error handlers never see them:
 *
 * - an uncaught Kotlin/Java exception: [installUncaughtHandler] writes its stack trace to
 *   `filesDir/logs/crash-java.txt` before Android ends the process;
 * - a native crash (SIGSEGV/SIGABRT in the Rust core, llama.cpp or the Flutter engine), an ANR
 *   or a kill for lack of memory: Android records it as [ApplicationExitInfo] (API 30+), which
 *   [previousExit] reads on the next start.
 *
 * [previousExit] also adds the end of the app's own logcat (an app may read its own entries,
 * also those of its previous process while they are still in the buffer), where the native crash
 * dump ("Fatal signal …", backtrace) usually stands. Nothing leaves the device here; the app
 * shows the report and the user decides whether to share it.
 */
object CrashReports {
    private const val PREFS = "crash_reports"
    private const val KEY_SEEN = "last_seen_exit_ms"
    private const val JAVA_CRASH = "crash-java.txt"
    private const val MAX_TRACE_CHARS = 64 * 1024
    private const val LOGCAT_LINES = "1000"
    private const val MAX_LOGCAT_CHARS = 192 * 1024
    /** Exits older than this are not reported any more (e.g. on the first start of an update). */
    private val MAX_AGE_MS = TimeUnit.DAYS.toMillis(7)

    private fun logDir(context: Context) = File(context.filesDir, "logs")

    /** Writes uncaught JVM exceptions to `logs/crash-java.txt`, then lets Android end the app. */
    fun installUncaughtHandler(context: Context) {
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        if (previous is Handler) return
        Thread.setDefaultUncaughtExceptionHandler(Handler(logDir(context.applicationContext), previous))
    }

    private class Handler(
        private val dir: File,
        private val previous: Thread.UncaughtExceptionHandler?,
    ) : Thread.UncaughtExceptionHandler {
        override fun uncaughtException(t: Thread, e: Throwable) {
            try {
                dir.mkdirs()
                File(dir, JAVA_CRASH).writeText(
                    "time_ms=${System.currentTimeMillis()}\nthread=${t.name}\n" +
                        Log.getStackTraceString(e)
                )
            } catch (_: Throwable) {
                // Nothing left to do; Android still records the crash.
            }
            previous?.uncaughtException(t, e)
        }
    }

    /**
     * The abnormal end of the previous app process that was not reported yet, as a map for the
     * `previousExit` channel call, or `null`. Keys: `reason` (e.g. `crash_native`), `description`,
     * `timeMs`, `status`, `importance`, `pssKb`, `rssKb`, `trace` (ANR traces), `javaCrash`,
     * `logcat`, `sdkInt`, `device`. Blocking (reads logcat); call off the UI thread.
     */
    fun previousExit(context: Context): Map<String, Any?>? {
        val result = mutableMapOf<String, Any?>()
        val javaFile = File(logDir(context), JAVA_CRASH)
        if (javaFile.exists()) {
            result["javaCrash"] = try { javaFile.readText().take(MAX_TRACE_CHARS) } catch (_: Exception) { null }
            javaFile.delete()
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            exitInfo(context)?.let { result.putAll(it) }
        }
        if (result.isEmpty()) return null
        result["logcat"] = logcat()
        result["sdkInt"] = Build.VERSION.SDK_INT
        result["device"] = "${Build.MANUFACTURER} ${Build.MODEL} (${Build.SUPPORTED_ABIS.firstOrNull() ?: "?"})"
        return result
    }

    @android.annotation.TargetApi(Build.VERSION_CODES.R)
    private fun exitInfo(context: Context): Map<String, Any?>? {
        val am = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val seen = prefs.getLong(KEY_SEEN, 0L)
        val exits = try {
            am.getHistoricalProcessExitReasons(context.packageName, 0, 10)
        } catch (_: Exception) {
            return null
        }
        val newest = exits.maxOfOrNull { it.timestamp } ?: return null
        prefs.edit().putLong(KEY_SEEN, maxOf(seen, newest)).apply()
        val now = System.currentTimeMillis()
        val exit = exits
            .filter { it.timestamp > seen && now - it.timestamp < MAX_AGE_MS && isAbnormal(it) }
            .maxByOrNull { it.timestamp } ?: return null
        val trace = if (exit.reason == ApplicationExitInfo.REASON_ANR) {
            try {
                exit.traceInputStream?.bufferedReader()?.use { r ->
                    val buf = CharArray(MAX_TRACE_CHARS)
                    val n = r.read(buf)
                    if (n > 0) String(buf, 0, n) else null
                }
            } catch (_: Exception) {
                null
            }
        } else {
            null
        }
        return mapOf(
            "reason" to reasonName(exit.reason),
            "description" to exit.description,
            "timeMs" to exit.timestamp,
            "status" to exit.status,
            "importance" to exit.importance,
            "pssKb" to exit.pss,
            "rssKb" to exit.rss,
            "trace" to trace,
        )
    }

    /**
     * Crashes and ANRs always count; a kill for memory or by a signal only while the app was in
     * front or calculating in the foreground service (in the background Android ends apps all
     * the time). A user swipe, "force stop" or an app update are not reported.
     */
    @android.annotation.TargetApi(Build.VERSION_CODES.R)
    private fun isAbnormal(e: ApplicationExitInfo): Boolean = when (e.reason) {
        ApplicationExitInfo.REASON_CRASH,
        ApplicationExitInfo.REASON_CRASH_NATIVE,
        ApplicationExitInfo.REASON_ANR,
        ApplicationExitInfo.REASON_INITIALIZATION_FAILURE,
        ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE -> true
        ApplicationExitInfo.REASON_LOW_MEMORY,
        ApplicationExitInfo.REASON_SIGNALED ->
            e.importance <= ActivityManager.RunningAppProcessInfo.IMPORTANCE_PERCEPTIBLE
        else -> false
    }

    private fun reasonName(reason: Int): String = when (reason) {
        ApplicationExitInfo.REASON_CRASH -> "crash"
        ApplicationExitInfo.REASON_CRASH_NATIVE -> "crash_native"
        ApplicationExitInfo.REASON_ANR -> "anr"
        ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "initialization_failure"
        ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE -> "excessive_resource_usage"
        ApplicationExitInfo.REASON_LOW_MEMORY -> "low_memory"
        ApplicationExitInfo.REASON_SIGNALED -> "signaled"
        else -> "other_$reason"
    }

    /** The last lines of the app's own logcat (threadtime format), or `null`. */
    private fun logcat(): String? = try {
        val p = ProcessBuilder("logcat", "-d", "-v", "threadtime", "-t", LOGCAT_LINES)
            .redirectErrorStream(true)
            .start()
        val text = p.inputStream.bufferedReader().use { it.readText() }
        p.waitFor(5, TimeUnit.SECONDS)
        p.destroy()
        text.takeLast(MAX_LOGCAT_CHARS)
    } catch (_: Exception) {
        null
    }
}

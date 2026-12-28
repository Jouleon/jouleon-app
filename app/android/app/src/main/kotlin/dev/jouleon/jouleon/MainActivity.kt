package dev.jouleon.jouleon

import android.app.Activity
import android.app.ActivityManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * Hosts the Flutter UI and the `dev.jouleon/platform` channel (V11-AND-01):
 * app directories, documents through the Storage Access Framework (open, create, read, write
 * content URIs with persisted permissions), sharing a file through the share sheet
 * ([ShareProvider]), opening a web link, the crash report of the previous run ([CrashReports])
 * and the foreground service that keeps long
 * calculations alive in the background ([RunService]).
 */
class MainActivity : FlutterActivity() {
    private val io = Executors.newSingleThreadExecutor()
    private var pending: MethodChannel.Result? = null
    /** Gemini Nano through AICore for the local assistant (V11-AND-02). */
    private var geminiNano: GeminiNano? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // First thing: an uncaught Kotlin exception is written to logs/crash-java.txt.
        CrashReports.installUncaughtHandler(this)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler(::onCall)
        geminiNano = GeminiNano(flutterEngine.dartExecutor.binaryMessenger)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "dirs" -> result.success(
                mapOf(
                    "files" to filesDir.absolutePath,
                    "cache" to cacheDir.absolutePath,
                )
            )
            "openDocument" -> pick(result, REQUEST_OPEN) {
                Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "*/*"
                    val mimes = call.argument<List<String>>("mimeTypes")
                    if (!mimes.isNullOrEmpty()) putExtra(Intent.EXTRA_MIME_TYPES, mimes.toTypedArray())
                }
            }
            "createDocument" -> pick(result, REQUEST_CREATE) {
                Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = call.argument<String>("mimeType") ?: "application/octet-stream"
                    putExtra(Intent.EXTRA_TITLE, call.argument<String>("name") ?: "jouleon")
                }
            }
            "readUri" -> background(result) {
                val uri = Uri.parse(call.argument<String>("uri"))
                contentResolver.openInputStream(uri)?.use { it.readBytes() }
                    ?: throw IllegalStateException("cannot open $uri")
            }
            "writeUri" -> background(result) {
                val uri = Uri.parse(call.argument<String>("uri"))
                val bytes = call.argument<ByteArray>("bytes") ?: ByteArray(0)
                // "wt" truncates, so a shorter file leaves no tail of the old one.
                contentResolver.openOutputStream(uri, "wt")?.use { it.write(bytes) }
                    ?: throw IllegalStateException("cannot write $uri")
                null
            }
            "startRun" -> {
                RunService.start(this, call.argument<String>("title") ?: Texts.running)
                result.success(null)
            }
            "stopRun" -> {
                RunService.stop(this)
                result.success(null)
            }
            // Background sync of the Git workspace while the app is not on screen.
            "startSync" -> {
                SyncWorker.start(applicationContext)
                result.success(null)
            }
            "stopSync" -> SyncWorker.stop(applicationContext) { result.success(null) }
            "sdkInt" -> result.success(Build.VERSION.SDK_INT)
            "deviceInfo" -> {
                // Memory and cores for the run limits of the app (lib/src/device_limits.dart).
                val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
                val mem = ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }
                result.success(
                    mapOf(
                        "totalMemory" to mem.totalMem,
                        "availableMemory" to mem.availMem,
                        "cores" to Runtime.getRuntime().availableProcessors(),
                        "lowRam" to am.isLowRamDevice,
                    )
                )
            }
            "shareFile" -> {
                // [path] is a file in cacheDir/share (written by Dart); [ShareProvider] serves it.
                val file = java.io.File(call.argument<String>("path") ?: "")
                val uri = Uri.parse("content://$packageName.share/${Uri.encode(file.name)}")
                val send = Intent(Intent.ACTION_SEND).apply {
                    type = call.argument<String>("mimeType") ?: "application/octet-stream"
                    putExtra(Intent.EXTRA_STREAM, uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                try {
                    startActivity(
                        Intent.createChooser(send, call.argument<String>("title")).apply {
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                    )
                    result.success(null)
                } catch (e: Exception) {
                    result.error("no_share", e.message, null)
                }
            }
            // The abnormal end of the previous run (crash, ANR, out of memory), see CrashReports.
            "previousExit" -> background(result) { CrashReports.previousExit(this) }
            "openUrl" -> {
                val view = Intent(Intent.ACTION_VIEW, Uri.parse(call.argument<String>("url")))
                    .addCategory(Intent.CATEGORY_BROWSABLE)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                // In a browser, not in an app that claims the address: the GitHub app drops the
                // text of a new issue. The selector has no host, so only browsers match it.
                val browser = Intent(view).apply {
                    selector = Intent(Intent.ACTION_VIEW, Uri.fromParts("https", "", null))
                        .addCategory(Intent.CATEGORY_BROWSABLE)
                }
                try {
                    try {
                        startActivity(browser)
                    } catch (e: ActivityNotFoundException) {
                        startActivity(view)
                    }
                    result.success(null)
                } catch (e: Exception) {
                    result.error("no_browser", e.message, null)
                }
            }
            else -> result.notImplemented()
        }
    }

    /** Starts a document picker; the URI (or null if cancelled) completes [result]. */
    private fun pick(result: MethodChannel.Result, request: Int, intent: () -> Intent) {
        if (pending != null) {
            result.error("busy", "another file dialog is open", null)
            return
        }
        pending = result
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent(), request)
        } catch (e: Exception) {
            pending = null
            result.error("no_picker", e.message, null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != REQUEST_OPEN && requestCode != REQUEST_CREATE) {
            @Suppress("DEPRECATION")
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = pending ?: return
        pending = null
        val uri = if (resultCode == Activity.RESULT_OK) data?.data else null
        if (uri != null) {
            // Keeps access across restarts, so recent files and "Save" keep working.
            try {
                contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
                )
            } catch (_: SecurityException) {
                // Some providers grant no persistable or no write permission; access then
                // lasts for this session only.
            }
        }
        result.success(uri?.toString())
    }

    /** Runs [work] off the UI thread and answers on it. */
    private fun background(result: MethodChannel.Result, work: () -> Any?) {
        io.execute {
            try {
                val value = work()
                runOnUiThread { result.success(value) }
            } catch (e: Exception) {
                runOnUiThread { result.error("io", e.message ?: e.toString(), null) }
            }
        }
    }

    override fun onDestroy() {
        if (isFinishing) RunService.stop(this)
        geminiNano?.dispose()
        geminiNano = null
        io.shutdown()
        super.onDestroy()
    }

    companion object {
        const val CHANNEL = "dev.jouleon/platform"
        private const val REQUEST_OPEN = 4101
        private const val REQUEST_CREATE = 4102
    }
}

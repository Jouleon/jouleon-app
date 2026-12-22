package dev.jouleon.jouleon

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

/**
 * Foreground service while a calculation runs (V11-AND-01, docs/strategy.md §10). It does no
 * work itself: the calculation runs in the Rust thread of the app process; the service only
 * keeps the process from being frozen or killed while the app is in the background, and a
 * partial wake lock keeps the CPU running with the screen off.
 *
 * Type `specialUse` (Android 14+, issue #223): unlike `shortService` (ended after about three
 * minutes) it has no time limit, so long transient and field runs finish in the background.
 * It needs the FOREGROUND_SERVICE_SPECIAL_USE permission and the subtype property in the
 * manifest; Google Play asks for the same justification in the Play Console declaration.
 * The wake lock is released with the service, at the latest after [MAX_RUN_MS].
 *
 * A short calculation ends before Android has delivered [onStartCommand]. Stopping the service in
 * that window crashes the app (ForegroundServiceDidNotStartInTimeException, jouleon/jouleon#339,
 * jouleon/jouleon#350), so [stop] then only leaves a request that [onStartCommand] carries out.
 */
class RunService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val title = intent?.getStringExtra(EXTRA_TITLE) ?: Texts.running
        val notification = notification(title)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(ID, notification)
        }
        if (pendingStarts > 0) pendingStarts--
        if (stopRequested && pendingStarts == 0) {
            // The run ended before the service was up; startForeground() has been called, so
            // stopping is allowed now.
            stopRequested = false
            stopSelf()
            return START_NOT_STICKY
        }
        if (wakeLock == null) {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "Jouleon:run").apply {
                setReferenceCounted(false)
                acquire(MAX_RUN_MS)
            }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        super.onDestroy()
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        // Only called for time-limited types; stop in time, otherwise the system reports an ANR.
        stopSelf()
    }

    private fun notification(title: String): Notification {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "Berechnungen", NotificationManager.IMPORTANCE_LOW)
            )
        }
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(Texts.runningInBackground)
            .setOngoing(true)
            .setContentIntent(open)
            .build()
    }

    companion object {
        private const val ID = 1
        private const val CHANNEL_ID = "runs"
        private const val EXTRA_TITLE = "title"

        /** Upper bound of the wake lock (ms): 4 h, longer than any run the app allows. */
        private const val MAX_RUN_MS = 4L * 60 * 60 * 1000

        /**
         * Starts whose [onStartCommand] has not run yet. Like [stopRequested] only used on the
         * main thread (method channel and service callbacks).
         */
        private var pendingStarts = 0

        /** [stop] was called while a start was pending. */
        private var stopRequested = false

        fun start(context: Context, title: String) {
            stopRequested = false
            val intent = Intent(context, RunService::class.java).putExtra(EXTRA_TITLE, title)
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
                pendingStarts++
            } catch (_: Exception) {
                // Not allowed right now (e.g. app already in the background): the run continues
                // without the service.
            }
        }

        fun stop(context: Context) {
            if (pendingStarts > 0) {
                stopRequested = true
                return
            }
            context.stopService(Intent(context, RunService::class.java))
        }
    }
}

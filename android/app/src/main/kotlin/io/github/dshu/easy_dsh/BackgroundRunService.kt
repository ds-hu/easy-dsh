package io.github.dshu.easy_dsh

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
 * The foreground service that keeps the app process, and with it the local
 * PRoot `dsh web` process, alive while Easy DSH is backgrounded.
 *
 * A foreground service is the only supported way for Android to keep an app
 * process alive indefinitely; the ongoing notification is the user's receipt
 * for that and the reason the opt-in asks for the notification permission. A
 * partial wake lock keeps the CPU from sleeping while the Linux guest works.
 *
 * The service is deliberately not tied to the Flutter engine: the user asked
 * for DSH to keep running after the app UI goes away, so the service must
 * outlive the activity (and `android:stopWithTask="false"` in the manifest
 * keeps it when the task is swiped away). It is stopped through
 * [BackgroundRunChannel.deactivate], which the Dart controller calls when the
 * local server stops or the user turns the opt-in off. `START_NOT_STICKY` is
 * intentional: if the system kills the process the server is gone too, and a
 * revived service would show a notification for nothing.
 */
class BackgroundRunService : Service() {
    companion object {
        /** The notification channel; created on first use at low importance. */
        private const val CHANNEL_ID = "easy_dsh_background"

        /** The one ongoing notification id. */
        private const val NOTIFICATION_ID = 4711

        /** The wake lock tag, visible in `dumpsys power`. */
        private const val WAKE_LOCK_TAG = "EasyDSH:local-dsh"

        /** Intent extras carrying the notification text from Dart. */
        const val EXTRA_TITLE = "io.github.dshu.easy_dsh.background.TITLE"

        /** Intent extras carrying the notification text from Dart. */
        const val EXTRA_BODY = "io.github.dshu.easy_dsh.background.BODY"

        /**
         * Starts (or refreshes) the service with [title] and [body] on its
         * notification.
         *
         * Called from [BackgroundRunChannel] while the activity is visible: the
         * local server is always started from the foreground, so Android 12+'s
         * background-start restriction never applies to this call. A refusal
         * (for example a device policy denying foreground services) surfaces to
         * Dart as a platform error from the channel's `activate`.
         */
        @JvmStatic
        fun start(context: Context, title: String, body: String) {
            val intent = Intent(context, BackgroundRunService::class.java).apply {
                putExtra(EXTRA_TITLE, title)
                putExtra(EXTRA_BODY, body)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                // Before Android 8 a service started from a foreground app may
                // promote itself with startForeground in onStartCommand.
                context.startService(intent)
            }
        }

        /** Stops the service if it is running; its notification goes with it. */
        @JvmStatic
        fun stop(context: Context) {
            context.stopService(Intent(context, BackgroundRunService::class.java))
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private var title: String = ""
    private var body: String = ""

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        acquireWakeLock()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        intent?.getStringExtra(EXTRA_TITLE)?.let { title = it }
        intent?.getStringExtra(EXTRA_BODY)?.let { body = it }
        try {
            startForegroundCompat(buildNotification())
        } catch (error: RuntimeException) {
            // The platform refused the foreground service. Leave no
            // half-started service and no wake lock behind; the Dart side also
            // learns about a synchronous refusal from activate().
            android.util.Log.w("EasyDSH", "background service refused: ${error.message}")
            stopSelf()
        }
        return Service.START_NOT_STICKY
    }

    override fun onDestroy() {
        releaseWakeLock()
        try {
            stopForeground(Service.STOP_FOREGROUND_REMOVE)
        } catch (error: RuntimeException) {
            // The notification already belongs to the system here.
        }
        super.onDestroy()
    }

    /**
     * Promotes the service to the foreground with the right type for each
     * Android generation.
     *
     * Android 14+ requires an explicit `specialUse` type for a service that
     * keeps no media, location or data transfer alive; older releases accept
     * `FOREGROUND_SERVICE_TYPE_NONE` (API 29+) or no type at all.
     */
    private fun startForegroundCompat(notification: Notification) {
        when {
            Build.VERSION.SDK_INT >= 34 -> startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )

            Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q -> startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_NONE,
            )

            else -> startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun buildNotification(): Notification {
        ensureChannel()
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).apply {
                // Bring the existing task back instead of stacking a second
                // copy of the app on top of the local server.
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            Notification.Builder(this)
        }
        // The text is localized by the app (Dart) and passed in; the app's own
        // label is a truthful fallback if a process restart lost the strings.
        val shownTitle = if (title.isBlank()) {
            applicationInfo.loadLabel(packageManager).toString()
        } else {
            title
        }
        return builder
            .setSmallIcon(R.drawable.ic_background_run)
            .setContentTitle(shownTitle)
            .setContentText(if (body.isBlank()) null else body)
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setCategory(Notification.CATEGORY_SERVICE)
            .build()
    }

    /** Creates the low-importance channel; doing this repeatedly is harmless. */
    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java) ?: return
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            applicationInfo.loadLabel(packageManager),
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            setShowBadge(false)
            setSound(null, null)
        }
        manager.createNotificationChannel(channel)
    }

    /**
     * Takes a partial wake lock so the CPU keeps running the PRoot guest while
     * the screen is off. No timeout: the keep-alive ends when the user turns it
     * off or the local server stops, not on a clock.
     */
    @android.annotation.SuppressLint("WakelockTimeout")
    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        val power = getSystemService(PowerManager::class.java) ?: return
        wakeLock = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, WAKE_LOCK_TAG).apply {
            setReferenceCounted(false)
            acquire()
        }
    }

    private fun releaseWakeLock() {
        val lock = wakeLock ?: return
        wakeLock = null
        try {
            if (lock.isHeld) lock.release()
        } catch (error: RuntimeException) {
            // The lock may already have been released with the process.
        }
    }
}

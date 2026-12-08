package io.remls.thoth

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder
import android.os.PowerManager

// Keeps the app's process and CPU awake while a job runs, behind an ongoing
// notification that shows each job's status.
class JobService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf(startId)
            return START_NOT_STICKY
        }
        val lines = intent?.getStringArrayListExtra(EXTRA_LINES).orEmpty()
        startForeground(
            NOTIFICATION_ID,
            statusNotification(this, lines),
            ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
        )
        if (wakeLock == null) {
            val power = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "thoth:jobs")
                .apply { acquire(MAX_AWAKE_MS) }
        }
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        stopSelf()
    }

    override fun onDestroy() {
        wakeLock?.takeIf { it.isHeld }?.release()
        wakeLock = null
        super.onDestroy()
    }

    companion object {
        const val EXTRA_LINES = "lines"

        // A start command that stops the service once the commands queued
        // before it have run.
        const val ACTION_STOP = "io.remls.thoth.STOP_JOBS"
        const val STATUS_CHANNEL = "jobs"
        const val RESULT_CHANNEL = "results"
        const val UPDATE_CHANNEL = "updates"
        private const val NOTIFICATION_ID = 1
        private const val MAX_AWAKE_MS = 6L * 60 * 60 * 1000

        fun createChannels(context: Context) {
            val manager = context.getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(
                NotificationChannel(STATUS_CHANNEL, "Running jobs", NotificationManager.IMPORTANCE_LOW),
            )
            manager.createNotificationChannel(
                NotificationChannel(RESULT_CHANNEL, "Finished jobs", NotificationManager.IMPORTANCE_DEFAULT),
            )
            manager.createNotificationChannel(
                NotificationChannel(UPDATE_CHANNEL, "App updates", NotificationManager.IMPORTANCE_DEFAULT),
            )
        }

        private fun openApp(context: Context): PendingIntent = PendingIntent.getActivity(
            context,
            0,
            Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )

        fun statusNotification(context: Context, lines: List<String>): Notification =
            Notification.Builder(context, STATUS_CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_thoth)
                .setContentTitle("Thoth is working")
                .setContentText(lines.singleOrNull() ?: "${lines.size} jobs running")
                .setStyle(Notification.BigTextStyle().bigText(lines.joinToString("\n")))
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setContentIntent(openApp(context))
                .build()

        fun resultNotification(context: Context, title: String, text: String): Notification =
            Notification.Builder(context, RESULT_CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_thoth)
                .setContentTitle(title)
                .setContentText(text)
                .setStyle(Notification.BigTextStyle().bigText(text))
                .setAutoCancel(true)
                .setContentIntent(openApp(context))
                .build()
    }
}

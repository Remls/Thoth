package io.remls.thoth

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Typeface
import android.os.IBinder
import android.os.PowerManager
import android.text.SpannableStringBuilder
import android.text.Spanned
import android.text.style.StyleSpan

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
        val titles = intent?.getStringArrayListExtra(EXTRA_TITLES).orEmpty()
        val statuses = intent?.getStringArrayListExtra(EXTRA_STATUSES).orEmpty()
        val thoughts = intent?.getStringArrayListExtra(EXTRA_THOUGHTS).orEmpty()
        val percents = intent?.getIntegerArrayListExtra(EXTRA_PERCENTS).orEmpty()
        val jobs = titles.mapIndexed { i, title ->
            RunningJob(
                title,
                statuses.getOrElse(i) { "" },
                thoughts.getOrElse(i) { "" },
                percents.getOrElse(i) { -1 },
            )
        }
        startForeground(
            NOTIFICATION_ID,
            statusNotification(this, jobs),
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

    // A running job's title, status and the model's current thought, each
    // empty when there is none, and how far along it is in percent, or -1
    // when that is not known.
    data class RunningJob(val title: String, val status: String, val thought: String, val percent: Int)

    companion object {
        const val EXTRA_TITLES = "titles"
        const val EXTRA_STATUSES = "statuses"
        const val EXTRA_THOUGHTS = "thoughts"
        const val EXTRA_PERCENTS = "percents"

        // A start command that stops the service once the commands queued
        // before it have run.
        const val ACTION_STOP = "io.remls.thoth.STOP_JOBS"
        const val STATUS_CHANNEL = "jobs"
        const val RESULT_CHANNEL = "results"
        const val UPDATE_CHANNEL = "updates"
        const val EXTRA_OPEN = "io.remls.thoth.OPEN"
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

        // The job's status and thought, a line each, with [prefix] before
        // each line and the thought in italics.
        private fun SpannableStringBuilder.appendJob(job: RunningJob, prefix: String) {
            if (job.status.isNotEmpty()) {
                if (isNotEmpty()) append('\n')
                append(prefix).append(job.status)
            }
            if (job.thought.isNotEmpty()) {
                if (isNotEmpty()) append('\n')
                append(prefix)
                val start = length
                append(job.thought)
                setSpan(StyleSpan(Typeface.ITALIC), start, length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            }
        }

        fun statusNotification(context: Context, jobs: List<RunningJob>): Notification {
            val single = jobs.singleOrNull()
            val text = SpannableStringBuilder()
            if (single != null) {
                text.appendJob(single, "")
            } else {
                for (job in jobs) {
                    if (text.isNotEmpty()) text.append('\n')
                    text.append(job.title)
                    if (job.percent >= 0) text.append(", ${job.percent}%")
                    text.appendJob(job, "- ")
                }
            }
            return Notification.Builder(context, STATUS_CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_thoth)
                .setContentTitle(single?.title ?: "Thoth is working")
                .setContentText(single?.status ?: "${jobs.size} jobs running")
                .setStyle(Notification.BigTextStyle().bigText(text))
                .apply {
                    if (single != null) setProgress(100, maxOf(single.percent, 0), single.percent < 0)
                }
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setContentIntent(openApp(context))
                .build()
        }

        // Opens the recording at [recording], a path in the library, through
        // a pending intent of its own numbered [id].
        private fun openRecording(context: Context, id: Int, recording: String): PendingIntent =
            PendingIntent.getActivity(
                context,
                id,
                Intent(context, MainActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
                    .putExtra(EXTRA_OPEN, "recording:$recording"),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )

        fun resultNotification(
            context: Context,
            id: Int,
            title: String,
            text: String,
            recording: String?,
        ): Notification =
            Notification.Builder(context, RESULT_CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_thoth)
                .setContentTitle(title)
                .setContentText(text)
                .setStyle(Notification.BigTextStyle().bigText(text))
                .setAutoCancel(true)
                .setContentIntent(
                    if (recording == null) openApp(context) else openRecording(context, id, recording),
                )
                .build()
    }
}

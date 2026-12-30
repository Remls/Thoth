package io.remls.thoth

import android.Manifest
import android.app.Activity
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.drawable.Icon
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PersistableBundle
import android.provider.OpenableColumns
import android.util.Rational
import android.view.textclassifier.TextClassifier
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.AudioServiceActivity
import com.ryanheise.audioservice.R as AudioServiceR
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import kotlin.concurrent.thread

class MainActivity : AudioServiceActivity() {
    private var channel: MethodChannel? = null

    // The file being saved, and the Dart call waiting on it.
    private var saveSource: File? = null
    private var saveResult: MethodChannel.Result? = null

    private var askedToNotify = false

    // The title and text waiting for permission to post.
    private var pendingUpdate: Pair<String, String>? = null

    // Whether leaving the app shrinks the video into a floating window, and the video's size.
    private var pipChannel: MethodChannel? = null
    private var pipActive = false
    private var pipWidth = 0
    private var pipHeight = 0
    private var pipPlaying = false

    private val pipReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            pipChannel?.invokeMethod("action", intent.getStringExtra(EXTRA_PIP_ACTION))
        }
    }
    private var nextResultId = 100

    // Whether the job service has started since the last release.
    private var jobServiceStarted = false

    private var openChannel: MethodChannel? = null

    private var clipboardChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        VideoDownloads(this, flutterEngine.dartExecutor.binaryMessenger)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "thoth/share").also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "takePending" -> {
                        result.success(pending.toList())
                        pending.clear()
                    }
                    "copying" -> result.success(copying)
                    "takeText" -> {
                        result.success(pendingText)
                        pendingText = null
                    }
                    else -> result.notImplemented()
                }
            }
        }
        openChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "thoth/open").also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "take") {
                    result.success(pendingOpen)
                    pendingOpen = null
                } else {
                    result.notImplemented()
                }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "thoth/updates")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "notify" -> {
                        val update = call.argument<String>("title")!! to call.argument<String>("text")!!
                        if (canNotify()) {
                            notifyUpdate(update)
                        } else {
                            pendingUpdate = update
                            askToNotify()
                        }
                        result.success(null)
                    }
                    "abis" -> result.success(Build.SUPPORTED_ABIS.toList())
                    "install" -> {
                        val apk = File(call.argument<String>("path")!!)
                        val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
                        startActivity(
                            Intent(Intent.ACTION_VIEW)
                                .setDataAndType(uri, "application/vnd.android.package-archive")
                                .addFlags(
                                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                        Intent.FLAG_ACTIVITY_NEW_TASK,
                                ),
                        )
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        clipboardChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "thoth/clipboard").also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "linkStamp" -> result.success(copiedLinkStamp())
                    "copy" -> result.success(
                        copy(call.argument<String>("text")!!, call.argument<Boolean>("secret")!!),
                    )
                    else -> result.notImplemented()
                }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "thoth/artwork")
            .setMethodCallHandler { call, result ->
                if (call.method == "extract") {
                    val path = call.argument<String>("path")!!
                    val output = File(call.argument<String>("output")!!)
                    val video = call.argument<Boolean>("video")!!
                    thread {
                        val written = extractArtwork(path, output, video)
                        runOnUiThread { result.success(written) }
                    }
                } else {
                    result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "thoth/files")
            .setMethodCallHandler { call, result ->
                if (call.method == "saveAs") {
                    saveSource = File(call.argument<String>("path")!!)
                    saveResult = result
                    val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
                        .addCategory(Intent.CATEGORY_OPENABLE)
                        .setType(call.argument<String>("mimeType"))
                        .putExtra(Intent.EXTRA_TITLE, call.argument<String>("name"))
                    startActivityForResult(intent, REQUEST_SAVE)
                } else {
                    result.notImplemented()
                }
            }
        JobService.createChannels(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "thoth/jobs")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "keepAlive" -> {
                        askToNotify()
                        startForegroundService(
                            Intent(this, JobService::class.java)
                                .putStringArrayListExtra(
                                    JobService.EXTRA_TITLES,
                                    ArrayList(call.argument<List<String>>("titles")!!),
                                )
                                .putStringArrayListExtra(
                                    JobService.EXTRA_STATUSES,
                                    ArrayList(call.argument<List<String>>("statuses")!!),
                                )
                                .putStringArrayListExtra(
                                    JobService.EXTRA_THOUGHTS,
                                    ArrayList(call.argument<List<String>>("thoughts")!!),
                                )
                                .putIntegerArrayListExtra(
                                    JobService.EXTRA_PERCENTS,
                                    ArrayList(call.argument<List<Int>>("percents").orEmpty()),
                                ),
                        )
                        jobServiceStarted = true
                        result.success(null)
                    }
                    "release" -> {
                        if (jobServiceStarted) {
                            jobServiceStarted = false
                            try {
                                startService(
                                    Intent(this, JobService::class.java)
                                        .setAction(JobService.ACTION_STOP),
                                )
                            } catch (_: IllegalStateException) {
                            }
                        }
                        result.success(null)
                    }
                    "announce" -> {
                        val id = nextResultId++
                        getSystemService(NotificationManager::class.java).notify(
                            id,
                            JobService.resultNotification(
                                this,
                                id,
                                call.argument<String>("title")!!,
                                call.argument<String>("text")!!,
                                call.argument<String>("open"),
                            ),
                        )
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "thoth/screen")
            .setMethodCallHandler { call, result ->
                if (call.method == "landscape") {
                    requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
        pipChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "thoth/pip").also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "setVideo") {
                    pipActive = call.argument<Boolean>("active")!!
                    pipPlaying = call.argument<Boolean>("playing")!!
                    val width = call.argument<Int>("width")!!
                    val height = call.argument<Int>("height")!!
                    if (width > 0 && height > 0) {
                        pipWidth = width
                        pipHeight = height
                    }
                    setPictureInPictureParams(pipParams())
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
        }
        val filter = IntentFilter(ACTION_PIP)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(pipReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(pipReceiver, filter)
        }
        receive(intent)
    }

    // Writes a JPEG at most ARTWORK_SIDE pixels on its longer side: the frame a
    // tenth of the way into a video, or the cover inside a sound file. False
    // when there is none.
    private fun extractArtwork(path: String, output: File, video: Boolean): Boolean {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(path)
            val bitmap = if (video) {
                val ms = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0
                retriever.getScaledFrameAtTime(
                    ms * 100,
                    MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                    ARTWORK_SIDE,
                    ARTWORK_SIDE,
                )
            } else {
                retriever.embeddedPicture?.let { BitmapFactory.decodeByteArray(it, 0, it.size) }?.let {
                    val scale = ARTWORK_SIDE.toFloat() / maxOf(it.width, it.height)
                    if (scale >= 1) it
                    else Bitmap.createScaledBitmap(it, (it.width * scale).toInt(), (it.height * scale).toInt(), true)
                }
            } ?: return false
            output.outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG, 85, it) }
            return true
        } catch (e: RuntimeException) {
            return false
        } finally {
            retriever.release()
        }
    }

    // When the link on the clipboard was copied. Null when it holds none, and
    // before Android 12, which cannot tell without reading the clip.
    private fun copiedLinkStamp(): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return null
        val description = getSystemService(ClipboardManager::class.java).primaryClipDescription ?: return null
        if (description.classificationStatus != ClipDescription.CLASSIFICATION_COMPLETE) return null
        if (description.getConfidenceScore(TextClassifier.TYPE_URL) < 0.5f) return null
        return description.timestamp.toString()
    }

    // Clipboard previews hide a secret. Returns whether the system shows that
    // something was copied.
    private fun copy(text: String, secret: Boolean): Boolean {
        val clip = ClipData.newPlainText("", text)
        clip.description.extras = PersistableBundle().apply {
            putBoolean("android.content.extra.IS_SENSITIVE", secret)
        }
        getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) clipboardChannel?.invokeMethod("focused", null)
    }

    override fun onDestroy() {
        unregisterReceiver(pipReceiver)
        super.onDestroy()
    }

    private fun pipAction(action: String, requestCode: Int, icon: Int, title: String): RemoteAction {
        val intent = PendingIntent.getBroadcast(
            this,
            requestCode,
            Intent(ACTION_PIP).setPackage(packageName).putExtra(EXTRA_PIP_ACTION, action),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return RemoteAction(Icon.createWithResource(this, icon), title, title, intent)
    }

    // Clamped to the range Android accepts.
    private fun pipAspectRatio(): Rational? {
        if (pipWidth <= 0 || pipHeight <= 0) return null
        return when {
            pipWidth * 100L > pipHeight * 239L -> Rational(239, 100)
            pipHeight * 100L > pipWidth * 239L -> Rational(100, 239)
            else -> Rational(pipWidth, pipHeight)
        }
    }

    private fun pipParams(): PictureInPictureParams {
        val builder = PictureInPictureParams.Builder()
        pipAspectRatio()?.let { builder.setAspectRatio(it) }
        builder.setActions(
            listOf(
                pipAction("back", 10, AudioServiceR.drawable.audio_service_fast_rewind, "Back 10 seconds"),
                if (pipPlaying) {
                    pipAction("pause", 11, AudioServiceR.drawable.audio_service_pause, "Pause")
                } else {
                    pipAction("play", 12, AudioServiceR.drawable.audio_service_play_arrow, "Play")
                },
                pipAction("forward", 13, AudioServiceR.drawable.audio_service_fast_forward, "Forward 10 seconds"),
            ),
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setAutoEnterEnabled(pipActive)
            builder.setSeamlessResizeEnabled(true)
        }
        return builder.build()
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S && pipActive) {
            enterPictureInPictureMode(pipParams())
        }
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        pipChannel?.invokeMethod("modeChanged", isInPictureInPictureMode)
    }

    // Android asks for this from version 13.
    private fun canNotify() = Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
        checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

    // Asks once per launch.
    private fun askToNotify() {
        if (askedToNotify) return
        askedToNotify = true
        if (!canNotify()) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST_NOTIFY)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQUEST_NOTIFY) return
        val update = pendingUpdate ?: return
        pendingUpdate = null
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) notifyUpdate(update)
    }

    // Tapping it opens the About page.
    private fun notifyUpdate(update: Pair<String, String>) {
        val open = PendingIntent.getActivity(
            this,
            1,
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
                .putExtra(JobService.EXTRA_OPEN, "about"),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        getSystemService(NotificationManager::class.java).notify(
            UPDATE_NOTIFICATION_ID,
            android.app.Notification.Builder(this, JobService.UPDATE_CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_thoth)
                .setContentTitle(update.first)
                .setContentText(update.second)
                .setAutoCancel(true)
                .setContentIntent(open)
                .build(),
        )
    }

    // Opens the share sheet in a task of its own. Android then reports a
    // cancelled result straight away.
    @Deprecated("Deprecated in Java")
    override fun startActivityForResult(intent: Intent, requestCode: Int, options: Bundle?) {
        if (intent.action == Intent.ACTION_CHOOSER) {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_MULTIPLE_TASK)
        }
        @Suppress("DEPRECATION")
        super.startActivityForResult(intent, requestCode, options)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_SAVE) return
        val source = saveSource
        val result = saveResult
        saveSource = null
        saveResult = null
        val uri = data?.data
        if (source == null || result == null) return
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(false)
            return
        }
        thread {
            try {
                contentResolver.openOutputStream(uri)!!.use { output ->
                    source.inputStream().use { input -> input.copyTo(output) }
                }
                runOnUiThread { result.success(true) }
            } catch (e: Exception) {
                runOnUiThread { result.error("save_failed", e.message, null) }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        receive(intent)
    }

    @Suppress("DEPRECATION")
    private fun sharedUris(intent: Intent): List<Uri> = when (intent.action) {
        Intent.ACTION_SEND -> listOfNotNull(intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
        Intent.ACTION_SEND_MULTIPLE ->
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
        else -> emptyList()
    }

    private fun receive(intent: Intent?) {
        if (intent == null || intent.getBooleanExtra(EXTRA_HANDLED, false)) return
        intent.getStringExtra(JobService.EXTRA_OPEN)?.let { open ->
            intent.putExtra(EXTRA_HANDLED, true)
            pendingOpen = open
            openChannel?.invokeMethod("tapped", null)
            return
        }
        val uris = sharedUris(intent)
        val text = intent.getStringExtra(Intent.EXTRA_TEXT)
        if (uris.isEmpty() && intent.action == Intent.ACTION_SEND && text != null) {
            intent.putExtra(EXTRA_HANDLED, true)
            pendingText = text
            channel?.invokeMethod("shared", null)
            return
        }
        if (uris.isEmpty()) return
        intent.putExtra(EXTRA_HANDLED, true)
        copying += uris.size
        channel?.invokeMethod("shared", null)
        thread {
            val paths = uris.map { copyToCache(it) ?: "" }
            runOnUiThread {
                copying -= uris.size
                pending.addAll(paths)
                channel?.invokeMethod("shared", null)
            }
        }
    }

    private fun displayName(uri: Uri): String? {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst() && !it.isNull(0)) return it.getString(0)
        }
        return uri.lastPathSegment
    }

    private fun copyToCache(uri: Uri): String? {
        val dir = File(cacheDir, "shared/${UUID.randomUUID()}")
        return try {
            val target = File(dir.apply { mkdirs() }, File(displayName(uri) ?: "shared").name)
            contentResolver.openInputStream(uri)!!.use { input ->
                target.outputStream().use { output -> input.copyTo(output) }
            }
            target.path
        } catch (e: Exception) {
            dir.deleteRecursively()
            null
        }
    }

    private companion object {
        // Paths of shared files in the cache, waiting for Dart. An empty string
        // stands for a file that could not be read.
        val pending = mutableListOf<String>()

        var copying = 0

        // Waiting for Dart to take it.
        var pendingText: String? = null

        // Waiting for Dart to take it.
        var pendingOpen: String? = null

        const val EXTRA_HANDLED = "io.remls.thoth.HANDLED"
        const val ARTWORK_SIDE = 640
        const val REQUEST_SAVE = 1
        const val REQUEST_NOTIFY = 2
        const val ACTION_PIP = "io.remls.thoth.PIP_ACTION"
        const val EXTRA_PIP_ACTION = "action"
        const val UPDATE_NOTIFICATION_ID = 3
    }
}

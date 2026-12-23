package io.remls.thoth

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.webkit.CookieManager
import android.os.Handler
import android.os.Looper
import com.yausername.ffmpeg.FFmpeg
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLException
import com.yausername.youtubedl_android.YoutubeDLRequest
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File
import java.io.IOException
import kotlin.concurrent.thread

// yt-dlp on the thoth/ytdlp channel. Each call runs on its own thread, and
// the first one unpacks yt-dlp, Python and FFmpeg.
class VideoDownloads(private val activity: Activity, messenger: BinaryMessenger) {
    private val context: Context = activity.applicationContext

    // The cookies yt-dlp sends: those from signing in, then the imported file.
    private val cookies = File(context.noBackupFilesDir, "ytdlp-cookies.txt")
    private val imported = File(context.noBackupFilesDir, "ytdlp-cookies-imported.txt")

    private val channel = MethodChannel(messenger, "thoth/ytdlp")
    private val main = Handler(Looper.getMainLooper())

    init {
        channel.setMethodCallHandler { call, result ->
            // Runs [work] off the main thread and replies with what it returns,
            // or with null when that is nothing.
            fun run(work: () -> Any?) = thread {
                val reply = runCatching(work)
                main.post {
                    reply.fold(
                        { result.success(it.takeUnless { value -> value is Unit }) },
                        {
                            val code = if (it is YoutubeDL.CanceledException) "cancelled" else "failed"
                            result.error(code, it.message ?: it.toString(), null)
                        },
                    )
                }
            }
            when (call.method) {
                "info" -> run {
                    info(
                        call.argument<String>("url")!!,
                        call.argument<String>("id")!!,
                        call.argument<List<String>>("options")!!,
                    )
                }
                "download" -> run {
                    download(
                        call.argument<String>("url")!!,
                        File(call.argument<String>("dir")!!),
                        call.argument<String>("id")!!,
                        call.argument<String>("section"),
                        call.argument<String>("saved")?.let(::File)?.takeIf { it.exists() },
                        call.argument<List<String>>("options")!!,
                    )
                }
                "cancel" -> {
                    YoutubeDL.destroyProcessById(call.argument<String>("id")!!)
                    result.success(null)
                }
                "version" -> run { version() }
                "update" -> run { update() }
                "signIn" -> {
                    val url = call.argument<String>("url")!!
                    SignInActivity.onClosed = { done ->
                        result.success(done && !CookieManager.getInstance().getCookie(url).isNullOrEmpty())
                    }
                    activity.startActivity(
                        Intent(activity, SignInActivity::class.java).putExtra(SignInActivity.EXTRA_URL, url),
                    )
                }
                "writeCookies" -> run { writeCookies(call.argument<List<String>>("hosts")!!) }
                "signOut" -> run { signOut(call.argument<String>("host")!!) }
                "signOutAll" -> run { signOutAll() }
                "importCookies" -> run { importCookies(File(call.argument<String>("path")!!)) }
                "forgetImport" -> run { imported.delete() }
                else -> result.notImplemented()
            }
        }
    }

    private fun ready() {
        YoutubeDL.init(context)
        FFmpeg.init(context)
    }

    // Sends a line yt-dlp printed for the call named [id].
    private fun sendLine(id: String, line: String) {
        if (line.isBlank()) return
        main.post { channel.invokeMethod("line", mapOf("id" to id, "line" to line)) }
    }

    // The details of the recording at [url], sending each line yt-dlp prints.
    // Leaves all yt-dlp read in the file "saved" names, and deletes those
    // from earlier calls once they are old.
    private fun info(url: String, id: String, options: List<String>): Map<String, Any?> {
        ready()
        val old = System.currentTimeMillis() - SAVED_FOR
        context.cacheDir.listFiles { it -> it.name.startsWith(SAVED_PREFIX) && it.lastModified() < old }
            ?.forEach { it.delete() }
        val file = File(context.cacheDir, "$SAVED_PREFIX${System.nanoTime()}.json")
        try {
            val request = choosing(YoutubeDLRequest(url), options)
                .addOption("--simulate")
                .addCommands(listOf("--print-to-file", "%()j", file.absolutePath))
            YoutubeDL.execute(request, id) { _, _, line -> sendLine(id, line) }
            val info = JSONObject(file.readText())
            fun text(key: String) = info.optString(key).ifEmpty { null }
            fun number(key: String) = info.optDouble(key).takeUnless { it.isNaN() }
            return mapOf(
                "title" to (text("title") ?: text("fulltitle")),
                "duration" to number("duration"),
                "formats" to formats(info),
                "ext" to text("ext"),
                "site" to text("extractor_key"),
                "saved" to file.absolutePath,
            )
        } catch (e: Throwable) {
            file.delete()
            throw e
        }
    }

    // The files the site has of the recording [info] describes, without
    // those that are only pictures or are protected.
    private fun formats(info: JSONObject): List<Map<String, Any?>> {
        val all = info.optJSONArray("formats") ?: return emptyList()
        val length = info.optDouble("duration")
        return (0 until all.length()).map { all.getJSONObject(it) }.mapNotNull { format ->
            fun text(key: String) = if (format.isNull(key)) null else format.optString(key)
            fun number(key: String) = format.optDouble(key).takeUnless { it.isNaN() }
            if (text("vcodec") == "none" && text("acodec") == "none") return@mapNotNull null
            if (format.opt("has_drm") == true) return@mapNotNull null
            val bytes = number("filesize") ?: number("filesize_approx")
                ?: number("tbr")?.let { it * 125 * length }?.takeUnless { it.isNaN() }
            mapOf(
                "ext" to text("ext"),
                "width" to number("width"),
                "height" to number("height"),
                "vcodec" to text("vcodec"),
                "acodec" to text("acodec"),
                "fps" to number("fps"),
                "channels" to number("audio_channels"),
                "language" to number("language_preference"),
                "rank" to number("quality"),
                "bytes" to bytes?.toLong(),
            )
        }
    }

    // One recording, picked by [options], in MP4 when picture and sound are
    // merged.
    private fun choosing(request: YoutubeDLRequest, options: List<String>): YoutubeDLRequest = request
        .addOption("--no-playlist")
        .addCommands(options)
        .addOption("--merge-output-format", "mp4")
        .apply { if (cookies.exists()) addOption("--cookies", cookies.absolutePath) }

    // Writes the cookies the WebView holds for [hosts], then the imported
    // file, in the Netscape format yt-dlp reads. Deletes the file when there
    // are none.
    private fun writeCookies(hosts: List<String>) {
        val manager = CookieManager.getInstance()
        val expires = System.currentTimeMillis() / 1000 + 365L * 24 * 60 * 60
        val lines = buildList {
            for (host in hosts) {
                val header = manager.getCookie("https://$host") ?: continue
                for (pair in header.split(";")) {
                    val name = pair.substringBefore("=").trim()
                    if (name.isEmpty()) continue
                    val value = pair.substringAfter("=", "").trim()
                    add(".$host\tTRUE\t/\tTRUE\t$expires\t$name\t$value")
                }
            }
            if (imported.exists()) {
                addAll(imported.readLines().filter { it.isNotBlank() && !it.startsWith("# ") && it != "#" })
            }
        }
        if (lines.isEmpty()) {
            cookies.delete()
        } else {
            cookies.writeText((listOf("# Netscape HTTP Cookie File") + lines).joinToString("\n", postfix = "\n"))
        }
    }

    // Expires the WebView's cookies for [host].
    private fun signOut(host: String) {
        val manager = CookieManager.getInstance()
        for (url in listOf("https://$host", "https://www.$host")) {
            val header = manager.getCookie(url) ?: continue
            for (pair in header.split(";")) {
                val name = pair.substringBefore("=").trim()
                if (name.isEmpty()) continue
                for (domain in listOf("", "; Domain=.$host")) {
                    manager.setCookie(url, "$name=; Max-Age=0; Path=/$domain")
                }
            }
        }
        manager.flush()
    }

    // Clears every WebView cookie and both cookie files.
    private fun signOutAll() {
        val manager = CookieManager.getInstance()
        val latch = java.util.concurrent.CountDownLatch(1)
        main.post { manager.removeAllCookies { latch.countDown() } }
        latch.await()
        manager.flush()
        cookies.delete()
        imported.delete()
    }

    // Keeps a copy of the cookies file at [source]. Returns whether it holds
    // any cookies.
    private fun importCookies(source: File): Boolean {
        val rows = source.readLines().filter { line ->
            !line.startsWith("#") || line.startsWith("#HttpOnly_")
        }.filter { it.split("\t").size == 7 }
        if (rows.isEmpty()) return false
        imported.writeText(rows.joinToString("\n", postfix = "\n"))
        return true
    }

    // Downloads the recording at [url] into [dir] and returns its path. With
    // a [section], downloads only that part, as --download-sections takes it.
    // With [saved], a file [info] left, does not read the link again.
    private fun download(
        url: String,
        dir: File,
        id: String,
        section: String?,
        saved: File?,
        options: List<String>,
    ): String {
        ready()
        dir.mkdirs()
        val target = if (saved == null) YoutubeDLRequest(url) else YoutubeDLRequest(emptyList<String>())
        val request = choosing(target, options)
            .apply { if (saved != null) addOption("--load-info-json", saved.absolutePath) }
            .addOption("--no-mtime")
            .addOption("--newline")
            .addOption("-o", File(dir, "video.%(ext)s").absolutePath)
            .apply { if (section != null) addOption("--download-sections", section) }
        var sent = -1
        YoutubeDL.execute(request, id) { progress, _, line ->
            if (!line.startsWith("[download]")) sendLine(id, line)
            val percent = progress.toInt()
            if (percent != sent) {
                sent = percent
                main.post {
                    channel.invokeMethod("progress", mapOf("id" to id, "progress" to progress / 100.0))
                }
            }
        }
        val files = dir.listFiles().orEmpty().filter {
            it.isFile && !it.name.endsWith(".part") && !it.name.endsWith(".ytdl")
        }
        return files.singleOrNull()?.absolutePath
            ?: throw IllegalStateException("The download left ${files.size} files")
    }

    // The version of yt-dlp in use, as yt-dlp names it.
    private fun version(): String {
        ready()
        return YoutubeDL.version(context)
            ?: YoutubeDL.execute(YoutubeDLRequest(emptyList<String>()).addOption("--version")).out.trim()
    }

    // Installs the latest stable yt-dlp, and returns its version, or null when
    // the one in use is the latest.
    private fun update(): String? {
        ready()
        val status = try {
            YoutubeDL.updateYoutubeDL(context, YoutubeDL.UpdateChannel.STABLE)
        } catch (e: YoutubeDLException) {
            if (e.cause is IOException) throw IOException("Network error. Check the internet connection.")
            throw e
        }
        return if (status == YoutubeDL.UpdateStatus.DONE) YoutubeDL.version(context) else null
    }

    private companion object {
        const val SAVED_PREFIX = "ytdlp-info-"

        // How long a saved file is kept, in milliseconds.
        const val SAVED_FOR = 6 * 60 * 60 * 1000L
    }
}

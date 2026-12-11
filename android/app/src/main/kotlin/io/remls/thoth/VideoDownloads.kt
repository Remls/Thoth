package io.remls.thoth

import android.content.Context
import android.os.Handler
import android.os.Looper
import com.yausername.ffmpeg.FFmpeg
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLException
import com.yausername.youtubedl_android.YoutubeDLRequest
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import kotlin.concurrent.thread

// yt-dlp on the thoth/ytdlp channel. Each call runs on its own thread, and
// the first one unpacks yt-dlp, Python and FFmpeg.
class VideoDownloads(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "thoth/ytdlp")
    private val main = Handler(Looper.getMainLooper())

    init {
        channel.setMethodCallHandler { call, result ->
            fun run(work: () -> Any?) = thread {
                val reply = runCatching(work)
                main.post {
                    reply.fold(
                        { result.success(it) },
                        {
                            val code = if (it is YoutubeDL.CanceledException) "cancelled" else "failed"
                            result.error(code, it.message ?: it.toString(), null)
                        },
                    )
                }
            }
            when (call.method) {
                "info" -> run { info(call.argument<String>("url")!!) }
                "download" -> run {
                    download(
                        call.argument<String>("url")!!,
                        File(call.argument<String>("dir")!!),
                        call.argument<String>("id")!!,
                    )
                }
                "cancel" -> {
                    YoutubeDL.destroyProcessById(call.argument<String>("id")!!)
                    result.success(null)
                }
                "version" -> run { version() }
                "update" -> run { update() }
                else -> result.notImplemented()
            }
        }
    }

    private fun ready() {
        YoutubeDL.init(context)
        FFmpeg.init(context)
    }

    private fun info(url: String): Map<String, Any?> {
        ready()
        val info = YoutubeDL.getInfo(YoutubeDLRequest(url).addOption("--no-playlist"))
        return mapOf("title" to (info.title ?: info.fulltitle), "duration" to info.duration)
    }

    // Downloads the video at [url] into [dir] as one MP4 of at most 480p,
    // H.264 and AAC where the site has them, and returns its path.
    private fun download(url: String, dir: File, id: String): String {
        ready()
        dir.mkdirs()
        val request = YoutubeDLRequest(url)
            .addOption("--no-playlist")
            .addOption("--no-mtime")
            .addOption("--newline")
            .addOption("-S", "res:480,vcodec:h264,acodec:aac")
            .addOption("--merge-output-format", "mp4")
            .addOption("-o", File(dir, "video.%(ext)s").absolutePath)
        var sent = -1
        YoutubeDL.execute(request, id) { progress, _, _ ->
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
}

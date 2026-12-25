package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import java.io.DataInputStream
import java.io.DataOutputStream
import java.util.Base64

private class Detection(val sample: ByteArray) : RuntimeException()

internal object NetworkProxy {
    var playback = ProxyPolicy.DEFAULT
    var browser = ProxyPolicy.DEFAULT
}

internal data class PlaybackFailure(val reason: String, val stage: String, val detail: String, val httpStatus: Int = 0,
    val exceptionType: String = "", val sourceCode: String = "") {
    companion object {
        fun from(error: Throwable, stage: String) = (error as? PlaybackFailureException)?.failure ?:
            PlaybackFailure("unknown", stage, "", exceptionType = error.javaClass.simpleName)
    }
}
internal class PlaybackFailureException(val failure: PlaybackFailure, cause: Throwable? = null) : java.io.IOException(failure.detail, cause)

private const val LIMIT = 48 * 1024 * 1024

/** One private session per owner, no listening socket or command-line credentials. */
private class Session {
    var film = FilmSession()
    val comments = BilibiliDanmaku()
    val phone = PhoneForm()
    val player = PlayerSession()
    val archive = ArchiveKeys()
    val receiver = WindowsAirplay()
    var remote: WindowsRemote? = null
    var web: WindowsWeb? = null
    var subtitles: WindowsSubtitles? = null
    var library: WindowsLibrary? = null
    var disc: WindowsDisc? = null
    val voices = WindowsVoices()
    fun dispatch(q: JSONObject): JSONObject = when (val op = q.getString("op")) {
        "remote" -> (remote ?: WindowsRemote().also { remote=it }).dispatch(q)
        "web_events","web_resolve","web_status","web_cancel","web_open","web_opened","web_release" ->
            (web ?: WindowsWeb().also { web=it }).dispatch(q)
        "air_start","air_poll","air_stop" -> receiver.dispatch(q)
        "subtitle_run","subtitle_poll","subtitle_uploaded","subtitle_cancel","subtitle_storage" ->
            (subtitles ?: WindowsSubtitles().also { subtitles=it }).dispatch(q)
        "library" -> (library ?: WindowsLibrary().also { library=it }).dispatch(q)
        "smb_home" -> WindowsHome.find(q)
        "smb_name" -> WindowsHome.name(q)
        "disc_image" -> (disc ?: WindowsDisc().also { disc=it }).dispatch(q)
        "film" -> FilmSession().also { film = it }.init(q)
        "commit" -> film.commit(q)
        "srt" -> film.srt(q)
        "decode" -> {
            val result = SubtitleEncoding.decode(Base64.getDecoder().decode(q.getString("bytes")),
                q.optString("charset", "auto"), q.optString("language")) { sample ->
                if (q.optBoolean("sample")) throw Detection(sample)
                val detected = q.optJSONObject("detected") ?: JSONObject()
                detected.keys().asSequence().take(64).map {
                    SubtitleEncoding.Guess(it, detected.getInt(it).coerceIn(0,100))
                }.toList()
            }
            JSONObject().put("text", result.bytes.toString(Charsets.UTF_8)).put("charset", result.charset)
        }
        "capture" -> {
            val layout = CaptureFormat.clean(q.getJSONObject("mode"), true)
            val out = JSONObject().put("mode",layout.toString())
            if (q.optBoolean("picture")) {
                // The shared encoder emits the same chunk for any PNG IHDR.
                // Supply just the prefix, then splice the chunk after the real IHDR.
                val prefix = Base64.getDecoder().decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwC")
                val bytes = java.io.ByteArrayOutputStream()
                CaptureFormat.png(prefix.inputStream(), bytes, layout)
                out.put("chunk", Base64.getEncoder().encodeToString(bytes.toByteArray().copyOfRange(33, bytes.size())))
            }
            if (q.has("source")) out.put("base",ClipExportName.base(q.getString("source"),q.getLong("start"),q.getLong("end")))
            out
        }
        "voice_list","voice_rename","voice_delete","voice_save","voice_failed","voice_track","voice_scan","voice_frames","voice_manual",
        "voice_trim","voice_captions","voice_sample","voice_lines" -> voices.dispatch(q)
        "capture_read" -> JSONObject().put("mode",CaptureFormat.read(Base64.getDecoder().decode(q.getString("prefix")).inputStream()))
        "archive_keys" -> archive.dispatch(q)
        "media" -> MediaSession.run(q)
        "fetch" -> JSONObject().put("id", comments.fetch(q.getString("cid"), q.getInt("segment")))
        "poll" -> JSONObject().put("value", comments.poll(q.getInt("id")))
        "cancel" -> JSONObject().also { comments.cancel(q.getInt("id")) }
        "phone_start" -> phone.start(q.getJSONObject("spec"))
        "phone_poll" -> phone.poll()
        "phone_stop" -> JSONObject().also { phone.stop() }
        else -> player.handle(op, q)
    }
}

fun main() {
    val input = DataInputStream(System.`in`.buffered())
    val output = DataOutputStream(System.out.buffered())
    fun reply(bytes: ByteArray) {
        require(bytes.size in 1..LIMIT)
        output.writeInt(Integer.reverseBytes(bytes.size))
        output.write(bytes)
        output.flush()
    }
    fun receive(): JSONObject {
        val size = Integer.reverseBytes(input.readInt())
        if (size !in 1..LIMIT) throw java.io.IOException()
        val data = ByteArray(size)
        input.readFully(data)
        return JSONObject(data.toString(Charsets.UTF_8))
    }
    val session = Session()
    try {
        while (true) {
            val packet = receive()
            val result = try {
                if (packet.has("proxy")) {
                    val settings = ProxySettings.parse(packet.getString("proxy"))
                    NetworkProxy.playback = settings.playback
                    NetworkProxy.browser = settings.browser
                }
                val response = if (packet.optString("op") == "move") {
                    WindowsMove { reply(it.toString().toByteArray(Charsets.UTF_8)); receive() }.execute(packet)
                } else session.dispatch(packet)
                response.put("success", true).toString()
            } catch (e: Detection) {
                JSONObject().put("success",true).put("sample",Base64.getEncoder().encodeToString(e.sample)).toString()
            } catch (e: MediaServerFailure) {
                JSONObject().put("error", e.code).put("status", e.httpStatus)
                    .put("transport", MediaServerConnectTrace.transportCategory(e.transportError)).toString()
            } catch (_: Exception) { "{}" }
            reply(result.toByteArray(Charsets.UTF_8))
        }
    } catch (_: java.io.IOException) {
        // The player closed the pipe.
    } finally {
        session.web?.close()
        session.subtitles?.close()
        session.library?.close()
        session.disc?.close()
        session.remote?.close()
        session.receiver.close()
        session.player.close()
        session.phone.stop()
        session.comments.close()
    }
}

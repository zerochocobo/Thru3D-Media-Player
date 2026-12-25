package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.nio.file.AccessDeniedException
import java.nio.file.FileAlreadyExistsException
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.StandardOpenOption
import java.nio.file.attribute.BasicFileAttributes

/** The playback owner supplies the destination. The UI can only identify one of this movie's downloads. */
internal object SubtitleExport {
    /** [replace] takes the size of the file to give way: only a place that can swap one file safely has it.
     *  A place that cannot is [dated]: generated text whose name is taken goes under one with the time in it. */
    class Target(val video: String, val replace: ((CopyInput, CloudCancellation, Long) -> String)? = null,
                 val dated: Boolean = false, val write: (CopyInput, CloudCancellation) -> String)
    /** What the queue left under a name before. */
    class Left(val size: Long, val digest: String)
    class Failure(val code: String) : IOException(code)

    fun matches(track: SidecarSubtitles.Track, uri: String): Boolean = runCatching {
        val name = DownloadedSubtitleStore.filename(uri) ?: return false
        DownloadedSubtitleStore.digest(SubtitleTextSources.read(track.location)) == name.substringBefore('.')
    }.getOrDefault(false)

    /** A [stamp] goes before the language, which stays last where other players look for it. */
    fun name(video: String, language: String, format: String, stamp: String = ""): String {
        val stem = video.substringBeforeLast('.', "")
        if (video.substringAfterLast('.').lowercase() !in DlnaClient.VIDEO_EXTENSIONS ||
            video.endsWith(".iso", true) || stem.isBlank()) throw Failure("export_source")
        val lang = language.takeIf { it.matches(Regex("[a-zA-Z]{2,3}(-[a-zA-Z0-9]{2,8}){0,2}")) } ?: "und"
        val result = if (stamp.isEmpty()) "$stem.$lang.$format" else "$stem.$stamp.$lang.$format"
        if (format !in setOf("srt", "ass", "ssa", "vtt") || !stamp.all { it.isDigit() || it == '-' } ||
            !LocalFileCopy.validFolderName(result, true))
            throw Failure("export_name")
        return result
    }

    fun run(store: DownloadedSubtitleStore, key: String, uri: String, target: Target?, cache: File,
            stop: CloudCancellation): JSONObject {
        fun error(code: String) = JSONObject().put("error", code)
        return try {
            if (target == null) return error("export_source")
            val track = try { store.open(key, uri) } catch (_: Exception) { return error("export_missing") }
            val source = File(track.location)
            val filename = name(target.video, track.language, source.extension)
            if (source.length() !in 1L..SubtitleEncoding.MAX_BYTES.toLong()) return error("export_missing")
            val bytes = source.readBytes()
            if (DownloadedSubtitleStore.digest(bytes) != source.nameWithoutExtension) return error("export_missing")
            stop.checkActive()
            val failed = publish(target, filename, bytes, cache, stop)
            if (failed.isNotEmpty()) return error(failed)
            try { store.recordExport(key, uri, filename) }
            catch (_: Exception) { return error("export_record") }
            JSONObject().put("exported", filename).put("exports", JSONObject(store.exports(key)))
        } catch (e: Exception) { error(code(e)) }
    }

    /** Whole-film subtitles made on the headset have no store row: the queue supplies the text.
     *  Returns the written name, or throws [Failure] with the same codes as a download.
     *  [left] is what the queue left beside this film before. With [swap], new text takes that file's
     *  place where the target can; a dated target writes beside a taken name instead. */
    fun generated(target: Target?, language: String, text: ByteArray, cache: File, stop: CloudCancellation,
                  left: Map<String, Left> = emptyMap(), swap: Boolean = false, now: Long = System.currentTimeMillis()): String {
        if (target == null) throw Failure("export_source")
        if (text.size !in 1..SubtitleEncoding.MAX_BYTES) throw Failure("export_missing")
        val digest = DownloadedSubtitleStore.digest(text)
        val plain = name(target.video, language, "srt")
        val stem = target.video.substringBeforeLast('.')
        // The same text left under a name before goes back there if it is gone, and nowhere else.
        val kept = left.entries.firstOrNull {
            it.value.digest == digest && it.key.startsWith("$stem.") && it.key.endsWith(plain.substring(stem.length))
        }?.key
        fun put(filename: String, replace: Long) =
            try { publish(target, filename, text, cache, stop, replace) } catch (e: Exception) {
                code(e).also { CloudRequestTrail.record("subtitle_export stage=failed code=$it ${label(e)}") }
            }
        val first = kept ?: plain
        val before = left[first]
        var failed = put(first, if (swap && before != null && before.digest != digest) before.size else -1)
        if (failed.isEmpty()) return first
        if (failed != "export_exists" || kept != null || !target.dated) throw Failure(failed)
        val dated = name(target.video, language, "srt",
            java.text.SimpleDateFormat("yyyyMMdd-HHmmss", java.util.Locale.US).format(java.util.Date(now)))
        failed = put(dated, -1)
        if (failed.isNotEmpty()) throw Failure(failed)
        return dated
    }

    fun srt(cues: List<ListeningPolicy.Cue>, line: (ListeningPolicy.Cue) -> String): ByteArray {
        fun stamp(seconds: Double): String {
            val ms = Math.round(seconds.coerceAtLeast(0.0) * 1000)
            return "%02d:%02d:%02d,%03d".format(ms / 3600000, ms / 60000 % 60, ms / 1000 % 60, ms % 1000)
        }
        val out = StringBuilder()
        var number = 0
        for (cue in cues) {
            val text = line(cue).lines().map(String::trim).filter(String::isNotEmpty).joinToString("\n")
            if (text.isEmpty() || cue.end <= cue.start) continue
            out.append(++number).append('\n').append(stamp(cue.start)).append(" --> ").append(stamp(cue.end)).append('\n').append(text).append("\n\n")
        }
        return out.toString().toByteArray(Charsets.UTF_8)
    }

    /** Empty on success. Both SMB and the cloud core require the local leaf to match the published name. */
    private fun publish(target: Target, filename: String, bytes: ByteArray, cache: File, stop: CloudCancellation,
                        replace: Long = -1): String {
        val folder = Files.createTempDirectory(cache.canonicalFile.toPath(), "subtitle-").toFile()
        val staged = File(folder, filename)
        val outcome = try {
            staged.writeBytes(bytes)
            stop.checkActive()
            val input = CopyInput(staged, bytes.size.toLong(), staged.lastModified())
            val first = target.write(input, stop)
            val again = target.replace
            if (first == "exists" && replace > 0 && again != null) again(input, stop, replace) else first
        } finally { staged.delete(); folder.delete() }
        return when (outcome) {
            "copied" -> ""
            "exists" -> "export_exists"
            // The copier's input is the staged subtitle. Video checks throw Failure directly.
            "changed" -> {
                CloudRequestTrail.record("subtitle_export stage=staging_changed")
                "export_failed"
            }
            "folder" -> "export_folder"
            "check" -> "export_check"
            else -> "export_failed"
        }.also { if (it.isNotEmpty()) CloudRequestTrail.record("subtitle_export stage=write code=$it") }
    }

    /** What a report may say about a failure: its kind, the cloud core's step and 115's own number, never text. */
    fun label(e: Exception): String {
        val cloud = e as? CloudFailure ?: return "type=${e.javaClass.simpleName}"
        val step = Regex("(?m)^[a-z]+115\\.[a-z]+$").find(cloud.detail)?.value.orEmpty()
        val number = Regex("115 code: (-?\\d+)").find(cloud.detail)?.groupValues?.get(1).orEmpty()
        return "reason=${cloud.reason} http=${cloud.httpStatus} step=$step provider=$number"
    }

    private fun code(e: Exception): String = when {
        e is Failure -> e.code
        e is FileAlreadyExistsException -> "export_exists"
        e is SmbFileCopy.Unconfirmed -> "export_check"
        e is CloudFailure -> when {
            e.reason == "cloud_login_required" || e.httpStatus == 401 -> "export_login"
            e.httpStatus == 403 -> "export_denied"
            e.reason in setOf("cloud_file_missing", "cloud_file_changed", "cloud_file_ambiguous") -> "export_changed"
            e.reason == "cloud_folder_too_large" -> "export_large"
            else -> "export_failed"
        }
        e is SecurityException || e is AccessDeniedException || SmbClientPolicy.needsCredentials(e) -> "export_denied"
        e.message.orEmpty().contains("ENOSPC") -> "export_space"
        else -> "export_failed"
    }

    /** CREATE_NEW is exclusive even on Android volumes that lack renameat2(NOREPLACE). */
    fun writeLocal(parent: File, input: CopyInput, stop: CloudCancellation): String {
        val path = File(parent, input.file.name).toPath()
        if (parent.usableSpace in 1L until input.size) throw Failure("export_space")
        stop.checkActive()
        if (Files.exists(path, LinkOption.NOFOLLOW_LINKS)) return "exists"
        fun identity() = Files.readAttributes(path, BasicFileAttributes::class.java, LinkOption.NOFOLLOW_LINKS).fileKey()
        var created: Any? = null
        try {
            java.nio.channels.FileChannel.open(path, StandardOpenOption.CREATE_NEW, StandardOpenOption.WRITE).use { output ->
                created = identity()
                val data = java.nio.ByteBuffer.wrap(input.file.readBytes())
                while (data.hasRemaining()) {
                    stop.checkActive()
                    output.write(data)
                }
                output.force(true)
            }
        } catch (e: Exception) {
            if (created != null) runCatching { if (created == identity()) Files.delete(path) }
            throw e
        }
        return if (runCatching { created == identity() && Files.size(path) == input.size }.getOrDefault(false)) "copied" else "check"
    }

    /** Gives way only to a regular file of [expected] bytes: the one written here before, untouched since. */
    fun replaceLocal(parent: File, input: CopyInput, stop: CloudCancellation, expected: Long): String {
        val path = File(parent, input.file.name).toPath()
        fun current() = Files.readAttributes(path, BasicFileAttributes::class.java, LinkOption.NOFOLLOW_LINKS)
        val old = try { current() } catch (_: java.nio.file.NoSuchFileException) { return writeLocal(parent, input, stop) }
        if (!old.isRegularFile || old.size() != expected) return "exists"
        if (parent.usableSpace in 1L until input.size) throw Failure("export_space")
        val temporary = File(parent, ".thru3d-" + java.util.UUID.randomUUID() + ".part").toPath()
        try {
            java.nio.channels.FileChannel.open(temporary, StandardOpenOption.CREATE_NEW, StandardOpenOption.WRITE).use { output ->
                val data = java.nio.ByteBuffer.wrap(input.file.readBytes())
                while (data.hasRemaining()) {
                    stop.checkActive()
                    output.write(data)
                }
                output.force(true)
            }
            stop.checkActive()
            // Another file may have taken the name while the new text was written.
            val now = try { current() } catch (_: java.nio.file.NoSuchFileException) { null }
            if (now != null && (!now.isRegularFile || now.size() != expected || now.fileKey() != old.fileKey())) return "exists"
            try { Files.move(temporary, path, java.nio.file.StandardCopyOption.REPLACE_EXISTING, java.nio.file.StandardCopyOption.ATOMIC_MOVE) }
            catch (_: java.nio.file.AtomicMoveNotSupportedException) { Files.move(temporary, path, java.nio.file.StandardCopyOption.REPLACE_EXISTING) }
        } finally { runCatching { Files.deleteIfExists(temporary) } }
        return if (runCatching { Files.size(path) == input.size }.getOrDefault(false)) "copied" else "check"
    }

    // A cold history open may have no parent ID. Use fresh, bounded lookups, never the
    // currently browsed page. The upload core checks the parent ID again before writing.
    fun cloudFolder(video: CloudFile, hint: String, client: (String) -> CloudClient): String {
        val (folder, current) = cloudPlace(video.id, hint, client)
        // The drive's own ID settles it. 115 gives one time when a film is opened and another when it
        // is found by name, so the time counts only where there is no ID beyond the path.
        val identified = listOf(video, current).all { it.objectId.isNotEmpty() && it.objectId != it.id }
        val differs = when {
            video.size <= 0 || current.size != video.size -> "size"
            video.objectId.isNotEmpty() && current.objectId.isNotEmpty() && current.objectId != video.objectId -> "id"
            !identified && video.modified > 0 && current.modified > 0 && video.modified != current.modified -> "time"
            else -> return folder
        }
        CloudRequestTrail.record("subtitle_export stage=other_film differs=$differs")
        throw Failure("export_changed")
    }

    /** A film that is not open in the player: its path alone must name exactly one file there. */
    fun cloudFolder(path: String, hint: String, client: (String) -> CloudClient): String = cloudPlace(path, hint, client).first

    private fun cloudPlace(video: String, hint: String, client: (String) -> CloudClient): Pair<String, CloudFile> {
        val parent = video.substringBeforeLast('/').ifEmpty { "/" }
        fun unique(path: String, folderId: String): CloudFile {
            val dir = path.substringBeforeLast('/').ifEmpty { "/" }
            val leaf = path.substringAfterLast('/')
            val drive = client(folderId)
            val hits = try { drive.freshMatches(dir, listOf(leaf)) } catch (e: CloudFailure) {
                // 115's search refused or garbled its answer; the folder itself may still read normally.
                // A sign-in, a refusal by status and a moved file are answers, not such a failure.
                if (e.reason != "cloud_unavailable" || e.httpStatus != 0) throw e
                CloudRequestTrail.record("subtitle_export stage=search_failed parent=${path == parent} ${label(e)}")
                emptyList()
            }
            val found = hits?.filter { it.name == leaf }?.ifEmpty {
                // 115 can play by ID before the name is searchable. Never retry an ambiguous hit.
                CloudRequestTrail.record("subtitle_export stage=search_miss parent=${path == parent}")
                listed115Matches(drive, dir, leaf)
            } ?: run {
                val matches = ArrayList<CloudFile>()
                var offset = 0
                var pages = 0
                while (true) {
                    if (++pages > 200) throw Failure("export_large")
                    val page = drive.page(dir, offset, offset == 0)
                    matches.addAll(page.files.filter { it.name == leaf })
                    if (page.nextOffset < 0 || matches.size > 1) break
                    if (page.nextOffset <= offset) throw Failure("export_changed")
                    offset = page.nextOffset
                }
                matches
            }
            return found.singleOrNull()?.takeIf { it.id == path } ?: throw Failure("export_changed")
        }
        val folder = when {
            parent == "/" -> ""
            hint.isNotEmpty() -> hint
            else -> unique(parent, "").takeIf { it.folder && it.objectId.isNotBlank() }?.objectId
                ?: throw Failure("export_folder")
        }
        val current = unique(video, folder)
        if (current.folder || current.size <= 0) throw Failure("export_changed")
        return folder to current
    }

    // Same 1,000-row bound as Player115.PlayerLookupChild. Read the entire directory
    // before trusting one name, including when the missing hit was the parent folder.
    private fun listed115Matches(drive: CloudClient, dir: String, leaf: String): List<CloudFile> {
        val seen = HashSet<String>()
        val matches = ArrayList<CloudFile>()
        var total = -1
        var offset = 0
        repeat(5) {
            val page = drive.sizedPage(dir, offset, offset == 0, "name_asc", 200)
            if (page.total > 1000) throw Failure("export_large")
            if (page.total < 0 || total >= 0 && page.total != total || page.rawCount != page.files.size ||
                page.freshness == ListingFreshness.CACHED) throw Failure("export_changed")
            total = page.total
            for (file in page.files) {
                if (file.objectId.isBlank() || !seen.add(file.objectId)) throw Failure("export_changed")
                if (file.name == leaf) matches.add(file)
            }
            if (matches.size > 1) throw Failure("export_changed")
            if (page.nextOffset < 0) {
                if (seen.size != total) throw Failure("export_changed")
                CloudRequestTrail.record("subtitle_export stage=directory_checked found=${matches.isNotEmpty()}")
                return matches
            }
            if (page.nextOffset <= offset || page.nextOffset != seen.size) throw Failure("export_changed")
            offset = page.nextOffset
        }
        throw Failure("export_large")
    }
}

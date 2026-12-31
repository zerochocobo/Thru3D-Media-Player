package org.vrpassthroughplayer.plugin

import java.util.Locale

internal data class LocalFile(val name: String, val size: Long, val modified: Long)

/** One directory as the scanner saw it: its files and the names of its sub-folders. */
internal class LocalDirectory(val path: String, val files: List<LocalFile>, val folders: List<String>) {
    val name get() = path.trimEnd('/').substringAfterLast('/')
    private val byName = files.associateBy { it.name.lowercase(Locale.ROOT) }
    fun file(name: String) = byName[name.lowercase(Locale.ROOT)]
    fun stamp(name: String) = file(name)?.let { LocalStamp("$path/${it.name}", it.modified, it.size) }
}

/** What the folders above say about this one. */
internal data class LocalContext(
    val location: String,
    val parentName: String = "",
    val parentPath: String = "",
    val seriesId: String = "",
    val seriesTitle: String = "",
    val season: Int = -1,
    val extra: Boolean = false,
    val parentPoster: LocalStamp? = null,
    val parentBackdrop: LocalStamp? = null,
)

internal class LocalRecognition(val entries: List<LocalEntry>, val groups: List<LocalGroup>, val children: Map<String, LocalContext>)

/** Video rules (phase 1). Only names inside the one directory decide what belongs to whom:
 *  a shared poster.jpg or movie.nfo is used only when the folder holds a single work. */
internal object LocalLibraryRecognizer {
    private val pictures = listOf("jpg", "jpeg", "png", "webp")
    private val posterNames = listOf("poster", "folder", "cover", "movie", "default")
    private val backdropNames = listOf("fanart", "backdrop", "background", "art")
    private val thumbNames = listOf("landscape", "thumb")

    fun recognize(directory: LocalDirectory, context: LocalContext, read: (String) -> ByteArray?,
                  previousAdded: (String) -> Long?, now: Long): LocalRecognition {
        val groups = mutableListOf<LocalGroup>()
        val entries = mutableListOf<LocalEntry>()
        val folderPoster = art(directory, posterNames)
        val folderBackdrop = art(directory, backdropNames)
        fun nfo(name: String): Pair<LocalNfo?, LocalStamp?> {
            val stamp = directory.stamp(name) ?: return null to null
            if (stamp.size > LocalLibraryNfo.MAX_BYTES) return null to stamp
            return (read(stamp.path)?.let(LocalLibraryNfo::parse)) to stamp
        }

        // A DVD folder is one item; nothing below it is listed.
        directory.files.firstOrNull { DvdFolderImage.index(it.name) }?.let { ifo ->
            val title = LocalLibraryNames.title(if (directory.name.equals("VIDEO_TS", true)) context.parentName.ifEmpty { directory.name } else directory.name, false)
            val path = "${directory.path}/${ifo.name}"
            val year = LocalLibraryNames.year(if (directory.name.equals("VIDEO_TS", true)) context.parentName else directory.name)
            entries.add(LocalEntry(LocalLibraryIds.of("v", path), "video", path, context.location, directory.path, ifo.modified, ifo.size,
                added(previousAdded, path, ifo.modified, now), title, if (year > 0) "movie" else "other", year = year,
                poster = folderPoster ?: context.parentPoster, backdrop = folderBackdrop ?: context.parentBackdrop))
            return LocalRecognition(entries, groups, emptyMap())
        }

        var seriesId = context.seriesId
        var seriesTitle = context.seriesTitle
        var season = context.season
        var seasonId = ""
        val ownSeason = if (context.extra) null else LocalLibraryNames.season(directory.name)

        // A series folder: tvshow.nfo, or several numbered episodes with no other series around them.
        val (show, showStamp) = nfo("tvshow.nfo")
        val previews = InsvPreflight.hidden(directory.files.map { it.name })
        val videos = directory.files.filter { isVideo(it.name) && it.name !in previews }
        // Pieces the player kept of films go by those films' names: here, and wherever they were moved to.
        val saved = directory.path.endsWith("/Movies/Thru3D")
        fun excerpt(name: String) = saved || LocalLibraryNames.excerpt(name)
        val numbered = videos.filterNot { excerpt(it.name) }.mapNotNull { file -> LocalLibraryNames.episode(file.name)?.takeIf { it.prefix.isBlank() } }
        if (!context.extra && (showStamp != null || (seriesId.isEmpty() && ownSeason == null && numbered.size >= 2))) {
            seriesId = LocalLibraryIds.of("s", directory.path)
            seriesTitle = show?.title?.ifEmpty { null } ?: LocalLibraryNames.title(directory.name, false)
            groups.add(LocalGroup(seriesId, "series", "", context.location, directory.path, seriesTitle,
                year = show?.year?.takeIf { it > 0 } ?: LocalLibraryNames.year(directory.name), overview = show?.plot.orEmpty(),
                genres = show?.genres.orEmpty(), actors = show?.actors.orEmpty(),
                poster = folderPoster, backdrop = folderBackdrop, nfo = showStamp))
        } else if (ownSeason != null) {
            // "Show/Season 01": the series is the parent folder, even without tvshow.nfo.
            if (seriesId.isEmpty() && context.parentPath.isNotEmpty()) {
                seriesId = LocalLibraryIds.of("s", context.parentPath)
                seriesTitle = LocalLibraryNames.title(context.parentName, false)
                groups.add(LocalGroup(seriesId, "series", "", context.location, context.parentPath, seriesTitle,
                    year = LocalLibraryNames.year(context.parentName), poster = context.parentPoster, backdrop = context.parentBackdrop))
            }
            if (seriesId.isNotEmpty()) {
                season = ownSeason
                seasonId = LocalLibraryIds.of("n", directory.path)
                val (info, stamp) = nfo("season.nfo")
                groups.add(LocalGroup(seasonId, "season", seriesId, context.location, directory.path,
                    info?.title?.ifEmpty { null } ?: seasonTitle(ownSeason), number = ownSeason, overview = info?.plot.orEmpty(),
                    poster = folderPoster, backdrop = folderBackdrop, nfo = stamp))
            }
        }

        val extraFolder = context.extra
        val parts = videos.filterNot { excerpt(it.name) }.mapNotNull { file -> LocalLibraryNames.part(file.name)?.let { file.name to it } }
            .groupBy { it.second.first }.filterValues { it.size >= 2 }
            .flatMap { (_, members) -> members }.associate { it.first to it.second }
        val works = videos.filter { !extraFolder && !excerpt(it.name) && !LocalLibraryNames.extra(it.name) }
            .map { parts[it.name]?.first ?: it.name.lowercase(Locale.ROOT) }.toSet()
        val singleWork = works.size == 1 && seriesId.isEmpty()
        val (folderMovie, folderMovieStamp) = if (singleWork) nfo("movie.nfo") else null to null

        for (file in videos) {
            val path = "${directory.path}/${file.name}"
            val base = LocalLibraryNames.base(file.name)
            val (own, ownStamp) = nfo("$base.nfo")
            val piece = excerpt(file.name)
            val info = own ?: folderMovie.takeUnless { piece }
            val infoStamp = ownStamp ?: folderMovieStamp.takeUnless { piece }
            val extra = extraFolder || LocalLibraryNames.extra(file.name)
            var episode = if (info?.root == "episodedetails" && info.episode >= 0)
                LocalLibraryNames.Episode(info.season.takeIf { it >= 0 } ?: season.coerceAtLeast(1), info.episode, info.episodeEnd, "")
                // Plain numbers ("01.mkv") count as episodes only inside a series; season 1 when no folder says otherwise.
                else if (extra || piece || info?.root == "movie") null else LocalLibraryNames.episode(file.name, if (season >= 0) season else if (seriesId.isNotEmpty()) 1 else -1)
            var entrySeries = seriesId
            var entrySeason = seasonId
            if (episode != null && entrySeries.isEmpty()) {
                // "Show.S01E02.mkv" in a mixed folder: the name before the number is the series.
                val name = info?.showTitle?.ifEmpty { null } ?: LocalLibraryNames.title(episode.prefix, false).takeIf { episode.prefix.isNotBlank() }
                if (name.isNullOrBlank()) episode = null
                else {
                    val key = LocalLibraryNames.normalized(name)
                    entrySeries = LocalLibraryIds.of("s", "name:" + context.location + "/" + key)
                    groups.add(LocalGroup(entrySeries, "series", "", context.location, directory.path, name))
                }
            }
            if (episode != null && entrySeason.isEmpty() && entrySeries.isNotEmpty()) {
                entrySeason = LocalLibraryIds.of("n", "$entrySeries/${episode.season}")
                groups.add(LocalGroup(entrySeason, "season", entrySeries, context.location, directory.path, seasonTitle(episode.season), number = episode.season))
            }
            val immersive = LocalLibraryNames.immersive(file.name)
            val category = when {
                extra -> "extra"
                episode != null -> "episode"
                immersive -> "vr"
                info?.root == "movie" -> "movie"
                piece -> "other"
                LocalLibraryNames.year(file.name) > 0 -> "movie"
                singleWork && LocalLibraryNames.year(directory.name) > 0 -> "movie"
                else -> "other"
            }
            val part = parts[file.name]
            val dirArt = singleWork && !extra && !piece && episode == null
            val poster = local(directory, info?.posters.orEmpty()) ?: art(directory, listOf("$base-poster", "$base-cover", "$base.poster"))
                ?: if (dirArt) folderPoster else null
            val backdrop = local(directory, info?.fanart.orEmpty()) ?: art(directory, listOf("$base-fanart", "$base-backdrop"))
                ?: if (dirArt) folderBackdrop else null
            val thumb = art(directory, listOf("$base-thumb", "$base-landscape", base)) ?: if (dirArt) art(directory, thumbNames) else null
            val title = when {
                episode != null -> episodeTitle(episode, info?.title?.ifEmpty { null } ?: remainder(file.name))
                !info?.title.isNullOrEmpty() -> info.title
                LocalLibraryNames.excerpt(file.name) -> base // Its range is all that tells it from the next one.
                singleWork && !extra && LocalLibraryNames.title(file.name).length < 3 -> LocalLibraryNames.title(directory.name, false)
                else -> LocalLibraryNames.title(file.name)
            }
            val year = info?.year?.takeIf { it > 0 } ?: LocalLibraryNames.year(file.name).takeIf { it > 0 }
                ?: if (dirArt) LocalLibraryNames.year(directory.name) else 0
            entries.add(LocalEntry(LocalLibraryIds.of("v", path), "video", path, context.location, directory.path, file.modified, file.size,
                added(previousAdded, path, file.modified, now), title, category, year = year, premiered = info?.premiered.orEmpty(),
                originalTitle = info?.originalTitle.orEmpty(), sortTitle = info?.sortTitle.orEmpty(), overview = info?.plot.orEmpty(),
                genres = info?.genres.orEmpty(), studios = info?.studios.orEmpty(), actors = info?.actors.orEmpty(),
                durationMs = (info?.runtimeMinutes ?: 0) * 60_000L, rating = info?.rating ?: 0.0,
                seriesId = if (episode != null) entrySeries else "", seasonId = if (episode != null) entrySeason else "",
                season = episode?.season ?: -1, episode = episode?.episode ?: -1, episodeEnd = episode?.end ?: -1,
                partKey = part?.let { "${directory.path}/${it.first}" }.orEmpty(), part = part?.second ?: 0,
                poster = poster, backdrop = backdrop, thumb = thumb, nfo = infoStamp))
        }

        val children = LinkedHashMap<String, LocalContext>()
        for (folder in directory.folders) {
            val lower = folder.lowercase(Locale.ROOT)
            val base = LocalContext(context.location, directory.name, directory.path, seriesId, seriesTitle,
                if (seasonId.isNotEmpty()) season else -1, extraFolder || lower in LocalLibraryNames.extraFolders,
                folderPoster ?: if (seriesId.isNotEmpty()) context.parentPoster else null,
                folderBackdrop ?: if (seriesId.isNotEmpty()) context.parentBackdrop else null)
            children[folder] = base
        }
        return LocalRecognition(entries, groups, children)
    }

    fun isVideo(name: String): Boolean = MediaKinds.fileNameKind(name) == "video" && !name.endsWith(".strm", true) &&
        DlnaClient.isVideoName(name) && !name.startsWith(".")

    private fun added(previous: (String) -> Long?, path: String, modified: Long, now: Long): Long =
        previous(path) ?: modified.takeIf { it in 1..now } ?: now

    private fun art(directory: LocalDirectory, names: List<String>): LocalStamp? {
        for (name in names) for (extension in pictures) directory.stamp("$name.$extension")?.let { return it }
        return null
    }

    /** NFO artwork that names a file in this same folder; remote URLs and other folders are ignored. */
    private fun local(directory: LocalDirectory, references: List<String>): LocalStamp? {
        for (reference in references) {
            val name = reference.removePrefix("./")
            if (name.contains('/') || name.contains('\\') || name.contains(':')) continue
            if (name.substringAfterLast('.', "").lowercase(Locale.ROOT) !in pictures) continue
            directory.stamp(name)?.let { return it }
        }
        return null
    }

    private fun seasonTitle(number: Int) = if (number == 0) "Specials" else "Season $number"

    private fun episodeTitle(episode: LocalLibraryNames.Episode, name: String): String {
        val code = "S%02dE%02d".format(Locale.ROOT, episode.season, episode.episode) +
            if (episode.end > episode.episode) "-E%02d".format(Locale.ROOT, episode.end) else ""
        return if (name.isBlank()) code else "$code · $name"
    }

    /** "Show.S01E02.Pilot.1080p" → "Pilot". */
    private fun remainder(name: String): String {
        val stem = LocalLibraryNames.base(name)
        val marker = Regex("""(?i)s\d{1,3}[ ._-]?e\d{1,4}(?:(?:[ ._-]?e|-)\d{1,4})?|\d{1,2}x\d{2,3}|第\s*[0-9]{1,4}\s*[集话話]""").find(stem) ?: return ""
        val rest = stem.substring(marker.range.last + 1).trim(' ', '.', '_', '-')
        if (rest.isEmpty()) return ""
        val title = LocalLibraryNames.title(rest, false)
        return if (title == LocalLibraryNames.base(rest).trim() && Regex("""(?i)^(?:\d{3,4}p|[48]k|web|bluray|x26[45]|hevc)""").containsMatchIn(rest)) "" else title
    }
}

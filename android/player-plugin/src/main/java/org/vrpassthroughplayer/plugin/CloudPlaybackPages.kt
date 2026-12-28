package org.vrpassthroughplayer.plugin

/** All raw rows of the open folder's loaded API pages, without an extension whitelist.
 * UI filters never define companion availability; partial pages use existing discovery.
 * Only process-local metadata is retained. */
internal class CloudPlaybackPages {
    data class Selection(val files: List<CloudFile> = emptyList(), val complete: Boolean = false, val folderId: String = "") {
        fun cover(path: String, request: LocalThumbnailPrefetch.Request): CloudFile? {
            val name = path.substringAfterLast('/')
            val file = files.singleOrNull { it.name == name } ?: return null
            if (file.folder || file.size !in 1L..LocalThumbnailPrefetch.NETWORK_IMAGE_BYTES ||
                request.kind != "image" || file.size != request.size || file.objectId != request.cloudId ||
                file.modified != request.modified) return null
            if (name.substringAfterLast('.', "").lowercase() !in setOf("jpg", "jpeg", "png", "webp")) return null
            val stem = name.substringBeforeLast('.').lowercase()
            return file.takeIf { stem in setOf("folder", "cover", "poster") || stem.endsWith("-cover") || stem.endsWith("_cover") }
        }
    }
    class Playback(val path: String, val identity: String, val page: Selection, val video: CloudFile? = null) {
        val cancellation = CloudCancellation()
        private var found: List<CloudFile>? = null
        private var searchAttempts = 0
        /** A complete one-page listing needs no search. Both track types share one result. */
        @Synchronized fun automatic(client: CloudClient): List<CloudFile> {
            found?.let { return it }
            if (page.complete) return page.files.also { found = it }
            // A failed audio lookup must not cache an empty result for the later subtitle lookup.
            while (searchAttempts < 3 && !cancellation.cancelled) {
                searchAttempts++
                try { return client.companions(path, page.files).also { found = it } }
                catch (_: Exception) { /* Optional discovery: bounded retry, then retain visible candidates. */ }
            }
            return page.files
        }

        fun subtitleNames(): List<String> = SidecarSubtitles.files(page.files.groupBy { it.name }.values
            .filter { it.size == 1 }.map { it.single() }.filter { !it.folder && it.size > 0 }.map { it.name })

        fun subtitle(name: String): CloudFile = page.files.filter { it.name == name }.singleOrNull()
            ?.takeIf { SidecarSubtitles.supportedFile(it.name) && !it.folder && it.size > 0 }
            ?: throw CloudFailure("cloud_file_missing")

        fun subtitle(name: String, client: CloudClient): CloudFile {
            require(SidecarSubtitles.supportedFile(name))
            // A history open has no visible directory page. Resolve only this saved sibling;
            // never accept a proxy URL or search another directory for a similar filename.
            val file = client.find(CloudPaths.child(path.substringBeforeLast('/').ifEmpty { "/" }, name))
            return file.takeIf { it.name == name && !it.folder && it.size > 0 }
                ?: throw CloudFailure("cloud_file_missing")
        }
    }
    /** The loaded pages of one folder in one order, by offset, the latest last. The list keeps every page it has
     * loaded in sight; only the last one used to be remembered, so a film of an earlier page was opened by its
     * path instead of its ID (2FUXQT54, 9NDR2QD3: a 115 folder of six pages). */
    private class Folder(val identity: String, val directory: String, var folderId: String, val order: String) {
        val pages = LinkedHashMap<Int, Selection>()
        fun put(offset: Int, page: Selection) {
            pages.remove(offset); pages[offset] = page
            while (pages.size > 1 && pages.values.sumOf { it.files.size } > MAX_FILES) pages.remove(pages.keys.first())
        }
        /** The one entry of this name and the page it is on. Pages overlap when a folder grew between them: one ID twice is one entry. */
        fun single(name: String, folder: Boolean): Pair<CloudFile, Selection>? {
            val found = pages.values.reversed().flatMap { page -> page.files.filter { it.name == name && it.folder == folder }.map { it to page } }
            return found.firstOrNull()?.takeIf { (file, page) -> found.all { (other, at) ->
                other === file || at !== page && file.objectId.isNotEmpty() && other.objectId == file.objectId } }
        }
    }
    private val folders = LinkedHashMap<String, Folder>(8, .75f, true)

    /** Keeps the page beside the folder's others. The first page read afresh, another order or another folder starts over. */
    @Synchronized fun replace(account: String, identity: String, directory: String, files: List<CloudFile>, complete: Boolean = false, folderId: String = "",
        offset: Int = 0, order: String = "", refresh: Boolean = false) {
        require(files.size <= CloudPaging.MAX_PAGE_SIZE)
        val folder = folders[account]?.takeIf { it.identity == identity && it.directory == directory && it.order == order && !(refresh && offset == 0) &&
            (it.folderId == folderId || it.folderId.isEmpty() || folderId.isEmpty()) } ?: Folder(identity, directory, folderId, order).also { folders[account] = it }
        folder.folderId = folderId.ifEmpty { folder.folderId }
        folder.put(offset, Selection(files.toList(), complete, folderId))
        while (folders.size > 8) folders.remove(folders.keys.first())
    }

    /** Capture once on video open; later browsing cannot change this video's companions. */
    @Synchronized fun forVideo(account: String, identity: String, path: String): Selection {
        val folder = folders[account] ?: return Selection()
        if (folder.identity != identity) {
            folders.remove(account)
            return Selection()
        }
        if (folder.directory != path.substringBeforeLast('/').ifEmpty { "/" }) return Selection()
        // A folder may stand beside the film under the same name (115 allows it). It is no second candidate: without the
        // film's own ID the provider would be asked for the path, and may answer with the folder.
        // Keep the loaded pages until navigation/refresh/account change. Reads verify
        // object IDs afresh; an arbitrary TTL must not turn a single page into search.
        return folder.single(path.substringAfterLast('/'), false)?.second?.copy(folderId = folder.folderId) ?: Selection()
    }

    @Synchronized fun folderId(account: String, identity: String, directory: String): String =
        folders[account]?.takeIf { it.identity == identity && it.directory == directory }?.folderId.orEmpty()

    /** The object ID of a folder listed on a loaded page, for drives that list by ID. */
    @Synchronized fun childFolderId(account: String, identity: String, path: String): String {
        val folder = folders[account]?.takeIf { it.identity == identity && it.directory == path.substringBeforeLast('/').ifEmpty { "/" } } ?: return ""
        return folder.single(path.substringAfterLast('/'), true)?.first?.let { it.objectId.ifEmpty { it.id } }.orEmpty()
    }

    @Synchronized fun remove(account: String) { folders.remove(account) }

    private companion object { const val MAX_FILES = 4000 }
}

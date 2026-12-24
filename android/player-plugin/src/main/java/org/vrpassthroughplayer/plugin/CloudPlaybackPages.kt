package org.vrpassthroughplayer.plugin

/** All raw rows of the displayed API page, without an extension whitelist.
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
    private data class Page(val identity: String, val directory: String, val selection: Selection)
    private val pages = LinkedHashMap<String, Page>(8, .75f, true)

    @Synchronized fun replace(account: String, identity: String, directory: String, files: List<CloudFile>, complete: Boolean = false, folderId: String = "") {
        require(files.size <= CloudPaging.MAX_PAGE_SIZE)
        pages[account] = Page(identity, directory, Selection(files.toList(), complete, folderId))
        while (pages.size > 8) pages.remove(pages.keys.first())
    }

    /** Capture once on video open; later browsing cannot change this video's companions. */
    @Synchronized fun forVideo(account: String, identity: String, path: String): Selection {
        val page = pages[account] ?: return Selection()
        if (page.identity != identity) {
            pages.remove(account)
            return Selection()
        }
        if (page.directory != path.substringBeforeLast('/').ifEmpty { "/" }) return Selection()
        // A folder may stand beside the film under the same name (115 allows it). It is no second candidate: without the
        // film's own ID the provider would be asked for the path, and may answer with the folder.
        if (page.selection.files.count { it.name == path.substringAfterLast('/') && !it.folder } != 1) return Selection()
        // Keep the visible page until navigation/refresh/account change. Reads verify
        // object IDs afresh; an arbitrary TTL must not turn a single page into search.
        return page.selection
    }

    @Synchronized fun folderId(account: String, identity: String, directory: String): String =
        pages[account]?.takeIf { it.identity == identity && it.directory == directory }?.selection?.folderId.orEmpty()

    /** The object ID of a folder listed on the displayed page, for drives that list by ID. */
    @Synchronized fun childFolderId(account: String, identity: String, path: String): String {
        val page = pages[account]?.takeIf { it.identity == identity && it.directory == path.substringBeforeLast('/').ifEmpty { "/" } } ?: return ""
        return page.selection.files.singleOrNull { it.folder && it.name == path.substringAfterLast('/') }?.let { it.objectId.ifEmpty { it.id } }.orEmpty()
    }

    @Synchronized fun remove(account: String) { pages.remove(account) }
}

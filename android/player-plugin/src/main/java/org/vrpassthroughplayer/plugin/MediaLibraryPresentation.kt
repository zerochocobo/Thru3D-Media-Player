package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject

/** The VR browser consumes capabilities and nodes, never provider names or native API fields. */
internal object MediaLibraryPresentation {
    fun capabilities(facets: List<String> = emptyList(), navigation: List<String> = facets,
        filters: List<String> = listOf("watched"), sorts: List<String> = listOf("created_at", "title", "date", "duration", "rating100"),
        search: Boolean = true, favoriteScope: String = "local", excludes: List<String> = emptyList(),
        tagMatchAll: Boolean = false, descendants: Boolean = false, tree: Boolean = false,
        unclassified: List<String> = emptyList()): JSONObject = JSONObject()
        .put("facets", JSONArray(facets)).put("navigation", JSONArray(navigation))
        .put("filters", JSONArray(filters)).put("sorts", JSONArray(sorts)).put("search", search)
        .put("favorite_scope", favoriteScope).put("exclude_facets", JSONArray(excludes))
        .put("tag_match_all", tagMatchAll).put("descendants", descendants)
        .put("folders", tree).put("libraries", tree).put("unclassified", JSONArray(unclassified))

    /** Stash and XBVR keep one landscape still per scene. It serves the pages first drawn for Emby as card, banner,
     * header picture and backdrop. */
    fun still(scene: JSONObject, id: String, revision: String): JSONObject {
        val node = image(id, "Thumb", 0, revision)
        return scene.put("has_cover", true).put("cover_image", node)
            .put("image_variants", JSONObject().put("Thumb", node).put("Backdrop", node))
    }
    fun image(id: String, type: String, index: Int, revision: String): JSONObject =
        JSONObject().put("id", id).put("image_type", type).put("image_index", index).put("image_tag", revision.take(256))
    /** The home, wall and detail pages of the Emby kind, laid out for landscape stills. */
    fun landscapePages(capabilities: JSONObject): JSONObject =
        capabilities.put("home_layout", "libraries").put("artwork", true).put("cover_shape", "wide")

    fun home(client: MediaLibraryClient, request: JSONObject): JSONObject {
        val q = JSONObject().put("page", 1).put("sort", "created_at")
        val result = client.browse(q)
        return JSONObject().put("capabilities", client.capabilities()).put("total", result.optInt("total"))
            .put("recent", JSONArray(result.getJSONArray("entries").objects().take(4)))
            .put("latest", JSONArray().put(JSONObject().put("library", JSONObject().put("id", "").put("title", ""))
                .put("items", JSONArray(result.getJSONArray("entries").objects().take(24)))))
            .put("resume", JSONArray()).put("libraries", JSONArray()).put("library_id", "")
    }
}

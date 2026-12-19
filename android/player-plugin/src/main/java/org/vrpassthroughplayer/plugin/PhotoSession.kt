package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.Executor
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.tan

/** The shutter and the encoder have independent lifetimes. Stop cancels
 * acquisition and preview only. Already accepted exposures drain on IO. */
internal class PhotoSession(private val io: Executor,
                            private val roll: PhotoRoll, private val pending: AtomicInteger,
                            private val recent: MutableList<PhotoRoll.Entry>) {
    private var request: JSONObject? = null
    private var deadline = 0L
    private var accepted = 0
    private var saved = 0
    private var failed = 0
    private var notice = ""
    private var limit = 3
    private var editor: PhotoRoll.Editor? = null
    private var editing: PhotoRoll.Entry? = null
    private var revision = 0
    private var rendering = false
    private var issue = ""
    private var thumbnail = ByteArray(0)
    private var generation = 0
    private var snapshot = emptyList<PhotoRoll.Entry>()
    private var latest: PhotoRoll.Entry? = null
    @Volatile private var folder: List<PhotoRoll.Output> = emptyList()

    // Read names and URIs once on the IO executor. The XR loop never scans
    // the directory or serializes the whole album during camera polling.
    fun loadFolder(query: () -> List<PhotoRoll.Output>) {
        io.execute { folder = runCatching(query).getOrDefault(emptyList()) }
    }

    @Synchronized fun files(): String {
        val saved = synchronized(recent) { recent.toList() }
        val outputs = (saved + snapshot).flatMap { listOfNotNull(it.display,it.extraHeic,it.original) }
        val result = JSONArray()
        for (file in (outputs + folder).distinctBy { it.uri }) {
            result.put(JSONObject().put("uri",file.uri).put("title",file.name).put("kind","image"))
        }
        return result.toString()
    }

    private fun PhotoRoll.Output.view() = JSONObject().put("path",uri).put("name",name).put("layout",1)
    private fun PhotoRoll.Entry.view() = display.view().put("aspect",lens.w.toDouble()/lens.h)
        .put("heic",extraHeic?.view())

    @Synchronized fun shoot(json: String): Boolean {
        if (request != null || pending.get() >= limit || editing != null) return false
        request = JSONObject(json)
        deadline = System.nanoTime()+10_000_000_000L
        return true
    }

    @Synchronized fun poll(status: JSONObject, direct: Boolean, take: () -> ByteArray): String {
        val finder = status.optJSONObject("finder")
        val w = status.optInt("eye_width",finder?.optInt("w") ?: 0)
        val h = status.optInt("eye_height",finder?.optInt("h") ?: 0)
        // A 2048² SBS pair alone costs 24 MiB. Bound retained raw pairs even
        // when the user switches tools and opens another camera session.
        limit = (Runtime.getRuntime().maxMemory()/4/(6L*w*h).coerceAtLeast(1L)).coerceIn(1,5).toInt()
        request?.let { config ->
            val raw = take()
            if (System.nanoTime()-deadline>0) {
                request=null
                failed++
                notice="timeout"
                return@let
            }
            if (raw.isNotEmpty()) {
                request = null
                accepted++
                enqueue {
                    val lens = if (direct) PhotoRoll.Lens(w,h,w/(2*tan(Math.toRadians(35.2))),.064)
                        else PhotoRoll.Lens(w,h,config.getDouble("focal"),config.getDouble("baseline"))
                    val rgb = if (direct) raw else ToolboxPixels.photo(raw,config.getJSONArray("configs"),w,h)
                    check(rgb.size == w*h*6)
                    roll.Editor(rgb,lens) to PhotoLook.read(config.toString())
                }
            }
        }
        val count = synchronized(recent) {
            latest = recent.firstOrNull()
            recent.size
        }
        return status.put("studio",true).put("eye_width",w).put("eye_height",h)
            .put("exposing",request!=null).put("accepted",accepted).put("saved_count",saved)
            .put("pending",pending.get()).put("limit",limit).put("failed",failed).put("notice",notice)
            .put("recent",count).put("editing",editing!=null).put("issue",issue)
            .put("edit_aspect",editing?.lens?.let { it.w.toDouble()/it.h } ?: 1.0)
            .put("latest",latest?.view()).put("view",editing?.view())
            .put("rendering",rendering).put("revision",revision).toString()
    }

    private fun enqueue(source: () -> Pair<PhotoRoll.Editor,PhotoLook>) {
        pending.incrementAndGet()
        io.execute {
            var warning = ""
            try {
                val (image, look) = source()
                val entry = roll.save(image,look) { warning=it }
                synchronized(recent) {
                    recent.add(0,entry)
                    if (recent.size>24) recent.removeAt(recent.lastIndex)
                }
                synchronized(this) { saved++; notice=warning }
            } catch (_: Throwable) {
                synchronized(this) { failed++; notice="save" }
            } finally { pending.decrementAndGet() }
        }
    }

    // Match the thumbnail to the last polled URI even if another save just completed.
    @Synchronized fun preview() = if (editing == null) latest?.thumbnail ?: ByteArray(0) else thumbnail

    @Synchronized fun edit(index: Int, json: String): Boolean {
        if (index < 0) {
            generation++
            editing=null
            editor=null
            snapshot=emptyList()
            thumbnail=ByteArray(0)
            issue=""
            rendering=false
            return true
        }
        if (request!=null) return false
        if (snapshot.isEmpty()) snapshot=synchronized(recent) { recent.toList() }
        val entry=snapshot.getOrNull(index) ?: return false
        val look=PhotoLook.read(json)
        if (JSONObject(json).optBoolean("export",false)) {
            val image=editor ?: return false
            if (rendering || issue.isNotEmpty() || editing!=entry || pending.get()>=limit) return false
            enqueue { image to look.copy(keep=false) }
            return edit(-1,"")
        }
        if (editing!=entry) {
            editor=null
            thumbnail=ByteArray(0)
        }
        editing=entry
        val ticket=++generation
        rendering=true
        issue=""
        io.execute {
            val existing=synchronized(this) {
                if (ticket!=generation) return@execute
                editor
            }
            var image=existing
            var problem=""
            val output=try {
                val current=existing ?: roll.open(entry)
                image=current
                current.render(look,true)
            } catch (e: Throwable) {
                problem=if (image==null) "read" else if (e.message=="focus") "focus" else "person"
                image?.render(PhotoLook(),true) ?: ByteArray(0)
            }
            synchronized(this) {
                if (ticket==generation) {
                    editor=image
                    issue=problem
                    thumbnail=output
                    revision++
                    rendering=false
                }
            }
        }
        return true
    }
}

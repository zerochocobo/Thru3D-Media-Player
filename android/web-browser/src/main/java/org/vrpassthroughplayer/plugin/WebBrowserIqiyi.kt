package org.vrpassthroughplayer.plugin

import java.net.URI
import java.net.URLDecoder
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener

/** Current SDK-selected TS declaration. Observed requests or the selected SDK file declarations supply each resource. */
object WebBrowserIqiyi {
    private const val PLAYLIST_LIMIT = 768 * 1024
    private const val DECLARATION_LIMIT = 132 * 1024
    private const val CACHED_TIMELINES = 4
    private const val ENABLED = true // Real Gecko button, HLS and retained-page preflight passed locally.
    fun enabled(value: String) = ENABLED && page(value) != null
    fun page(value: String): String? = runCatching {
        require(value.length <= 8192)
        val u=URI(value)
        require(u.scheme=="https" && u.host=="www.iqiyi.com" && u.port in setOf(-1,443) && u.rawUserInfo==null && u.rawFragment==null)
        Regex("/([vw]_[A-Za-z0-9]+)\\.html").matchEntire(u.rawPath)?.groupValues?.get(1)
    }.getOrNull()
    /** Validate the programme selector without rewriting the server-issued query. */
    fun parseResourceQuery(uri: URI): Map<String, String> {
        val result = LinkedHashMap<String, String>()
        for (pair in uri.rawQuery.orEmpty().split('&').filter(String::isNotEmpty)) {
            val name = URLDecoder.decode(pair.substringBefore('='), "UTF-8")
            val value = URLDecoder.decode(pair.substringAfter('=', ""), "UTF-8")
            val previous = result.putIfAbsent(name, value)
            // Some SDK timelines attach the same programme selector twice.
            require(previous == null || name == "qd_tvid" && previous == value)
        }
        return result
    }
    private class Range(val uri: URI,val start: Long,val end: Long,val sd: Long)
    private class Part(val range: Range,val duration: Double)
    private data class BoundTrack(val data: JSONObject, val parts: List<Part>)
    private val parsedTimelines = object : LinkedHashMap<String, List<Part>>(CACHED_TIMELINES, .75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, List<Part>>?) =
            size > CACHED_TIMELINES
    }
    private val playlistTag = Regex("#EXT-X-(?:VERSION|TARGETDURATION|MEDIA-SEQUENCE):[0-9]+")
    private fun integer(value: Any?, maximum: Int): Int {
        require(value is Int || value is Long)
        val number=(value as Number).toLong();require(number in 0..maximum.toLong())
        return number.toInt()
    }
    /** Lossless bridge representation only. All normal playlist, protection,
     * identity and range validation runs on the complete restored declaration. */
    private fun playlist(data: JSONObject): String {
        if(data.has("playlist")) {
            require(!data.has("playlist_delta"))
            return (data.get("playlist") as String).also { require(it.length<=128*1024) }
        }
        val packed=data.getJSONObject("playlist_delta")
        val size=integer(packed.get("chars"),PLAYLIST_LIMIT)
        val rows=when(packed.opt("version")) {
            1 -> packed.getJSONArray("rows")
            2 -> {
                val encoded=packed.get("rows") as String
                require(encoded.length<=128*1024)
                val reader=JSONTokener(encoded)
                (reader.nextValue() as JSONArray).also { require(reader.nextClean()=='\u0000') }
            }
            else -> error("Invalid playlist transport version")
        }
        require(rows.length() in 1..8192)
        val lines=ArrayList<String>(rows.length());var count=0
        for(i in 0 until rows.length()) {
            val row=rows.getJSONArray(i);require(row.length()==3)
            val previous=if(i>=2) lines[i-2] else ""
            val prefix=integer(row.get(0),previous.length)
            val suffix=integer(row.get(1),previous.length-prefix)
            val middle=row.get(2) as String;require('\n' !in middle)
            val length=prefix.toLong()+suffix+middle.length
            require(length<=size-count-(if(i>0) 1 else 0))
            val line=previous.substring(0,prefix)+middle+previous.substring(previous.length-suffix)
            count+=line.length+(if(i>0) 1 else 0);lines.add(line)
        }
        require(count==size)
        return lines.joinToString("\n")
    }
    private fun range(uri: URI,tvid: String): Range {
        require(uri.path.endsWith(".ts",true) || uri.path.endsWith(".265ts",true))
        val q=parseResourceQuery(uri)
        require(q["qd_tvid"]==null || q["qd_tvid"]==tvid)
        fun number(key: String): Long {
            val digits = q[key] ?: error("Missing range field")
            require(digits.length in 1..15 && digits.all { it in '0'..'9' })
            return digits.toLong()
        }
        val start=number("start");val end=number("end")
        require(start<end && number("contentlength")==end-start)
        return Range(uri,start,end,number("sd"))
    }
    private fun parts(data: JSONObject): List<Part> {
        val text=playlist(data)
        val lines=text.lineSequence().map(String::trim).filter(String::isNotEmpty).toList()
        require(lines.firstOrNull()=="#EXTM3U" && lines.lastOrNull()=="#EXT-X-ENDLIST")
        val selectedSdkLevel=data.optString("dispatch_status")=="selected_level"
        val result=ArrayList<Part>();var duration: Double?=null
        for(line in lines.drop(1)) {
            when {
                line.startsWith("#EXTINF:") -> {
                    require(duration==null)
                    duration=line.substringAfter(':').substringBefore(',').toDouble().also {
                        require(it.isFinite() && it<=172800 && (it>0 || it==0.0 && selectedSdkLevel))
                    }
                }
                line.startsWith('#') -> require(line=="#EXT-X-ENDLIST" || playlistTag.matches(line))
                else -> {
                    val uri=WebBrowserNetworkMedia.address(URI(data.getString("page")).resolve(line).toString()) ?: error("Invalid reference")
                    result.add(Part(range(uri,data.getString("tvid")),duration ?: error("Missing duration")));duration=null
                    require(result.size<=2048)
                }
            }
        }
        require(duration==null && result.isNotEmpty() && kotlin.math.abs(result.sumOf { it.duration }-data.getDouble("duration"))<=2)
        // A complete declaration, not a prefix whose missing tail could pass as the programme.
        for(file in result.groupBy { it.range.uri.rawPath }.values) {
            var position=0L
            for(part in file) { require(part.range.start==position);position=part.range.end }
        }
        // Most zero EXTINF entries have an exact subsecond interval. A final entry
        // at the SDK's exact end instead extends the preceding segment's bytes.
        for ((index,part) in result.withIndex()) if (part.duration==0.0) {
            val end=result.getOrNull(index+1)?.range?.sd?.toDouble() ?: data.optDouble("dispatch_duration_ms",Double.NaN)
            val milliseconds=end-part.range.sd
            if (milliseconds>0 && milliseconds<1000) continue
            require(index==result.lastIndex && milliseconds==0.0 && end==data.optDouble("sdk_duration_ms",Double.NaN))
            val previous=result.getOrNull(index-1)?.range ?: error("Missing preceding segment")
            require(previous.sd<part.range.sd && previous.end==part.range.start &&
                previous.uri.scheme==part.range.uri.scheme && previous.uri.rawAuthority==part.range.uri.rawAuthority &&
                previous.uri.rawPath==part.range.uri.rawPath)
        }
        return result
    }
    fun metadata(item: JSONObject, currentPage: String): JSONObject? = boundTrack(item, currentPage)?.data

    private fun currentParts(data: JSONObject, declaration: String): List<Part> {
        val packed = data.optJSONObject("playlist_delta")
        val size = packed?.opt("chars")
        val cacheable = data.opt("playlist") is String ||
            packed != null && packed.opt("version") == 2 && packed.opt("rows") is String && (size is Int || size is Long)
        // Legacy nested arrays keep their original numeric types during validation.
        // JSONObject serialization can normalize a Double such as 1.0 to an integer.
        if (!cacheable) return parts(data)
        // Match the entire current declaration so a revision collision cannot
        // reuse a different timeline, resource URL or byte range.
        return synchronized(parsedTimelines) { parsedTimelines[declaration] } ?: parts(data).also {
            synchronized(parsedTimelines) { parsedTimelines[declaration] = it }
        }
    }

    private fun boundTrack(item: JSONObject,currentPage: String): BoundTrack? = runCatching {
        val id = page(currentPage) ?: return null
        require(item.optString("frame")==currentPage && item.optBoolean("blob") && !item.optBoolean("protected"))
        val data=item.getJSONObject("iqiyi")
        require(data.optString("id")==id && data.optString("revision").matches(Regex("[a-f0-9]{1,8}")))
        val declaration = data.toString()
        require(declaration.length<=DECLARATION_LIMIT && data.getBoolean("ready") && data.getString("page")==currentPage &&
            data.getString("src")==item.getString("iqiyi_source") && data.getString("src").startsWith("blob:"))
        for(key in listOf("tvid","vid")) require(data.getString(key).matches(Regex("[A-Za-z0-9]{1,64}")))
        require(data.getInt("bid")>=0 && data.getString("ff") in setOf("ts","265ts") && data.getInt("drm_type")==1 && !data.getBoolean("has_drm"))
        val duration=item.getDouble("duration")
        require(duration.isFinite() && duration>0 && duration<=172800 && kotlin.math.abs(duration-data.getDouble("duration"))<=.01)
        for(key in listOf("width","height")) require(item.getInt(key) in 1..16384 && item.getInt(key)==data.getInt(key))
        BoundTrack(data, currentParts(data, declaration))
    }.getOrNull()

    /** URLs already constructed by the active SDK's parsed levelInfoArr. The
     * original complete timeline stays compact; future files are dispatched lazily. */
    fun resourcePlan(item: JSONObject,currentPage: String): JSONObject? = runCatching {
        val (data,parts)=boundTrack(item,currentPage) ?: return null
        require(data.optString("dispatch_status")=="selected_level")
        val files=data.getJSONArray("dispatchers");require(files.length() in 1..2048)
        val duration=data.getDouble("dispatch_duration_ms")/1000.0
        val visibleDuration=data.getDouble("duration")
        val playlistDuration=parts.sumOf { it.duration }
        val last=parts.last()
        val endMs=last.range.sd+last.duration*1000
        val dispatchMs=data.getDouble("dispatch_duration_ms")
        val terminal=last.range.takeIf { last.duration==0.0 && it.sd.toDouble()==dispatchMs }
        val playbackParts=if(terminal!=null) parts.dropLast(1) else parts
        val roundedCompleteTimeline=data.optDouble("sdk_duration_ms",Double.NaN)==dispatchMs && (
            visibleDuration==kotlin.math.ceil(duration) && playlistDuration==visibleDuration ||
            visibleDuration==kotlin.math.floor(duration)+1 && endMs==dispatchMs &&
                playlistDuration in setOf(visibleDuration,visibleDuration-1,visibleDuration-2))
        require(duration.isFinite() && duration>0 &&
            (kotlin.math.abs(duration-visibleDuration)<=.5 || roundedCompleteTimeline))
        require(parts.first().range.sd==0L)
        val durations=playbackParts.mapIndexed { i,part ->
            val end=if(i+1<playbackParts.size)playbackParts[i+1].range.sd/1000.0 else duration
            (end-part.range.sd/1000.0).also { require(it.isFinite() && it>0 && it<=172800) }
        }
        val selected=(0 until files.length()).map { index ->
            val row=files.getJSONObject(index);val uri=WebBrowserNetworkMedia.address(row.getString("url")) ?: error("Invalid dispatch")
            require(uri.rawPath.substringAfterLast('/')==row.getString("source_id")+"."+data.getString("ff"))
            val start=row.getLong("start");val end=row.getLong("end");require(start>=0 && end>start)
            val associated=parts.filter { it.range.uri.rawPath==uri.rawPath }
            require(associated.any { it.range.start==start } && associated.any { it.range.end==end })
            val q=parseResourceQuery(uri);require(q["qd_tvid"]==null || q["qd_tvid"]==data.getString("tvid"))
            Triple(uri,start,end)
        }
        val requests=playbackParts.mapIndexed { i,part ->
            val tail=terminal?.takeIf { i==playbackParts.lastIndex }
            val end=tail?.end ?: part.range.end
            val index=selected.indexOfFirst { (uri,start,fileEnd) ->
                uri.rawPath==part.range.uri.rawPath && start<=part.range.start && fileEnd>=end && (tail==null || fileEnd==end)
            }
            require(index>=0 && end-part.range.start<=16*1024*1024)
            JSONObject().put("url",part.range.uri.toString()).put("file",index).put("start",part.range.start).put("end",end)
                .also { if(tail!=null) it.put("terminal_url",tail.uri.toString()) }
        }
        val timeline=buildString {
            append("#EXTM3U\n#EXT-X-TARGETDURATION:");append(kotlin.math.ceil(durations.max()).toInt());append('\n')
            for(i in playbackParts.indices) { append("#EXTINF:");append(durations[i]);append(",\n");append(playbackParts[i].range.uri);append('\n') }
            append("#EXT-X-ENDLIST\n")
        }
        JSONObject().put("page",currentPage).put("tvid",data.getString("tvid")).put("ff",data.getString("ff"))
            .put("files",JSONArray(files.toString())).put("requests",JSONArray(requests)).put("playlist",timeline)
    }.getOrNull()

    /** Convert declared time/byte ranges into standard HLS BYTERANGE over exact observed GETs.
     * No upstream URL/query/signature or credential is synthesized or reassigned. */
    fun plan(item: JSONObject,currentPage: String): JSONObject? = runCatching {
        val (data,parts)=boundTrack(item,currentPage) ?: return null
        val tvid=data.getString("tvid")
        require(parts.all { it.duration>0 })
        val network=WebBrowserNetworkMedia.candidates(item,includeSegments=true)
        val records=(0 until network.length()).map { network.getJSONObject(it) }
        val manifests=records.filter { it.getString("kind")=="hls" && parseResourceQuery(URI(it.getString("url")))["qd_tvid"]==tvid }.distinctBy { it.getString("url") }
        require(manifests.size==1)
        val observed=records.mapNotNull { r -> runCatching {
            require(r.getString("kind")=="segment" && r.optString("mime") in setOf("video/mp2t","application/octet-stream","binary/octet-stream"))
            val age=System.currentTimeMillis()-r.getLong("at");require(age in 0..1800000)
            val range=range(URI(r.getString("url")),tvid)
            require(parseResourceQuery(range.uri)["qd_tvid"]==tvid && range.end-range.start<=16*1024*1024)
            r to range
        }.getOrNull() }
        val used=LinkedHashMap<String,JSONObject>()
        val mapped=parts.map { part ->
            val (record,actual)=observed.filter { (_,r) -> r.uri.rawPath==part.range.uri.rawPath && r.start<=part.range.start && r.end>=part.range.end }
                .minByOrNull { (_,r) -> r.end-r.start } ?: error("Unobserved current range")
            used[record.getString("url")]=record
            Triple(part,actual,record.getString("url"))
        }
        val body=buildString {
            append("#EXTM3U\n#EXT-X-VERSION:4\n#EXT-X-TARGETDURATION:")
            append(kotlin.math.ceil(parts.maxOf { it.duration }).toInt());append("\n#EXT-X-MEDIA-SEQUENCE:0\n")
            for((part,actual,url) in mapped) {
                append("#EXTINF:");append(part.duration);append(",\n#EXT-X-BYTERANGE:")
                append(part.range.end-part.range.start);append('@');append(part.range.start-actual.start);append('\n');append(url);append('\n')
            }
            append("#EXT-X-ENDLIST\n")
        }
        require(body.toByteArray(Charsets.UTF_8).size<=160*1024)
        JSONObject().put("manifest_url",manifests.single().getString("url")).put("playlist",body).put("network",JSONArray(used.values))
    }.getOrNull()
}

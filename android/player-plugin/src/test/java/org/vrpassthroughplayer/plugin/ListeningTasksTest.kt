package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class ListeningTasksTest {
    private fun spec(network: Boolean=true)=ListeningTaskSpec("ab".repeat(32),"cloud://account/file","Film","ja","zh-Hans",120.0,1,-1,false,0.0,true,network)
    private fun front(media: String="another",network: Boolean=true)=JSONObject().put("media",media).put("playing",true).put("network",network)
    private fun blocked(s: ListeningTaskSpec,f: JSONObject,policy: String="playback")=ListeningTaskPolicy.blocked(s,f,true,false,policy)
    @Test fun networkPlaybackPreemptsOnlyConflictingBackgroundReads() {
        assertEquals("playback_priority",blocked(spec(),front()))
        assertEquals("",blocked(spec(),front(spec().media)))
        assertEquals("",blocked(spec(),front(network=false)))
        assertEquals("",blocked(spec(false),front()))
        assertEquals("playback_priority",blocked(spec(false),front(network=false),"idle"))
        assertEquals("playback_priority",blocked(spec(false),front(network=false).put("buffering",true)))
        assertEquals("",blocked(spec(false),front(network=false).put("protected_locked",true)))
    }
    @Test fun asrDelegationRequiresMatchingFilmLanguageTrackAndPlaylist() {
        val s=spec();val f=front(s.media).put("listening",true).put("language","ja").put("track",1).put("playlist",-1)
        assertTrue(ListeningTaskPolicy.delegated(s,f));assertEquals("",blocked(s,f))
        for((key,value) in listOf("language" to "en","track" to 2,"playlist" to 3,"media" to "other")){
            val different=JSONObject(f.toString()).put(key,value)
            assertFalse(ListeningTaskPolicy.delegated(s,different));assertEquals("playback_priority",blocked(s,different))
        }
        assertEquals("paused",ListeningTaskPolicy.blocked(s,f,false,false,"playback"))
        assertEquals("paused",ListeningTaskPolicy.blocked(s,f,true,true,"playback"))
    }
    @Test fun readerPreRollDoesNotReopenTheSource() {
        val need=100.0;val readerFrom=need-ListeningCueCache.SETTLE_SECONDS
        assertTrue(ListeningTaskPolicy.reopen(need,-100.0,0.0,0.0))
        assertFalse(ListeningTaskPolicy.reopen(need,readerFrom,need,readerFrom))
        assertFalse(ListeningTaskPolicy.reopen(need,readerFrom+5,need,readerFrom))
        assertTrue(ListeningTaskPolicy.reopen(need+30,readerFrom+5,need,readerFrom))
        assertTrue(ListeningTaskPolicy.reopen(readerFrom-1,readerFrom+5,need,readerFrom))
        assertTrue(ListeningTaskPolicy.reopen(need+200,readerFrom+300,need,readerFrom))
    }
    @Test fun descriptorsKeepStableSourcesAndNeverPersistSignedUrlsOrPrivateJobs() {
        val s=spec();assertEquals(s,ListeningTaskSpec.parse(s.json()));assertTrue(s.durable)
        assertFalse(s.copy(uri="https://example.invalid/film?token=signed").durable)
        assertFalse(s.copy(persist=false).durable)
        assertEquals("",ListeningTaskSpec.parse(s.json().put("language","zh").put("target","zh-Hans")).target)
        assertThrows(IllegalArgumentException::class.java){ListeningTaskSpec.parse(s.json().put("track",-1))}
        assertThrows(IllegalArgumentException::class.java){ListeningTaskSpec.parse(s.json().put("duration",0))}
    }
    @Test fun retainedInputSurvivesForegroundLeaseReleaseAndClosesExactlyOnce() {
        var closed=0
        val source=object: StreamSource {
            override val size=16L
            override fun open()=object: StreamSource.Reader {
                override fun read(offset: Long,buffer: ByteArray,length: Int): Int {check(closed==0);buffer[0]=42;return 1}
                override fun close() {}
            }
            override fun close(){closed++}
        }
        LocalStreamServer().use { server->
            val foreground=server.publish(source,"film.mp4")
            val background=server.retain(foreground)!!
            server.revoke(foreground);assertEquals(0,closed)
            server.listeningInput(background)!!.use{reader->val buffer=ByteArray(1);assertEquals(1,reader.readAt(0,buffer));assertEquals(42,buffer[0].toInt())}
            server.revoke(background);assertEquals(1,closed)
            assertNull(server.retain(background))
        }
        assertEquals(1,closed)
    }
    @Test fun aFilmWhoseStoredTextIsWholeCountsAsFinishedAfterARestart() {
        val dir=java.nio.file.Files.createTempDirectory("tasks").toFile()
        try {
            fun spec(target: String)=ListeningTaskSpec("a".repeat(64),"file:///sdcard/a.mp4","A","ja",target,100.0,1,-1,false,0.0,true,false)
            val cache=ListeningCueCache.load(dir,"k",false)
            cache.add(ListeningPolicy.Cue(10.0,12.0,"おはよう"));cache.cover(0.0,100.0);cache.finish(100.0,100.0)
            assertTrue(cache.flush(true))
            assertTrue(ListeningTasks.finished(ListeningCueCache.load(dir,"k",false),spec("")))
            assertFalse("Untranslated lines are not finished",ListeningTasks.finished(ListeningCueCache.load(dir,"k",false),spec("zh-Hans")))
            assertTrue(cache.translate("おはよう","zh-Hans","早上好","","Bing"));assertTrue(cache.flush(true))
            // What the queue sees on its next start: the text read back from disk.
            assertTrue(ListeningTasks.finished(ListeningCueCache.load(dir,"k",false),spec("zh-Hans")))
            val partial=ListeningCueCache.load(dir,"p",false);partial.cover(0.0,40.0);assertTrue(partial.flush(true))
            assertFalse("A film recognized only in part stays paused",ListeningTasks.finished(ListeningCueCache.load(dir,"p",false),spec("")))
        } finally { dir.deleteRecursively() }
    }
    @Test fun leavingTheAppHoldsFilmsOnlyWhileAwayAndPausingAllMarksEachFilm() {
        ListeningTasks({null},{it},{null},{null},{},{},{null},{_,_->}).use { queue->
            val deadline=System.nanoTime()+2_000_000_000
            while(!JSONObject(queue.status()).getBoolean("loaded")&&System.nanoTime()<deadline)Thread.sleep(5)
            fun status()=JSONObject(queue.status())
            fun row(index: Int)=status().getJSONArray("jobs").getJSONObject(index).let{it.getString("state") to it.getString("reason")}
            fun all(operation: String)=assertTrue(queue.command(JSONObject().put("operation",operation)))
            // Starting up already leaves and returns once; a film added after that runs at once.
            queue.foreground(false);queue.foreground(true)
            assertFalse(status().getBoolean("paused"))
            assertTrue(queue.enqueue(spec()));assertEquals("queued" to "",row(0));assertFalse(status().getBoolean("paused"))
            // Asleep it waits; awake it goes on without being asked.
            queue.foreground(false);assertEquals("queued" to "paused",row(0))
            queue.foreground(true);assertEquals("queued" to "",row(0))
            // Pausing all is each film paused, so every card offers to resume it.
            all("pause_all");assertEquals("paused" to "paused",row(0));assertTrue(status().getBoolean("paused"))
            queue.foreground(false);queue.foreground(true);assertEquals("A pause of the viewer's own outlasts sleep","paused" to "paused",row(0))
            // One more film is not held back by an earlier pause.
            assertTrue(queue.enqueue(spec().copy(media="cd".repeat(32))))
            assertEquals("paused" to "paused",row(0));assertEquals("queued" to "",row(1));assertFalse(status().getBoolean("paused"))
            all("pause_all")
            val first=status().getJSONArray("jobs").getJSONObject(0).getString("id")
            assertTrue(queue.command(JSONObject().put("operation","resume").put("id",first)))
            assertEquals("queued" to "",row(0));assertEquals("paused" to "paused",row(1));assertFalse(status().getBoolean("paused"))
            all("pause_all");all("resume_all");assertEquals("queued" to "",row(0));assertEquals("queued" to "",row(1))
            queue.clear(true);all("pause_all");assertFalse("Nothing to pause leaves nothing paused",status().getBoolean("paused"))
        }
    }
    @Test fun applicationQueueDeduplicatesBoundsAndKeepsExplicitPauseUntilResume() {
        ListeningTasks({null},{if(it.startsWith("smb://"))"http://127.0.0.1/a" else it},{null},{null},{},{},{null},{_,_->}).use { queue->
            val deadline=System.nanoTime()+2_000_000_000
            while(!JSONObject(queue.status()).getBoolean("loaded")&&System.nanoTime()<deadline)Thread.sleep(5)
            assertTrue(JSONObject(queue.status()).getBoolean("loaded"))
            assertTrue(queue.command(JSONObject().put("operation","pause_all")))
            assertTrue(queue.enqueue(spec()));assertTrue(queue.enqueue(spec()))
            fun rows()=JSONObject(queue.status()).getJSONArray("jobs")
            assertEquals(1,rows().length())
            val id=rows().getJSONObject(0).getString("id")
            // Only a finished, translated film can be translated again.
            assertFalse(queue.command(JSONObject().put("operation","retranslate").put("id",id)))
            assertTrue(queue.command(JSONObject().put("operation","pause").put("id",id)))
            assertEquals("paused",rows().getJSONObject(0).getString("state"))
            assertTrue(queue.command(JSONObject().put("operation","context").put("media","different")))
            assertEquals("paused",rows().getJSONObject(0).getString("state"))
            assertTrue(queue.enqueue(spec().copy(target="en")))
            assertEquals(2,rows().length())
            assertTrue(queue.command(JSONObject().put("operation","cancel").put("id",id)))
            assertEquals("cancelled",rows().getJSONObject(0).getString("state"))
            assertTrue(queue.command(JSONObject().put("operation","clear_done")))
            assertEquals(1,rows().length())
            repeat(31){assertTrue(queue.enqueue(spec().copy(media="%064x".format(it))))}
            assertFalse(queue.enqueue(spec().copy(media="ff".repeat(32))))
            assertEquals(32,rows().length())
            queue.clear(true);assertEquals(0,rows().length())
            // A film that is not open is measured off-thread, then queued like any other.
            fun settle(){val end=System.nanoTime()+2_000_000_000;while(JSONObject(queue.status()).getInt("adding")>0&&System.nanoTime()<end)Thread.sleep(5)}
            val request=spec().json().put("uri","smb://server/films/a.mkv");request.remove("duration");request.remove("track")
            val probed=JSONObject().put("duration",5400.125).put("start",0.5).put("audio_tracks",JSONArray()
                .put(JSONObject().put("stream_index",1)).put(JSONObject().put("stream_index",2).put("default",true)))
            assertFalse(queue.enqueueFile(JSONObject(request.toString()).put("uri","usb://disk/a.mkv"),{probed},{_,_->""}))
            assertFalse(queue.enqueueFile(JSONObject(request.toString()).put("uri","smb://server/disc.ISO"),{probed},{_,_->""}))
            assertTrue(queue.enqueueFile(request,{path->assertEquals("http://127.0.0.1/a",path);probed},{_,_->"ab".repeat(32)}));settle()
            assertEquals(1,rows().length());assertEquals(2,rows().getJSONObject(0).getInt("track"));assertEquals("smb://server/films/a.mkv",rows().getJSONObject(0).getString("uri"));assertEquals("",JSONObject(queue.status()).getString("add_error"))
            assertTrue(queue.enqueueFile(request,{JSONObject().put("duration",0.0).put("audio_tracks",JSONArray())},{_,_->""}));settle()
            assertEquals("source_unavailable",JSONObject(queue.status()).getString("add_error"));assertEquals(1,rows().length())
            for((error,reason) in listOf(CloudFailure("cloud_file_missing") to "source_missing",CloudFailure("cloud_login_required") to "login_required",
                java.net.SocketTimeoutException() to "network_timeout",IllegalStateException("no sound") to "source_unavailable")){
                assertTrue(queue.enqueueFile(request,{throw error},{_,_->""}));settle()
                assertEquals(reason,JSONObject(queue.status()).getString("add_error"))
            }
            assertTrue(queue.enqueueFile(JSONObject(request.toString()).put("media","cd".repeat(32)),{probed},{_,_->error("no model")}));settle()
            assertEquals("model_missing",JSONObject(queue.status()).getString("add_error"))
            queue.clear(true);assertEquals(0,rows().length())
            assertTrue(queue.enqueue(spec()))
            queue.command(JSONObject().put("operation","context").put("memory","none"))
            assertEquals("Privacy downgrade removes persistent descriptors",0,rows().length())
            assertTrue(queue.enqueue(spec().copy(persist=false)))
            queue.command(JSONObject().put("operation","context").put("protected_locked",true))
            assertEquals("A legacy favorites lock must not remove a session task",1,rows().length())
        }
    }
}

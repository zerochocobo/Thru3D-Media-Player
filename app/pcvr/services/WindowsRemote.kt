package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.util.Base64
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import javax.xml.stream.XMLInputFactory
import javax.xml.stream.XMLStreamConstants

/** StAX adapter for the pull parser used by the shared, depth-limited host reader. */
internal class PcXml(bytes: ByteArray) {
    companion object {
        const val START_TAG = XMLStreamConstants.START_ELEMENT
        const val END_TAG = XMLStreamConstants.END_ELEMENT
        const val END_DOCUMENT = XMLStreamConstants.END_DOCUMENT
        const val TEXT = XMLStreamConstants.CHARACTERS
    }
    private val xml = XMLInputFactory.newDefaultFactory().apply {
        setProperty(XMLInputFactory.SUPPORT_DTD,false)
        setProperty(XMLInputFactory.IS_SUPPORTING_EXTERNAL_ENTITIES,false)
        setProperty(XMLInputFactory.IS_COALESCING,true)
    }.createXMLStreamReader(bytes.inputStream(),"UTF-8")
    var depth = 0
    val eventType get() = xml.eventType
    val name get() = xml.localName
    val text get() = xml.text
    fun getAttributeValue(ns: String?,key: String) = xml.getAttributeValue(ns,key)
    fun nextTag() = xml.nextTag()
    fun next(): Int {
        if (eventType==END_TAG) depth--
        val kind = xml.next()
        if (kind==XMLStreamConstants.DTD || kind==XMLStreamConstants.ENTITY_REFERENCE) throw PcProblem("protocol")
        if (kind==START_TAG) depth++
        return kind
    }
}

/** Separate anonymous-pipe owner. Pairing is committed only after DPAPI acknowledges the write. */
internal class WindowsRemote {
    private class Write(val data: String,val epoch: Int) {
        val ready = CountDownLatch(1)
        var accepted = false
    }
    private val pending = AtomicReference<Write?>()
    private val connection = PcConnection(this)
    private var epoch = 0
    private var client = 0
    private var loaded = false
    private var controller = -1
    private var lastButtons = 0
    private var browsing = false
    private var scanDeadline = 0L
    var pairs = "{}"
        private set

    fun save(data: String, epoch: Int): Boolean {
        val write = Write(data,epoch)
        if (!pending.compareAndSet(null,write)) return false
        return try { write.ready.await(8, TimeUnit.SECONDS) && write.accepted }
        finally { pending.compareAndSet(write,null) }
    }

    private fun pad(state: JSONArray?) {
        val id = state?.optInt(0,-1) ?: -1
        val pad = connection.gamepad
        if (id!=controller) {
            if (controller>=0) pad.device(controller,false)
            controller=id
            lastButtons=0
            if (id>=0) pad.device(id,true)
        }
        if (id<0 || state==null || state.length()!=8) return
        val buttons = state.getInt(1)
        val time = System.nanoTime()/1000000L
        for (k in 0..15) {
            val flag = 1 shl k
            if ((buttons xor lastButtons) and flag != 0) pad.key(id,flag,buttons and flag != 0,time)
        }
        lastButtons=buttons
        fun value(n:Int)=state.optDouble(n,0.0).toFloat()
        pad.axes(id,value(2),value(3),value(4),value(5),value(6),value(7),0f,0f)
    }

    private fun stopScan() {
        if (browsing) PcNative.discovery(0)
        browsing=false
        scanDeadline=0
    }

    private fun scan(enable: Boolean) {
        if (!enable) return
        if (scanDeadline==0L) {
            scanDeadline=System.nanoTime()+6000000000L
            PcNative.discovery(1)
            browsing=true
        }
        if (!browsing) return
        for (i in 0 until 64) {
            val fields=(PcNative.discovery(2) ?: break).split(':',limit=3)
            if (fields.size==3) connection.discovered(epoch,fields[0],fields[1].toIntOrNull() ?: 0,fields[2])
        }
        if (System.nanoTime()>=scanDeadline) stopScan()
    }

    fun dispatch(q: JSONObject): JSONObject {
        if (!loaded) {
            // Fail before showing a pair prompt if the native component is missing.
            PcNative.discovery(0)
            pairs=q.getString("pairs")
            loaded=true
        }
        val op=q.optString("action")
        val save=pending.get()
        if (save!=null && (op.isNotEmpty() || q.has("saved"))) {
            save.accepted=q.optBoolean("saved") && save.epoch==epoch
            save.ready.countDown()
        }
        if (op.isNotEmpty()) {
            require(op in listOf("scan","probe","pair","repair","start","stop","quit","forget"))
            val args=q.getJSONObject("args")
            if (op=="quit") {
                require(client>0 && args.optInt("epoch",-1)==client)
                args.put("epoch",epoch)
            }
            stopScan()
            pad(null)
            val next = connection.command(op,args.toString())
            if (next<0) throw PcProblem("unavailable")
            epoch=next
            client=q.getInt("client")
        }
        if (q.getInt("client")!=client) throw PcProblem("protocol")
        val discover=q.optBoolean("discover")
        val inputs=q.optJSONArray("events")
        val visible=q.getBoolean("focus")
        connection.focus(visible)
        // Apply the current buttons and axes before request(true) and poll().
        pad(if (visible) q.optJSONArray("pad") else null)
        if (visible && inputs!=null) for (i in 0 until minOf(inputs.length(),256)) {
            val row=inputs.getJSONArray(i)
            // The VR controllers as a gamepad: buttons, left stick, right stick, triggers (remote.gd).
            if (row.getInt(0)==15) connection.controllers(epoch,row.getInt(1),row.getInt(2),row.getInt(3),row.getInt(4),row.getInt(5),
                row.getInt(6),row.getInt(7))
            else connection.input(epoch,row.getInt(0),row.getInt(1),row.getInt(2),row.getString(3))
        }
        var result=JSONObject(connection.poll()).put("epoch",client)
        if (result.optString("state")=="scanning") {
            scan(discover && visible)
            result=JSONObject(connection.poll()).put("epoch",client)
            if (!browsing) result.put("state","list")
        }
        val reply=JSONObject().put("status",result)
        pending.get()?.takeIf { it.epoch==epoch && it.ready.count>0 }?.let { reply.put("store",it.data) }
        if (result.optString("state")=="playing") {
            if (q.optBoolean("shown")) PcNative.presented()
            connection.shake(epoch).let { if (it>0) reply.put("motors",it) }
            val list=JSONArray()
            var len=0
            while (list.length()<48 && len<6291456) {
                val pkt=PcNative.packet() ?: break
                if (pkt.isEmpty()) break
                len+=pkt.size
                val id = when (pkt[0].toInt()) { 1 -> 264; 2 -> 265; else -> 0 }
                list.put(JSONArray().put(id).put(System.nanoTime()/1000000L).put("")
                    .put(Base64.getEncoder().encodeToString(pkt.copyOfRange(1,pkt.size))))
            }
            reply.put("packets",list)
        }
        return reply
    }

    fun close() {
        stopScan()
        pending.get()?.ready?.countDown()
        connection.close()
    }
}

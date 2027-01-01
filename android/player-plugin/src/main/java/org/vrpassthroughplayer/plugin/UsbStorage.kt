package org.vrpassthroughplayer.plugin

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbDeviceConnection
import android.hardware.usb.UsbInterface
import android.hardware.usb.UsbManager
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.os.storage.StorageManager
import org.json.JSONArray
import org.json.JSONObject
import java.io.Closeable
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

internal object UsbClaimPolicy {
    const val BUSY = "USB device is in use"
    const val BUSY_MOUNTED = "USB device is in use; open a system-mounted entry"
    // PICO system mounts list folders through SAF but cannot hand file descriptors to apps;
    // once the system ejects the disk, this app's own read-only backend can claim it.
    const val BUSY_EJECT = "USB device is in use; eject it in system settings, then retry"
    /** A URI from an earlier session whose volume is not on any disk this app can open now. */
    const val RECONNECT = "USB drive changed; open it again from Local files"
    /** The same while the headset lists no USB drive whatever. */
    const val ABSENT = "No USB drive detected"
    /** The drive is there and the system has not let this app read it. */
    const val DENIED = "USB access denied"
    fun unmatched(drives: Int) = if (drives == 0) ABSENT else RECONNECT
    /** Whether failed work may bring the disk back. A reader that was told to stop fails like a lost disk, but the
     *  connection is fine and others read on it; connecting again on its thread would only end it for them. */
    fun mayReconnect(stopped: Boolean) = !stopped && !Thread.currentThread().isInterrupted
    fun pico(manufacturer: String?, brand: String?) =
        manufacturer.orEmpty().contains("pico", true) || brand.orEmpty().contains("pico", true)
    /** A forced claim on a system-held disk needs both the user's request and a PICO device. */
    fun userTakeover(requested: Boolean, manufacturer: String?, brand: String?) = requested && pico(manufacturer, brand)
    /** Outside PICO a system-mounted disk always refuses a normal claim; its system entries already read it. */
    fun listManaged(systemMounted: Boolean, active: Boolean, manufacturer: String?, brand: String?) =
        active || !systemMounted || pico(manufacturer, brand)
    fun busyMessage(systemMounted: Boolean, manufacturer: String?, brand: String?) = when {
        !systemMounted -> BUSY
        pico(manufacturer, brand) -> BUSY_EJECT
        else -> BUSY_MOUNTED
    }
}

/** The request number of a question that no folder listing waits for. */
private const val ASK=Int.MIN_VALUE
/** A disk that could not be connected again is left alone this long, so waiting readers do not queue up on it. */
private const val RECONNECT_REST_MS=5000L

/** USB sessions have private URIs, never writable file paths. Only explicit browsing opens/reopens one. */
internal class UsbStorage(private val host: () -> Activity?, private val emit: (Int,String)->Unit, private val changed: ()->Unit) : Closeable {
    private val worker=Executors.newSingleThreadExecutor { Thread(it,"ThruUsbStorage") }
    private val sessions=linkedMapOf<String,Session>()
    private val waiting=mutableMapOf<String,MutableList<Triple<Int,String,Boolean>>>()
    private var watched: Context?=null
    @Volatile private var closed=false
    private fun enqueue(task:()->Unit):Boolean {
        if(closed) return false
        return try { worker.execute(task); true } catch(_:RejectedExecutionException) { false }
    }
    private val action get() = (host()?.packageName ?: "org.vrpassthroughplayer")+".USB_STORAGE_PERMISSION"
    private class Session(val device: UsbDevice) {
        val token=UUID.randomUUID().toString()
        val root="usb://$token"
        val generation=AtomicInteger()
        @Volatile var active=false
        @Volatile var stopping=false
        /** Counts the connections made, so a reader can tell that its own one is over. */
        @Volatile var epoch=0
        /** The disk stopped answering and could not be connected again: when, and why. */
        @Volatile var lost: Pair<Long,String>?=null
        /** One user-confirmed takeover of an interface the PICO system still holds. */
        @Volatile var takeover=false
        /** Stopped by the user: only browsing this session again reopens it, never an old URI. */
        @Volatile var halted=false
        var connection: UsbDeviceConnection?=null
        var face: UsbInterface?=null
        val blocks=linkedMapOf<Int,UsbBulkDevice>()
        val partitions=linkedMapOf<String,Pair<Int,UsbPartitions.Partition>>()
        val volumes=mutableSetOf<Long>()
        val mounted=mutableMapOf<String,Pair<Long,Int>>()
        val subtitleIdentities=mutableMapOf<String,String>()
        val streams=linkedMapOf<String,LocalStreamServer>()
        var stage="discovery"
        var scan=JSONObject()
    }
    private fun manager() = host()?.getSystemService(UsbManager::class.java) ?: throw IOException("USB unavailable")
    private fun face(device: UsbDevice) = (0 until device.interfaceCount).map(device::getInterface).firstOrNull {
        it.interfaceClass==UsbConstants.USB_CLASS_MASS_STORAGE && it.interfaceSubclass==6 && it.interfaceProtocol==80
    }
    private val receiver=object:BroadcastReceiver() {
        @Suppress("DEPRECATION") override fun onReceive(context: Context,intent: Intent) {
            val device=intent.getParcelableExtra<UsbDevice>(UsbManager.EXTRA_DEVICE) ?: return
            if(intent.action==action) {
                val requests=synchronized(this@UsbStorage) { waiting.remove(device.deviceName).orEmpty().toList() }
                for((id,path,subtitlesOnly) in requests) {
                    if(id==ASK) continue // A film was waiting, not a folder: it is played again by its viewer.
                    // Query the authoritative grant; immutable PendingIntents need no fill-in extras.
                    if(runCatching { manager().hasPermission(device) }.getOrDefault(false)) browse(id,path,subtitlesOnly)
                    else emit(id,JSONObject().put("source","local").put("state","error").put("path",path).put("error","USB access denied").toString())
                }
            } else {
                val detached=if(intent.action==UsbManager.ACTION_USB_DEVICE_DETACHED) synchronized(this@UsbStorage) {
                    sessions[device.deviceName]?.also { it.active=false; it.stopping=true }
                } else null
                enqueue { runCatching {
                    detached?.let { s-> stop(s); synchronized(this@UsbStorage) { if(sessions[device.deviceName]===s) sessions.remove(device.deviceName) } }
                    roots(); changed()
                } }
            }
        }
    }
    @Synchronized private fun watch() {
        if(watched!=null || closed) return
        val context=host()?.applicationContext ?: return
        val filter=IntentFilter().apply { addAction(action); addAction(UsbManager.ACTION_USB_DEVICE_ATTACHED); addAction(UsbManager.ACTION_USB_DEVICE_DETACHED) }
        if(Build.VERSION.SDK_INT>=33) context.registerReceiver(receiver,filter,Context.RECEIVER_NOT_EXPORTED) else context.registerReceiver(receiver,filter)
        watched=context
    }
    fun roots(): JSONArray {
        val result=JSONArray(); if(closed) return result
        if(runCatching { watch() }.isFailure) return result
        val devices=runCatching { manager().deviceList.values.filter { face(it)!=null }.associateBy { it.deviceName } }.getOrElse { return result }
        val removed=mutableListOf<Session>()
        val cancelled=mutableListOf<Triple<Int,String,Boolean>>()
        val present=synchronized(this) {
            if(closed) return result
            for(key in sessions.keys.toList()) if(key !in devices) {
                removed.add(sessions.remove(key)!!.also { it.active=false })
                cancelled.addAll(waiting.remove(key).orEmpty())
            }
            devices.map { (key,device)->sessions.getOrPut(key) { Session(device) } }
        }
        // Native close can wait for an in-flight transfer. Never hold the registry monitor
        // during that wait: detach/stop callbacks on Android's UI thread must stay responsive.
        removed.forEach { stop(it) }
        cancelled.forEach { (id,path)->replyError(id,path,"USB storage unavailable") }
        val systemMounted=busySystemStorage()
        for(s in present) {
            if(!UsbClaimPolicy.listManaged(systemMounted, s.active, Build.MANUFACTURER, Build.BRAND)) continue
            result.put(JSONObject().put("id",s.root).put("title",runCatching { s.device.productName }.getOrNull()?.takeIf { it.isNotBlank() } ?: "USB storage")
                .put("volume",true).put("container",true).put("removable",true).put("managed_usb",true).put("read_only",true)
                .put("storage_access","usb")
                .put("can_delete",false).put("can_rename",false).put("active",s.active))
        }
        return result
    }
    private fun allRoots(): JSONArray {
        val context=host() ?: throw IOException("USB unavailable")
        val roots=LocalStorageVolumes.roots(context)
        val raw=roots(); for(i in 0 until raw.length()) roots.put(raw.get(i))
        return roots
    }
    @Synchronized private fun session(uri: String): Session {
        val parsed=Uri.parse(uri)
        require(parsed.scheme=="usb" && parsed.query==null && parsed.fragment==null && parsed.userInfo==null)
        return sessions.values.firstOrNull { it.token==parsed.authority } ?: throw IOException("USB storage unavailable")
    }
    private class AccessNeeded(val session: Session): IOException(UsbClaimPolicy.DENIED)
    /** A film opened from the history never passed a folder, where the system's question is asked. It failed with
     *  the question unasked, every time. Only the viewer's own opening calls this: covers and the
     *  preparation of neighbouring files must not raise a system window. */
    fun askAccess(error: Throwable) {
        val needed=generateSequence(error) { it.cause }.take(8).filterIsInstance<AccessNeeded>().firstOrNull() ?: return
        val asked=runCatching { request(ASK,"",needed.session,needed.session.generation.get(),false) }.isSuccess
        if(PlaybackPrivacy.diagnostics) android.util.Log.i("ThruUsb", "permission asked for a film asked=$asked")
    }
    /** "old token/partition" -> the live session and partition key that now carry that volume. */
    private val relocated=mutableMapOf<String,Pair<Session,String>>()
    /**
     * History and favorites keep the URI of the session they were made in; a restart or replug
     * gives every disk a new token. The partition segment names its volume, so the same volume
     * is opened again under whichever present session carries it. A disk the user stopped stays
     * closed until browsed again; a disk without the grant raises [AccessNeeded].
     */
    private fun current(uri: String): String {
        val parsed=Uri.parse(uri)
        require(parsed.scheme=="usb" && parsed.query==null && parsed.fragment==null && parsed.userInfo==null)
        val key=parsed.pathSegments.firstOrNull()
        val old="${parsed.authority}/$key"
        synchronized(this) {
            if(sessions.values.any { it.token==parsed.authority }) return uri
            relocated[old]?.let { (s,match)->
                if(sessions[s.device.deviceName]===s && s.active && !s.halted && !s.stopping) UsbVolumeKey.rewrite(uri,s.root,match)?.let { return it }
            }
        }
        val tag=key?.let(UsbVolumeKey::tag) ?: throw IOException(UsbClaimPolicy.RECONNECT)
        roots()
        var denied: Session?=null
        for(s in synchronized(this) { sessions.values.toList() }) {
            if(s.stopping || s.halted || closed) continue
            if(!s.active) {
                if(!runCatching { manager().hasPermission(s.device) }.getOrDefault(false)) { denied=denied ?: s; continue }
                if(runCatching { connect(s) }.isFailure) continue
            }
            val match=synchronized(s) { s.partitions.keys.firstOrNull { UsbVolumeKey.tag(it)==tag } } ?: continue
            val moved=UsbVolumeKey.rewrite(uri,s.root,match) ?: break
            synchronized(this) { if(relocated.size>=64) relocated.clear(); relocated[old]=s to match }
            if(PlaybackPrivacy.diagnostics) android.util.Log.i("ThruUsb", "relocated old session uri")
            return moved
        }
        val drives=synchronized(this) { sessions.size }
        if(PlaybackPrivacy.diagnostics) android.util.Log.w("ThruUsb", "relocate failed present=$drives denied=${denied!=null}")
        denied?.let { throw AccessNeeded(it) }
        throw IOException(UsbClaimPolicy.unmatched(drives))
    }
    private fun busySystemStorage(): Boolean = host()?.getSystemService(StorageManager::class.java)?.storageVolumes?.any {
        it.isRemovable && it.state !in listOf("unmounted","unmountable","removed","bad_removal")
    } ?: true
    private fun connect(s: Session) = synchronized(s) {
        // Consume the request before any early return so it never forces a later reconnect.
        val takeover=s.takeover.also { s.takeover=false }
        check(!s.stopping && !closed) { "USB access stopped" }
        if(s.active && s.connection!=null) return@synchronized
        s.scan=JSONObject(); s.stage="permission"
        val manager=manager(); check(manager.hasPermission(s.device)) { "USB access denied" }
        check(manager.deviceList[s.device.deviceName]?.deviceId==s.device.deviceId) { "USB storage unavailable" }
        val f=face(s.device) ?: throw IOException("Unsupported USB device")
        val c=manager.openDevice(s.device) ?: throw IOException("USB storage unavailable")
        var claimed=false
        try {
            s.stage="claim"
            claimed=c.claimInterface(f,false)
            // PICO system mounts list folders but cannot hand files to apps. Only an explicit user
            // takeover detaches the system driver there, which the system treats as a removal.
            if(!claimed && UsbClaimPolicy.userTakeover(takeover, Build.MANUFACTURER, Build.BRAND)) claimed=c.claimInterface(f,true)
            // Some kernels bind usb-storage even to an unmountable filesystem. Detach that
            // idle driver only after a conservative system-volume check, never a mounted one.
            if(!claimed && !busySystemStorage()) { Thread.sleep(350); if(!busySystemStorage()) claimed=c.claimInterface(f,true) }
            if(!claimed) throw IOException(UsbClaimPolicy.busyMessage(busySystemStorage(), Build.MANUFACTURER, Build.BRAND))
            s.connection=c; s.face=f; s.active=true
            s.stage="lun"
            val value=ByteArray(1)
            val got=c.controlTransfer(0xa1,0xfe,0,f.id,value,1,1000)
            val max=if(got==1) value[0].toInt() and 255 else 0
            if(max>15) throw IOException("Invalid USB LUN response")
            s.stage="scan"
            val scan=UsbProbe.scan(0..max, { s.active && !s.stopping && !closed }) { lun ->
                UsbBulkDevice(c,f,lun) { s.active && !s.stopping && !closed }.also { s.blocks[lun]=it }
            }
            s.scan=scan.json()
            scan.found.forEach { (lun,p) ->
                // The volume serial goes into the partition segment, so an old URI finds this volume again.
                val identity=s.blocks[lun]?.let { disk-> runCatching {
                    UsbSubtitleIdentity.partition(p,disk.sectorSize,ByteArray(disk.sectorSize).also { disk.readBlocks(p.first,it) })
                }.getOrNull() }
                val key=UsbVolumeKey.key(lun,p.first,identity)
                s.partitions[key]=lun to p
                identity?.let { s.subtitleIdentities[key]=it }
            }
            if(PlaybackPrivacy.diagnostics) android.util.Log.i("ThruUsb", "scan ${s.scan}")
            if(s.partitions.isEmpty()) throw IOException(scan.error())
            s.stage="ready"; s.epoch++; s.lost=null
        } catch(e:Exception) {
            s.active=false; s.blocks.values.forEach { it.close() }; s.blocks.clear(); s.partitions.clear(); s.connection=null; s.face=null
            if(claimed) c.releaseInterface(f); c.close(); throw e
        }
    }
    private fun request(id: Int,path: String,s: Session,generation:Int?,subtitlesOnly:Boolean) {
        val first=synchronized(this) {
            check(!s.stopping && s.generation.get()==generation) { "USB access stopped" }
            val queue=waiting.getOrPut(s.device.deviceName){mutableListOf()}; queue.add(Triple(id,path,subtitlesOnly)); queue.size==1
        }
        if(first) host()?.runOnUiThread {
            if(!closed && s.generation.get()==generation && synchronized(this) { waiting[s.device.deviceName]?.isNotEmpty()==true }) try {
                val intent=Intent(action).setPackage(host()?.packageName).putExtra(UsbManager.EXTRA_DEVICE,s.device)
                val pending=PendingIntent.getBroadcast(host(),s.device.deviceId,intent,PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
                manager().requestPermission(s.device,pending)
            } catch (_:Exception) {
                val queued=synchronized(this) { if(s.generation.get()==generation) waiting.remove(s.device.deviceName).orEmpty() else emptyList() }
                queued.forEach { (request,where)->replyError(request,where,"USB access denied") }
            }
        }
    }
    /** User action on PICO: the next connection may detach the system driver from this disk. */
    fun takeover(id: Int,path: String) {
        if(closed) return
        if(UsbClaimPolicy.pico(Build.MANUFACTURER, Build.BRAND)) runCatching { session(path) }.getOrNull()?.takeover=true
        browse(id,path)
    }
    fun browse(id: Int,path: String,subtitlesOnly:Boolean=false) {
        if(closed) return
        val requested=runCatching { session(path) }.getOrNull()
        val generation=requested?.generation?.get()
        enqueue {
            var target=path
            try {
                roots()
                // An old session's folder (history, favorites) reopens on the disk that carries its volume.
                if(requested==null) target=current(path)
                val s=session(target)
                if(requested!=null) check(s===requested && s.generation.get()==generation) { "USB access stopped" }
                check(!s.stopping) { "USB access stopped" }
                if(!manager().hasPermission(s.device)) { request(id,path,s,s.generation.get(),subtitlesOnly); return@enqueue }
                s.halted=false
                emit(id,JSONObject().put("source","local").put("state","loading").put("path",path).put("error","Reading USB storage…").toString())
                connect(s)
                val entries=if(target.trimEnd('/')==s.root) synchronized(s) {
                    JSONArray().apply { s.partitions.forEach { (key,value)-> put(JSONObject().put("id",s.root+"/"+key).put("title",value.second.filesystem+" · "+(s.partitions.keys.indexOf(key)+1)).put("container",true).put("read_only",true).put("can_delete",false).put("can_rename",false)) } }
                } else { s.stage="filesystem"; directory(target,!subtitlesOnly).let { if(subtitlesOnly) SidecarSubtitles.directoryEntries(it) else it }.also { s.stage="ready" } }
                emit(id,JSONObject().put("source","local").put("state","ready").put("path",path).put("all_files",true).put("entries",entries).put("volumes",allRoots())
                    .apply { if(target!=path) put("live_path",target) }.toString())
            } catch(e:AccessNeeded) {
                // The grant arrives through the receiver, which browses [path] again and resolves it then.
                if(runCatching { request(id,path,e.session,e.session.generation.get(),subtitlesOnly) }.isFailure) replyError(id,path,"USB access denied")
            } catch(e:Exception) {
                val s=runCatching { session(target) }.getOrNull()
                if(PlaybackPrivacy.diagnostics) android.util.Log.w("ThruUsb", "browse failed stage=${s?.stage ?: "discovery"} kind=${e.javaClass.simpleName}")
                emit(id,JSONObject().put("source","local").put("state","error").put("path",path).put("access_kind","none")
                    .put("error",e.message?.takeIf { it.isNotBlank() } ?: "USB storage unavailable")
                    .put("usb_stage",s?.stage ?: "discovery").put("usb_scan",s?.scan ?: JSONObject()).toString())
            }
        }
    }
    private fun replyError(id: Int,path: String,error: String) = if(id==ASK) Unit else emit(id,JSONObject().put("source","local").put("state","error").put("path",path).put("error",error).toString())
    internal class PartitionReader(val disk: UsbBlocks,val part: UsbPartitions.Partition,val alive: ()->Boolean) {
        private val cache=object:LinkedHashMap<Long,ByteArray>(64,0.75f,true) { override fun removeEldestEntry(eldest:MutableMap.MutableEntry<Long,ByteArray>?)=size>64 }
        val length=part.count*disk.sectorSize
        @Synchronized fun read(offset: Long,data: ByteArray): Int {
            if(!alive()) throw IOException("USB access stopped")
            require(offset>=0 && offset<=length && data.size<=length-offset)
            var at=offset; var out=0
            while(out<data.size) {
                if(!alive()) throw IOException("USB access stopped")
                val base=at/65536*65536
                val bytes=cache.getOrPut(base) { ByteArray(minOf(65536L,length-base).toInt()).also { disk.readBlocks(part.first+base/disk.sectorSize,it) } }
                val start=(at-base).toInt(); val n=minOf(data.size-out,bytes.size-start)
                bytes.copyInto(data,out,start,start+n); at+=n; out+=n
            }
            if(!alive()) throw IOException("USB access stopped")
            return out
        }
    }
    private inner class Opened(val session:Session,val volume:Long,val path:String,val key:String,val epoch:Int): UsbMounts.Mount {
        private val released=AtomicBoolean()
        override fun open():Long { check(session.active) { "USB access stopped" }; return UsbFsNative.open(volume,path.toByteArray(Charsets.UTF_8)) }
        override fun size(file:Long)=UsbFsNative.size(file)
        override fun read(file:Long,offset:Long,buffer:ByteArray,length:Int):Int {
            check(session.active) { "USB access stopped" }
            return UsbFsNative.read(file,offset,buffer,minOf(length,1024*1024))
        }
        override fun close(file:Long)=UsbFsNative.closeFile(file)
        override fun release() { if(released.compareAndSet(false,true)) this@UsbStorage.release(this) }
    }
    /**
     * A USB reset takes the interface off this app while the disk stays plugged in: the session looked
     * active, every transfer failed, and browsing kept using the dead connection. True when the
     * failed work is worth one more try: the same disk answers, if need be over a new connection. A disk the
     * system has taken back meanwhile is not forced away from it: that still needs the user's own request,
     * and the reason says so.
     */
    private fun reconnect(s: Session,epoch: Int):Boolean = synchronized(s) {
        if(!UsbClaimPolicy.mayReconnect(closed || s.halted || s.stopping)) return@synchronized false
        if(s.active) {
            if(s.epoch!=epoch) return@synchronized true // another reader connected it already
            val failed=s.blocks.values.filter { it.broken }
            if(failed.isEmpty()) return@synchronized false // the disk answered: a missing file or a bad sector
            if(failed.all { it.answers() }) return@synchronized true // only that transfer was lost
        } else {
            val (at,reason)=s.lost ?: return@synchronized false
            if(SystemClock.elapsedRealtime()-at<RECONNECT_REST_MS) throw IOException(reason)
        }
        drop(s)
        try { connect(s) } catch(e:Exception) {
            s.lost=SystemClock.elapsedRealtime() to (e.message?.takeIf { it.isNotBlank() } ?: "USB storage unavailable")
            if(PlaybackPrivacy.diagnostics) android.util.Log.w("ThruUsb", "reconnect failed stage=${s.stage} kind=${e.javaClass.simpleName} reason=${e.message}")
            throw e
        }
        if(PlaybackPrivacy.diagnostics) android.util.Log.i("ThruUsb", "reconnected epoch=${s.epoch}")
        true
    }
    private fun mount(path: String): Opened {
        check(UsbFsNative.available) { "USB storage unavailable" }
        val uri=current(path)
        val s=session(uri)
        val epoch=s.epoch
        return try { attach(s,uri) } catch(e:Exception) { if(!reconnect(s,epoch)) throw e; attach(s,uri) }
    }
    private fun attach(s: Session,uri: String): Opened {
        return synchronized(s) {
            if(!s.active) throw IOException("USB access stopped")
            val parts=Uri.parse(uri).pathSegments
            require(parts.isNotEmpty() && parts.none { it=="." || it==".." || '/' in it || '\\' in it || '\u0000' in it })
            val (lun,part)=s.partitions[parts[0]] ?: throw IOException("USB partition unavailable")
            val disk=s.blocks[lun] ?: throw IOException("USB storage unavailable")
            val existing=s.mounted[parts[0]]
            val volume=existing?.first ?: PartitionReader(disk,part) { s.active && !closed }.let { reader ->
                UsbFsNative.mount(reader,reader.length,disk.sectorSize,part.filesystem=="NTFS")
            }
            s.mounted[parts[0]]=volume to ((existing?.second ?: 0)+1)
            s.volumes.add(volume)
            Opened(s,volume,"/"+parts.drop(1).joinToString("/"),parts[0],s.epoch)
        }
    }
    private fun release(open:Opened) = synchronized(open.session) {
        val existing=open.session.mounted[open.key]
        if(existing?.first==open.volume) {
            if(existing.second>1) open.session.mounted[open.key]=open.volume to existing.second-1
            else { UsbFsNative.closeVolume(open.volume); open.session.volumes.remove(open.volume); open.session.mounted.remove(open.key) }
        }
        Unit
    }
    private fun child(parent:String,name:String)=parent.trimEnd('/')+"/"+Uri.encode(name)
    private fun directory(path:String,mediaOnly:Boolean):JSONArray {
        val uri=current(path)
        var open=mount(uri)
        return try {
            val listed=try { UsbFsNative.list(open.volume,open.path.toByteArray(Charsets.UTF_8)) } catch(e:Exception) {
                if(!reconnect(open.session,open.epoch)) throw e
                open.release(); open=mount(uri)
                UsbFsNative.list(open.volume,open.path.toByteArray(Charsets.UTF_8))
            }
            val raw=JSONArray(listed.toString(Charsets.UTF_8))
            val all=(0 until raw.length()).map(raw::getJSONObject)
            val previews=if(mediaOnly) InsvPreflight.hidden(all.map { it.getString("name") }) else emptySet()
            val rows=all.filter { !it.getString("name").startsWith('.') && it.getString("name") !in previews && (it.getBoolean("directory") || !mediaOnly || MediaKinds.listedFileName(it.getString("name"))) }
                .sortedWith(compareBy({ !it.getBoolean("directory") },{ it.getString("name").lowercase() }))
            JSONArray().apply { for(row in rows) {
                val name=row.getString("name"); val folder=row.getBoolean("directory"); val location=child(uri,name)
                put(JSONObject().put("id",location).put("uri",location).put("title",name).put("container",folder).put("size",row.getLong("size"))
                    .put("kind",if(folder) "folder" else MediaKinds.fileNameKind(name)).put("read_only",true).put("can_delete",false).put("can_rename",false)
                    .apply { if(folder && BlurayFolderImage.named(name)) put("disc_uri",location) })
            } }
        } finally { open.release() }
    }
    fun source(uri:String): StreamSource = UsbFileSource(object:UsbMounts {
        override fun mount():UsbMounts.Mount=this@UsbStorage.mount(uri)
        override fun reconnect(stale:UsbMounts.Mount)=(stale as Opened).let { reconnect(it.session,it.epoch) }
    })
    /** A cached PDF block still belongs to the particular USB session that supplied it. */
    fun documentSource(path: String, cancellation: CloudCancellation): PdfNetworkSource {
        val uri = current(path)
        val device = session(uri)
        val generation = device.generation.get()
        val validate = {
            check(!closed && !cancellation.cancelled && device.active && !device.stopping &&
                device.generation.get() == generation) { "USB access stopped" }
        }
        validate()
        return PdfNetworkSource(source(uri), validate)
    }
    fun siblings(uri:String):JSONArray = directory(uri.substringBeforeLast('/'),false)
    /** Every row of the folder [uri] names; null when it is missing. */
    fun children(uri:String):JSONArray? = try { directory(uri,false) } catch(e:java.io.FileNotFoundException) { null }
    fun descendant(uri:String,path:String)=path.split('/').fold(uri) { at,name -> child(at,name) }
    fun subtitleIdentity(path:String):String {
        val uri=current(path)
        val s=session(uri)
        return synchronized(s) {
            check(s.active && !s.stopping && !closed) { "USB access stopped" }
            val parts=Uri.parse(uri).pathSegments
            val (lun,part)=s.partitions[parts.first()] ?: throw IOException("USB partition unavailable")
            val key=s.subtitleIdentities.getOrPut(parts.first()) {
                val disk=s.blocks[lun] ?: throw IOException("USB storage unavailable")
                val boot=ByteArray(disk.sectorSize).also { disk.readBlocks(part.first,it) }
                UsbSubtitleIdentity.partition(part,disk.sectorSize,boot)
            }
            "usb://stable/$key/"+parts.drop(1).joinToString("/") { Uri.encode(it) }
        }
    }
    fun sibling(uri:String,name:String)=child(uri.substringBeforeLast('/'),name)
    fun forgetStream(uri:String) {
        val values=synchronized(this) { sessions.values.toList() }
        values.forEach { s->synchronized(s) { s.streams.remove(uri) } }
    }
    fun stream(uri:String,server:LocalStreamServer):String = publish(uri,server,source(uri),Uri.parse(uri).lastPathSegment ?: "video")
    /** [source] reads files of [uri]'s device and is revoked with it, like any single-file stream. */
    fun publish(uri:String,server:LocalStreamServer,source:StreamSource,name:String,isoMemory:String?=null):String {
        val s=try { session(current(uri)) } catch(e:Exception) { source.close(); throw e }
        return synchronized(s) {
            try { check(s.active && !s.stopping) { "USB access stopped" }; server.publish(source,name,isoMemory).also { s.streams[it]=server } }
            catch(e:Exception) { source.close(); throw e }
        }
    }
    fun stop(id:Int,path:String) {
        val s=runCatching { session(path) }.getOrNull()
        if(s==null || closed) {
            emit(id,JSONObject().put("source","local_eject").put("state","error").put("volume_id",path).put("error","USB storage unavailable").toString())
            return
        }
        s.generation.incrementAndGet()
        s.halted=true
        s.stopping=true; s.active=false // Invalidate callbacks immediately, before waiting for native readers.
        val cancelled=synchronized(this) { waiting.remove(s.device.deviceName).orEmpty().toList() }
        cancelled.forEach { (request,where)->replyError(request,where,"USB access stopped") }
        enqueue {
            try { stop(s); emit(id,JSONObject().put("source","local_eject").put("state","stopped").put("volume_id",s.root).put("unmounted",false).toString()); changed() }
            catch(e:Exception) { emit(id,JSONObject().put("source","local_eject").put("state","error").put("volume_id",s.root).put("error",e.message ?: "USB stop failed").toString()) }
        }
    }
    private fun stop(s:Session)=synchronized(s) {
        s.active=false; s.lost=null
        s.streams.toMap().forEach { (uri,server)->server.revoke(uri) }; s.streams.clear()
        drop(s); s.stopping=false
    }
    /** Ends the connection only: published streams stay, and mount their volume again when they are read. */
    private fun drop(s:Session) {
        s.active=false
        s.volumes.toList().forEach { UsbFsNative.closeVolume(it) }; s.volumes.clear(); s.mounted.clear()
        s.blocks.values.forEach { it.close() }; s.blocks.clear(); s.partitions.clear()
        s.connection?.let { c->s.face?.let { c.releaseInterface(it) }; c.close() }; s.connection=null; s.face=null
    }
    override fun close() {
        val values=synchronized(this) { if(closed) return; closed=true; sessions.values.toList().also { sessions.clear(); waiting.clear() } }
        values.forEach { it.active=false }
        worker.execute { values.forEach { stop(it) }; watched?.let { runCatching { it.unregisterReceiver(receiver) } }; watched=null }
        worker.shutdown()
    }
}

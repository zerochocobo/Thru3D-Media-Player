"""Reuse the Android player-plugin connection state machine in the Windows service."""
import re

NAMES = ("PcHost","PcKeyboard","PcGamepad","PcConnection")


def edit(src,old,new):
    if src.count(old)!=1:
        raise ValueError("Review remote client boundary "+old)
    return src.replace(old,new)


def assemble(part,prefix):
    host=part("PcHost",prefix,None)
    host=re.sub(r'^import (android\..*|org.xmlpull\..*)\n','',host,flags=re.M)
    host=edit(host,'System.loadLibrary("quest_pc_stream")',
        'System.load(java.io.File(ProcessHandle.current().info().command().orElseThrow()).parentFile.resolve("Thru3D-Remote.dll").absolutePath)')
    host=edit(host,'external fun attach(surface: Surface?): Boolean',
              'external fun discovery(op: Int): String?\n    external fun packet(): ByteArray?\n    external fun presented()')
    host=edit(host,"Base64.decode(key, Base64.DEFAULT)","java.util.Base64.getMimeDecoder().decode(key)")
    host=edit(host,part("PcHost","    private fun parser(data:","    private fun xml("),
              "    private fun parser(data: ByteArray) = PcXml(data)\n\n")
    host=host.replace("XmlPullParser.","PcXml.")
    host=re.sub(r'^ +android.util.Log\..*\n','',host,flags=re.M)
    keyboard=prefix+part("PcKeyboard","internal class PcKeyboard(","    private val keyboards")+"""
    private var requested = false
    private var focused = true
    private val panel = linkedSetOf<Int>()
    fun routing() = requested && focused
    fun route(value: Boolean) { requested = value }
    fun focus(value: Boolean) { focused = value; if (!value) releasePanel() }
""" +part("PcKeyboard","    @Synchronized fun panelKey(","    fun capture(")+"}\n"
    pad=prefix+"import kotlin.math.*\n"+part("PcGamepad","internal class PcGamepad(","        fun eligible(")+"""
        // Windows already reports Limelight button flags.
        private fun flag(code: Int) = if (code in 1..0x8000 && code.countOneBits()==1) code else 0
""" +part("PcGamepad","        private fun stick(","    fun capture(event: KeyEvent)")+"}\n"
    pad=edit(pad,part("PcGamepad","        if (bit == 0)","        // Android may report"),"        if (bit == 0) return false\n")
    conn = prefix+part("PcConnection","import org.json.JSONArray","import java.util.concurrent.atomic.AtomicInteger")+"""
import java.util.concurrent.atomic.AtomicInteger
internal class PcConnection(private val storage: WindowsRemote) {
""" +part("PcConnection","    val gamepad =","    private val main =")+part("PcConnection",
        "    private val generation =","    private var browser:")+part("PcConnection",
        "    @Volatile private var current:","    private fun load(app:")+"""
    private fun load() {
        if (loaded) return
        pairs = JSONObject(storage.pairs)
        loaded = true
    }
    private fun save(id: String, record: JSONObject?) {
""" +part("PcConnection","        val updated =","    @Suppress(\"DEPRECATION\")")+"""
    fun discovered(epoch: Int, ip: String, port: Int, name: String) {
        if (epoch==generation.get()) card(ip,port,name,false)
    }
""" +part("PcConnection","    @Synchronized fun focus(",None)
    conn=edit(conn,'PcKeys.save(app, if (updated.length() == 0) "" else updated.toString())',
              'storage.save(updated.toString(),generation.get())')
    conn=edit(conn,"android.os.SystemClock.uptimeMillis()","System.nanoTime()/1000000L")
    conn=edit(conn,"        val app = context() ?: return -1\n","")
    conn=edit(conn,"val trace = PcTrail.shared.begin(app.noBackupFilesDir, epoch, operation)",
              "val trace: PcTrail.Attempt? = null")
    conn=edit(conn,"load(app,trace)","load()")
    conn=conn.replace("save(app, id,","save(id,").replace("save(app,id,","save(id,")
    conn=conn.replace("PcNative.attach(null); ","").replace("            PcNative.attach(null)\n","")
    # The headset keeps its Wi-Fi awake while it streams. Windows sees to its own.
    conn=edit(conn,"        radio.release()\n","")
    conn=edit(conn,'                trace?.note("wifi_lock ${radio.hold()}")\n',"")
    conn=re.sub(r'^ +(?:Log\.[iw]\(|main\.post \{|trace\?\.checkpoint\().*\n','',conn,flags=re.M)
    conn=edit(conn,"private fun save(id: String, record: JSONObject?)","private fun save(epoch: Int, id: String, record: JSONObject?)")
    conn=conn.replace("save(id,","save(epoch,id,").replace("storage.save(updated.toString(),generation.get())","storage.save(updated.toString(),epoch)")
    if any("android." in s or "app.noBackup" in s for s in (host,keyboard,pad,conn)):
        raise ValueError("Unexpected Android dependencies")
    return dict(PcHost=host,PcKeyboard=keyboard,PcGamepad=pad,PcConnection=conn)

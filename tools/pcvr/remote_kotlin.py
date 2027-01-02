"""Reuse the Android player-plugin connection state machine in the Windows service."""
import re

NAMES = ("PcHost","PcKeyboard","PcGamepad","PcVrPad","PcRow","PcConnection")


CONTROLLERS = """    /** One sample of both VR controllers, with the button flags of Limelight.h. */
    @Synchronized fun controllers(epoch: Int, buttons: Int, lx: Int, ly: Int, rx: Int, ry: Int, left: Int, right: Int) {
        if (!playing || generation.get() != epoch) return
        vrPad.sticks(buttons,lx,ly,rx,ry)
        vrPad.triggers(left,right)
    }

    /** Heavy motor << 8 | light motor. */
    @Synchronized fun shake(epoch: Int): Int =
        if (playing && generation.get() == epoch && vrPad.active()) PcNative.rumble() else 0

"""


ROW = """    private val timer = java.util.concurrent.Executors.newSingleThreadScheduledExecutor { Thread(it,"PC-row").apply { isDaemon = true } }
    private val row = PcRow({ System.nanoTime()/1000000L }, { ms, act -> timer.schedule(act,ms,java.util.concurrent.TimeUnit.MILLISECONDS) }) { keys, _, _ ->
        vrPad.rowKeys(keys)
    }
"""


def edit(src,old,new):
    if src.count(old)!=1:
        raise ValueError("Review remote client boundary "+old)
    return src.replace(old,new)


def without_console(conn):
    """Take the headset's PS5 streaming out of the shared PC connection: the Windows player has none.
    Cut between the PC's own lines, so changes inside the console's part need no change here."""
    def cut(src,start,end):
        if src.count(start)!=1 or end not in src[src.index(start):]:
            raise ValueError("Review PS5 boundary "+start.strip())
        i=src.index(start)
        return src[:i]+src[src.index(end,i):]
    conn=edit(conn,"    @Volatile private var ps5 = false\n","")
    conn=cut(conn,"            if (ps5 && playing) {","            gamepad.reset()")
    # The sensors, touchpad and light of a PS5 controller.
    conn=conn.replace("    val ps5Pad = Ps5Pad()\n","") # assemble() leaves it out with the lines around it
    conn=cut(conn,"            if (ps5) Ps5Native.pad()","        }\n        result.toString()")
    conn=edit(conn,"        ps5Pad.follow(null)\n        row.clear()","        row.clear()")
    # Both devices' VR controllers arrive in there. The computer's part is short enough to be written out.
    conn=cut(conn,"    /** Buttons are the console's","    @Synchronized fun input(")
    conn=edit(conn,"    @Synchronized fun input(",CONTROLLERS+"    @Synchronized fun input(")
    conn=cut(conn,"        if (ps5 && type != 8) {","        // Guard the transport too")
    conn=cut(conn,"    private fun console(","    private fun halt(")
    conn=edit(conn,"if (ps5) Ps5Native.stop() else PcNative.stop()","PcNative.stop()")
    conn=edit(conn,"        ps5 = false\n","")
    ask='                if (operation.startsWith("ps5_")) {'
    if conn.count(ask)!=2:
        raise ValueError("Review PS5 commands")
    for end in ("                load(app,trace)","                val problem ="):
        i=conn.index(ask)
        conn=conn[:i]+conn[conn.index(end,i):]
    # Which of the consoles are on, and the one just woken.
    conn=cut(conn,"    /** [console] tells which addresses","    private fun put(")
    conn=edit(conn,", power: Ps5Wake.Power? = null, console: Int = -1","")
    conn=cut(conn,"                .apply {\n                    if (power","        }\n    }\n")
    conn=cut(conn,'            if (operation == "stop" && params.optBoolean("rest")',"            halt()")
    # The keys under the picture. Windows has no main looper to time them with.
    conn=cut(conn,"    private val row = PcRow(","    val keyboard =")
    conn=edit(conn,"    val keyboard =",ROW+"    val keyboard =")
    conn=cut(conn,"    private var wokenIp","    private var closed")
    if "ps5" in conn.lower() or "console(" in conn:
        raise ValueError("Review PS5 streaming in the PC connection: "+next((l.strip() for l in conn.splitlines() if "ps5" in l.lower()),"console("))
    return conn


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
    # No gamepad of the computer is taken, so there is none to shake either.
    pad=edit(pad,"= PadMotors.Companion::of,","= { null },")
    pad+="\n"+part("PadMotors","/** The motors of","    companion object {")+"}\n"
    vr=prefix+part("PcVrPad","/** Both VR controllers",None)
    row=prefix+part("PcRow","/**\n * The keys in the row",None)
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
    conn=without_console(conn)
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
    parts=dict(PcHost=host,PcKeyboard=keyboard,PcGamepad=pad,PcVrPad=vr,PcRow=row,PcConnection=conn)
    for name,text in parts.items():
        for line in text.splitlines():
            if "android." in line or "app.noBackup" in line:
                raise ValueError("Unexpected Android dependencies in "+name+": "+line.strip())
    return parts

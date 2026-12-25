extends RefCounted
## The way out that other programs of this user take, for a download that did not get through by itself: the
## player's own playback proxy, else the one set in Windows. A proxy that is set but not running is passed over.
## On a worker.
const KEEP_MS := 60000
static var known := {} # by host: [address or "", when]
static var gate := Mutex.new()

static func of(host: String) -> String:
	gate.lock()
	var last: Array = known.get(host,[])
	gate.unlock()
	if not last.is_empty() and Time.get_ticks_msec()-int(last[1])<KEEP_MS: return last[0]
	var found := ""
	for route: String in [preload("res://pcvr/services.gd").route("https://"+host+"/"),str(ClassDB.class_call_static("PcvrStorage","system_proxy",host))]:
		var port := int(route.get_slice(":",route.get_slice_count(":")-1))
		if found.is_empty() and port>0 and preload("res://pcvr/sources.gd").knock(route.left(route.rfind(":")),700,port): found = "http://"+route
	gate.lock()
	known[host] = [found,Time.get_ticks_msec()]
	gate.unlock()
	return found

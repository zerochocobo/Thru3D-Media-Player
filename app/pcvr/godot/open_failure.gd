extends RefCounted
## Why a film did not open, as the report the shared error texts take.
const PlaybackErrors := preload("res://scripts/playback_errors.gd")
const Log := preload("res://scripts/diagnostic_log.gd")
# WinHTTP's own numbers.
const TIMEOUT := 12002
const FAULTS := {12002:"network_timeout",12005:"invalid_response",12007:"host_not_found",12029:"connection_failed",12030:"stream_interrupted",
	12152:"invalid_response",12156:"redirect_failed"}
const DENIED := 5 # Windows: this account may not read the file
const TLS := [12037,12038,12044,12045,12057,12157,12169,12170,12175,12179]

static func source_of(uri: String) -> String:
	return {"smb":"smb","cloud":"cloud","dlna":"dlna","pcvr-cast":"dlna","medialib":"server","webvideo":"web","pcvr-room":"web"}.get(
		uri.get_slice("://",0),"file")

## What 115 calls a sign-in it no longer accepts (CloudDiagnostics.signInCodes).
const SIGN_IN := ["99","911","990001","40101032"]
const REFUSED := "cloud_refused:"

# Mp4BoxCheck.kt and DiscVolumeCheck.kt: what a file holds, whatever its name.
const BOXES := ["ftyp","moov","mdat","free","skip","wide","uuid","moof","mfra","sidx","styp","meta","pnot","udta","pdin","ssix","prft","emsg"]
const HEADS := {"1a45dfa3":"ebml","000001ba":"mpeg_ps","52494646":"riff","3026b275":"asf","464c56":"flv",
	"52617221":"rar","504b0304":"zip","377abcaf":"7z","1f8b":"gzip"}
const ARCHIVES := ["rar","zip","7z","gzip"]
const FILMS := ["mp4_box","ebml","mpeg_ts","m2ts","mpeg_ps","riff","asf","flv"]
const DISC_MARKS := ["CD001","BEA01","NSR02","NSR03","TEA01","BOOT2","CDW02"]
const HEAD := 4096
const DISC_AT := 32768 # where a disc image has its first words
const SECTOR := 2048

## source: file, smb, cloud, dlna, server or web.
static func report(facts: Dictionary, source: String) -> Dictionary:
	var kind := str(facts.get("kind",""))
	var out := {"reason":_reason(facts,source),"stage":"parsing" if kind in ["format","tracks"] else "decoding" if kind=="codec" else "opening"}
	if int(facts.get("status",0))>=400: out.http_status = int(facts.status)
	if out.reason=="cloud_refused": out.cloud = {"provider_code":str(facts.refusal).trim_prefix(REFUSED),"provider_message":words(str(facts.get("saying","")))}
	return out

static func _reason(facts: Dictionary, source: String) -> String:
	if not str(facts.get("reason","")).is_empty(): return str(facts.reason)
	var unread: bool = facts.get("insv","")=="other_unreadable"
	if unread and source=="file": return "insv_one_lens"
	if not str(facts.get("insv","")).is_empty() and not unread:
		if facts.get("dji",false): return "osv_decoder" if facts.insv=="second_decoder" else "osv_unsupported"
		return {"one_lens":"insv_one_lens","second_decoder":"insv_decoder"}.get(facts.insv,"insv_unsupported")
	var cloud := source=="cloud"
	var status := int(facts.get("status",0))
	if status>=400:
		var refusal := str(facts.get("refusal",""))
		if refusal=="cdn_connections_limited": return "connections_limited"
		if cloud and refusal=="cloud_no_address": return refusal
		if cloud and refusal.begins_with(REFUSED): return "login_required" if refusal.trim_prefix(REFUSED) in SIGN_IN else "cloud_refused"
		if cloud and status in [429,509] or refusal=="cdn_rate_limited": return "download_limited"
		if status==503: return "http_error" if cloud else "server_busy"
		return {401:"access_denied",403:"access_denied",404:"not_found",410:"link_expired",416:"invalid_range",429:"server_rate_limited",
			502:"http_error" if cloud else "server_busy",504:"http_error" if cloud else "server_busy"}.get(status,"http_error")
	if facts.get("cut",false) and source in ["dlna","server"]: return "source_cut"
	var fault := int(facts.get("fault",0))
	if fault==-1: return "not_media"
	if fault in TLS: return "tls_failed"
	var timed_out := "cloud_timeout" if cloud else "server_timeout" if source in ["server","dlna"] else "network_timeout"
	if fault==TIMEOUT: return timed_out
	if FAULTS.has(fault): return FAULTS[fault]
	if facts.get("kind","") in ["format","tracks"] and (facts.get("blank",false) or facts.get("archive",false)):
		return "media_blank" if facts.get("blank",false) else "archive_file"
	match str(facts.get("kind","")):
		"timeout": return timed_out
		"file":
			if int(facts.get("error",0)) in [ERR_FILE_NOT_FOUND,ERR_FILE_BAD_PATH]: return "not_found"
			return "smb_file_denied" if source=="smb" and int(facts.get("code",0))==DENIED else "access_denied"
		"format": return "media_incomplete" if facts.get("incomplete",false) else "unknown_format"
		"tracks": return "nothing_to_play"
		"codec": return "decoder_failed"
		"read": return "stream_interrupted"
	return ""

static func message(told: Dictionary) -> String:
	if told.get("reason")=="network_disc": return "DVD unavailable"
	if told.get("reason")=="insv_decoder": return "This PC could not decode both lenses of this Insta360 video. Play the .lrv file with the same date and time instead."
	if told.get("reason")=="osv_decoder": return "This PC could not decode both lenses of this DJI video at once. Export it as a 360 video in the DJI Mimo app instead."
	return PlaybackErrors.MESSAGES.get(told.get("reason"),PlaybackErrors.message(told))

## A disc image read over the network, which holds no Blu-ray the reader could open.
static func unread_disc(facts: Dictionary, views: int) -> bool:
	return views in [4,6] and facts.get("kind")=="format" and int(facts.get("status",0))<400 and not int(facts.get("fault",0))

static func record(told: Dictionary, facts: Dictionary, source: String) -> void:
	Log.record("pcvr_open_failed",{"reason":told.reason,"stage":told.stage,"source_type":source,"status":int(facts.get("status",0)),
		"error":int(facts.get("error",0)),"fault":int(facts.get("fault",0)),"codec":str(facts.get("codec","")),
		"width":int(facts.get("width",0)),"height":int(facts.get("height",0)),"refusal":str(facts.get("refusal","")).left(48),
		"said":words(str(facts.get("saying","")))})

## A drive's own sentence as the cloud core passes it on: only short plain text (CloudStreamSource.providerMessage).
static func words(encoded: String) -> String:
	var text := encoded.uri_decode()
	if text.length()>80: return ""
	for at in text.length():
		var code := text.unicode_at(at)
		if code<32 or (code>126 and code<160) or text[at] in "/\\<>{}@": return ""
	return text

static func head_kind(b: PackedByteArray) -> String:
	if b.count(0)==b.size(): return "zero"
	if b.size()>=16 and b.count(255)==b.size(): return "ff"
	if b.size()>=8 and BOXES.any(func(n): return b.slice(4,8)==n.to_ascii_buffer()): return "mp4_box"
	if b.size()>376 and b[0]==0x47 and b[188]==0x47 and b[376]==0x47: return "mpeg_ts"
	if b.size()>196 and b[4]==0x47 and b[196]==0x47: return "m2ts"
	var hex := b.slice(0,4).hex_encode()
	for start in HEADS:
		if hex.begins_with(start): return HEADS[start]
	return "other"

## (offset, count) -> bytes of a file or a PcvrSource; fewer at its end, none when they cannot be read.
static func pieces(of: Object) -> Callable:
	return func(at: int,count: int) -> PackedByteArray:
		var size: int = of.get_length() if of is FileAccess else of.size() if of else 0
		if at>=size: return PackedByteArray()
		count = mini(count,size-at)
		if not of is FileAccess: return of.read(at,count)
		of.seek(at)
		return of.get_buffer(count)

## On a worker, after no one knew the format: an archive under a film's name, or a copy that kept the size and not
## the data. The latter begins with nothing but zeros, on some drives FF. So does a disc image, for its first 32 KB.
static func look(facts: Dictionary, read: Callable) -> void:
	var first: PackedByteArray = read.call(0,HEAD)
	if first.is_empty(): return
	var kind := head_kind(first)
	facts.archive = kind in ARCHIVES
	if kind not in ["zero","ff"] or first.size()<HEAD: return
	var later: PackedByteArray = read.call(DISC_AT,HEAD)
	facts.blank = not later.is_empty() and later.count(first[0])==later.size()

## On a worker, after no disc was found in a file named .iso: "film", why it is none, or nothing when it could
## not be read or does have a disc's marks.
static func disc_contents(read: Callable) -> String:
	var first: PackedByteArray = read.call(0,SECTOR)
	var volume: PackedByteArray = read.call(DISC_AT,5*SECTOR)
	if first.size()!=SECTOR or volume.size()!=5*SECTOR: return ""
	for at in range(1,volume.size(),SECTOR):
		if DISC_MARKS.any(func(mark): return volume.slice(at,at+5)==mark.to_ascii_buffer()): return ""
	if head_kind(first) in FILMS: return "film"
	return "media_blank" if first.count(0)==SECTOR and volume.count(0)==volume.size() else "not_a_disc"

## On a worker. An MP4 whose boxes run past its end, or that holds no index, was not copied to the end.
static func incomplete(path: String) -> bool:
	if path.get_extension().to_lower() not in ["mp4","m4v","mov"]: return false
	var file := FileAccess.open(path,FileAccess.READ)
	if not file: return false
	file.big_endian = true
	var at := 0
	var index := false
	for _box in 64:
		if at+8>file.get_length(): break
		file.seek(at)
		var size := file.get_32()
		var type := file.get_buffer(4).get_string_from_ascii()
		if at==0 and type!="ftyp": return false
		if size==1: size = file.get_64()
		elif size==0: size = file.get_length()-at
		if type=="moov": index = true
		if size<8 or at+size>file.get_length(): return size>=8
		at += size
	return not index

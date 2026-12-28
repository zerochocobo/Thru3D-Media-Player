extends RefCounted
## Why a film did not open, as the report the shared error texts take.
const PlaybackErrors := preload("res://scripts/playback_errors.gd")
const Log := preload("res://scripts/diagnostic_log.gd")
# WinHTTP's own numbers.
const TIMEOUT := 12002
const FAULTS := {12002:"network_timeout",12005:"invalid_response",12007:"host_not_found",12029:"connection_failed",12030:"stream_interrupted",
	12152:"invalid_response",12156:"redirect_failed"}
const TLS := [12037,12038,12044,12045,12057,12157,12169,12170,12175,12179]

static func source_of(uri: String) -> String:
	return {"smb":"smb","cloud":"cloud","dlna":"dlna","pcvr-cast":"dlna","medialib":"server","webvideo":"web","pcvr-room":"web"}.get(
		uri.get_slice("://",0),"file")

## What 115 calls a sign-in it no longer accepts (CloudDiagnostics.signInCodes).
const SIGN_IN := ["99","911","990001","40101032"]
const REFUSED := "cloud_refused:"

## source: file, smb, cloud, dlna, server or web.
static func report(facts: Dictionary, source: String) -> Dictionary:
	var kind := str(facts.get("kind",""))
	var out := {"reason":_reason(facts,source),"stage":"parsing" if kind in ["format","tracks"] else "decoding" if kind=="codec" else "opening"}
	if int(facts.get("status",0))>=400: out.http_status = int(facts.status)
	if out.reason=="cloud_refused": out.cloud = {"provider_code":str(facts.refusal).trim_prefix(REFUSED)}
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
		return {401:"access_denied",403:"access_denied",404:"not_found",410:"link_expired",416:"invalid_range",429:"server_busy",
			502:"http_error" if cloud else "server_busy",504:"http_error" if cloud else "server_busy"}.get(status,"http_error")
	var fault := int(facts.get("fault",0))
	if fault==-1: return "not_media"
	if fault in TLS: return "tls_failed"
	var timed_out := "cloud_timeout" if cloud else "server_timeout" if source in ["server","dlna"] else "network_timeout"
	if fault==TIMEOUT: return timed_out
	if FAULTS.has(fault): return FAULTS[fault]
	match str(facts.get("kind","")):
		"timeout": return timed_out
		"file": return "not_found" if int(facts.get("error",0)) in [ERR_FILE_NOT_FOUND,ERR_FILE_BAD_PATH] else "access_denied"
		"format": return "media_blank" if facts.get("blank",false) else "media_incomplete" if facts.get("incomplete",false) else "unknown_format"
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
		"width":int(facts.get("width",0)),"height":int(facts.get("height",0))})

## On a worker. A copy that kept the size and not the data begins with nothing but zeros. So does a disc image,
## which has its first words at 32 KB.
static func blank(path: String) -> bool:
	var file := FileAccess.open(path,FileAccess.READ)
	if not file or file.get_length()<=32768: return false
	for at in [0,32768]:
		file.seek(at)
		var bytes := file.get_buffer(4096)
		if bytes.is_empty() or bytes.count(0)!=bytes.size(): return false
	return true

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

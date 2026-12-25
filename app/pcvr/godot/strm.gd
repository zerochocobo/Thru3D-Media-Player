extends RefCounted
## A .strm holds the address of one film as a line of text (StrmFile.kt). What it says is read when the film is
## opened. Unlike a headset, this PC can open a path with a drive letter.
const MediaUri := preload("res://scripts/media_uri.gd")
const MOST := 65536
const DEPTH := 4

static func named(address: String) -> bool:
	var leaf := address.get_slice("?",0).get_slice("#",0) if address.begins_with("http") else address
	return leaf.get_extension().to_lower()=="strm" # the dot is never encoded

static func place(uri: String) -> String:
	var path := MediaUri.decode_path(uri.trim_prefix("file://")).replace("\\","/")
	return path.substr(1) if path.begins_with("/") and path.substr(2,1)==":" else path

static func local(path: String) -> String: return "file://"+path.uri_encode()

static func parse(bytes: PackedByteArray) -> Dictionary:
	if bytes.size()>MOST: return {"reason":"STRM_TOO_LARGE"}
	var text := ""
	if bytes.size()>1 and (bytes[0]==0xff and bytes[1]==0xfe or bytes[0]==0xfe and bytes[1]==0xff): text = bytes.get_string_from_utf16()
	else:
		text = bytes.get_string_from_utf8()
		if text.is_empty() and not bytes.is_empty(): return {"reason":"STRM_INVALID_TEXT"}
	text = text.trim_prefix("\ufeff")
	for ch in text: if ch.unicode_at(0)<32 and ch not in "\r\n\t": return {"reason":"STRM_INVALID_TEXT"}
	var lines := Array(text.replace("\r","\n").split("\n")).map(func(l): return l.strip_edges()).filter(func(l): return not l.is_empty() and not l.begins_with("#"))
	if lines.size()!=1: return {"reason":"STRM_EMPTY" if lines.is_empty() else "STRM_MULTIPLE_TARGETS"}
	return {"reason":"STRM_UNSUPPORTED_ADDRESS"} if lines[0].contains("|") else {"line":lines[0]}

## An address as it is asked for: the sign-in written into it goes along as a header, and only to that host.
static func signed(uri: String) -> Dictionary:
	var scheme := uri.get_slice("://",0)
	var host := uri.trim_prefix(scheme+"://").get_slice("/",0).get_slice("?",0).get_slice("#",0)
	var rest := uri.substr((scheme+"://"+host).length())
	var headers := ""
	if host.contains("@"):
		var who := MediaUri.decode_path(host.substr(0,host.rfind("@")))
		host = host.substr(host.rfind("@")+1)
		if not who.contains(":"): who += ":"
		headers = "Authorization: Basic "+Marshalls.utf8_to_base64(who)+"\r\n"
	var plain := ""
	for ch in rest: plain += ch if ch.unicode_at(0)<128 and ch!=" " else ch.uri_encode()
	return {"url":scheme+"://"+host+plain,"headers":headers}

static func _joined(folder: String,path: String,least: int) -> String:
	var parts := Array(folder.split("/",false))
	for part in path.split("/"):
		if part in ["","."]: continue
		if part!="..": parts.append(part)
		elif parts.size()<=least: return ""
		else: parts.pop_back()
	return "/".join(parts)

## Where the line of the shortcut at [origin] leads: {"uri"} or {"reason"}. [saved]: the accounts, by id.
static func target(origin: String,line: String,saved: Dictionary) -> Dictionary:
	var wrong := {"reason":"STRM_INVALID_ADDRESS"}
	if line.substr(1,2) in [":/",":\\"]: return {"uri":local(line.replace("\\","/"))}
	if line.begins_with("\\\\"): return _share(line.replace("\\","/").trim_prefix("//"),origin,saved)
	var scheme := line.get_slice(":",0).to_lower() if line.contains(":") and not line.get_slice(":",0).contains("/") else ""
	if not scheme.is_empty():
		var rest := line.substr(scheme.length()+1)
		if not rest.begins_with("//"): return {"reason":"STRM_UNSUPPORTED_ADDRESS"}
		var host := rest.trim_prefix("//").get_slice("/",0).get_slice("?",0)
		match scheme:
			"http","https": return {"uri":scheme+":"+rest.replace(" ","%20")} if not host.is_empty() else wrong
			"smb": return _share(MediaUri.decode_path(rest.trim_prefix("//")),origin,saved) if not host.contains("@") else wrong
			"file":
				var path := place(line)
				return {"uri":local(path)} if path.substr(1,2)==":/" else wrong
			"cloud":
				if not saved.get(host,{}).get("kind")=="cloud": return {"reason":"STRM_TARGET_UNAVAILABLE"}
				return {"uri":"cloud:"+rest}
		return {"reason":"STRM_UNSUPPORTED_ADDRESS"}
	line = line.replace("\\","/")
	var from := origin.get_slice("://",0)
	match from:
		"http","https":
			var base := origin.get_slice("?",0).get_slice("#",0)
			var root := base.get_slice("/",0)+"//"+base.get_slice("/",2)
			if line.begins_with("//"): return {"uri":from+":"+line}
			var asked := line.get_slice("?",0)
			var tail := line.substr(asked.length())
			var there := _joined("" if line.begins_with("/") else base.trim_prefix(root).get_base_dir(),asked,0)
			return {"uri":(root+"/"+there+tail).replace(" ","%20")} if not there.is_empty() else wrong
		"file":
			var path := place(origin)
			if path.begins_with("//"):
				# A share opened from the desktop: its own top folder is the end of the way up.
				var share := "//"+"/".join(path.split("/",false).slice(0,2))
				var within := _joined("" if line.begins_with("/") else path.trim_prefix(share).get_base_dir(),line,0)
				return {"uri":local(share+"/"+within)} if not within.is_empty() else wrong
			var there := _joined(path.get_slice("/",0) if line.begins_with("/") else path.get_base_dir(),line,1)
			return {"uri":local(there)} if not there.is_empty() else wrong
		"cloud","smb":
			# A leading slash is the account's own top folder; nothing leads out of it.
			var id := origin.get_slice("/",2)
			var own := origin.trim_prefix(from+"://"+id+"/")
			if from=="cloud": own = MediaUri.decode_path(own)
			var there := _joined("" if line.begins_with("/") else own.get_base_dir() if own.contains("/") else "",line,0)
			if there.is_empty(): return wrong
			return {"uri":from+"://"+id+"/"+(there if from=="smb" else "/".join(Array(there.split("/")).map(func(p): return p.uri_encode())))}
	return {"reason":"STRM_RELATIVE_PATH_UNAVAILABLE"}

## An address of a share only through a connection the viewer has set up: Windows would offer its own sign-in to any host.
static func _share(address: String,origin: String,saved: Dictionary) -> Dictionary:
	var host := address.get_slice("/",0)
	var path := address.trim_prefix(host).trim_prefix("/")
	if host.is_empty() or path.is_empty() or ".." in path.split("/"): return {"reason":"STRM_INVALID_ADDRESS"}
	if saved.get(host,{}).get("kind")=="smb": return {"uri":"smb://"+host+"/"+path}
	var best := []
	var length := -1
	for id: String in saved:
		var account: Dictionary = saved[id]
		if account.get("kind")!="smb" or str(account.host).get_slice("/",0).to_lower()!=host.to_lower(): continue
		var prefix := str(account.host).trim_prefix(str(account.host).get_slice("/",0)).trim_prefix("/")
		if not prefix.is_empty() and not path.to_lower().begins_with(prefix.to_lower()+"/"): continue
		if prefix.length()>length:
			best = []
			length = prefix.length()
		if prefix.length()==length: best.append(id)
	if best.size()>1 and origin.get_slice("/",2) in best: best = [origin.get_slice("/",2)]
	if best.size()!=1: return {"reason":"STRM_SMB_CONNECTION_REQUIRED"}
	return {"uri":"smb://"+best[0]+"/"+path.substr(length).trim_prefix("/")}

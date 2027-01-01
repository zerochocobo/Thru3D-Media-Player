extends RefCounted
## Shared picker policy; native MPV still verifies the loaded file's actual codec.
const TEXTS := ["srt", "ass", "ssa", "vtt", "smi", "sami", "sub", "ttml", "sbv"]
## Pictures, not text: large, and drawn over flat video only. An IDX stands for itself and its SUB.
const PICTURES := ["sup", "idx"]
const MediaUri := preload("res://scripts/media_uri.gd")

static func supported(filename: String) -> bool:
	return filename.length() > 0 and filename.length() <= 1024 and not filename.begins_with(".") and not filename.contains("/") and not filename.contains("\\") and (filename.get_extension().to_lower() in TEXTS or picture(filename))

static func picture(filename: String) -> bool: return filename.get_extension().to_lower() in PICTURES

static func filename(uri: String) -> String:
	var path := MediaUri.decode_path(uri.get_slice("?", 0).get_slice("#", 0))
	if path.begins_with("content://") and path.contains("/document/"):
		path = path.get_slice("/document/", 1)
		path = path.substr(path.find(":") + 1)
	return path.get_file()

static func stored(uri: Variant) -> bool:
	if not uri is String or not uri.begins_with("substore://local/"): return false
	var name: String = uri.trim_prefix("substore://local/")
	return name.length() == 68 and name.substr(64) in [".srt", ".ass", ".ssa", ".vtt"] \
		and name.left(64).is_valid_hex_number(false) and name == name.to_lower()

static func playable(uri: Variant) -> bool:
	return stored(uri) or valid_uri(uri)

static func valid_uri(uri: Variant) -> bool:
	if not uri is String or uri.length() > 4096 or not uri.contains("://") or uri.contains("?") or uri.contains("#"): return false
	var scheme: String = uri.get_slice("://", 0)
	if scheme not in ["file", "smb", "cloud", "usb", "content"]: return false
	var rest: String = uri.get_slice("://", 1)
	if not rest.contains("/"): return false
	var authority: String = rest.get_slice("/", 0)
	if scheme == "file":
		if not authority.is_empty(): return false
	elif authority.is_empty() or authority.contains("@") or authority.contains(":"): return false
	if scheme == "content" and authority != "com.android.externalstorage.documents": return false
	var decoded := MediaUri.decode_path(rest)
	if decoded.is_empty(): return false
	if decoded.contains("\\"): return false
	for index in decoded.length():
		if decoded.unicode_at(index) < 32: return false
	for part in decoded.split("/"):
		if part in [".", ".."]: return false
	return supported(filename(uri))

extends RefCounted
## Why the native player refused an open before it began (MpvVideoBridge.open returned -1), worked out here
## from the address. an address with no scheme was shown as "Player resources are still closing".

## The kinds MpvInputUri accepts; a webvideo address must also be a capture token.
const SCHEMES := ["content", "file", "usb", "smb", "cloud", "medialib", "dlna", "http", "https", "externalvideo",
	"airplayvideo", "webvideo"]
const CLOSING := "Player resources are still closing"
const UNKNOWN_ADDRESS := "Cannot open media. Check the address and access permissions."

## "" when the address is of a kind the player opens; otherwise what it looks like, never the address.
static func address_problem(uri: String) -> String:
	if uri.is_empty(): return "empty"
	if uri.begins_with("/"): return "absolute_path"
	var cut := uri.find(":")
	if cut <= 0: return "no_scheme"
	var scheme := uri.left(cut)
	if scheme in SCHEMES: return "" if scheme != "webvideo" or uri.begins_with("webvideo://capture/") else "webvideo"
	# "C:..." or "Title: part 2" are not addresses at all.
	return "unknown_scheme" if uri.substr(cut, 3) == "://" else "no_scheme"

static func message(uri: String) -> String:
	return CLOSING if address_problem(uri).is_empty() else UNKNOWN_ADDRESS

## For the diagnostic log: the kind of problem, its length and whether it holds a space, nothing readable.
static func record(uri: String, details: Dictionary = {}) -> Dictionary:
	var fields := {"problem": address_problem(uri), "length": mini(uri.length(), 4096), "spaces": " " in uri}
	fields.merge(details)
	return fields

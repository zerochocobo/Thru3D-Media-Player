extends RefCounted
## Where a PS5 can be reached: an IPv4 or IPv6 address, or a domain name. The plugin has the same rules in
## Ps5Address.kt and takes an address as it is written here.
const MOST := 253
const LETTERS := "abcdefghijklmnopqrstuvwxyz"
const DIGITS := "0123456789"

## The one way an address is written down, empty when it is none: an IPv6 address can be typed in many.
static func tidy(text: String) -> String:
	var it := text.strip_edges().to_lower().trim_prefix("[").trim_suffix("]")
	if ":" in it:
		var groups := _groups(it)
		return _written(groups) if _usable(groups) else ""
	return it if _v4(it) or _named(it) else ""

## 0 it is none, 1 at home, 2 in a VPN such as Tailscale or a private IPv6 network, 3 on the internet,
## where the router has to let the stream in.
static func place(text: String) -> int:
	var it := tidy(text)
	if it.is_empty(): return 0
	if ":" in it: return 2 if it.get_slice(":",0).hex_to_int() & 0xfe00 == 0xfc00 else 3
	if not _v4(it): return 3
	var a := int(it.get_slice(".",0))
	var b := int(it.get_slice(".",1))
	if a == 10 or a == 172 and b in range(16,32) or a == 192 and b == 168: return 1
	return 2 if a == 100 and b in range(64,128) else 3

## Whether it takes more than the keys of an IPv4 address to type.
static func spelled(text: String) -> bool: return not _only(text,DIGITS+".")

## For a place that is not wide enough for all of it. The end tells two addresses apart as often as the start.
static func short(text: String, most := 24) -> String:
	return text if text.length() <= most else text.left(most/2)+"…"+text.right(most/2-1)

static func _only(text: String, allowed: String) -> bool: return text.lstrip(allowed).is_empty()

static func _v4(text: String) -> bool:
	var parts := text.split(".")
	if parts.size() != 4: return false
	for part in parts:
		if str(int(part)) != part or int(part) not in range(256): return false
	var a := int(parts[0])
	return a in range(1,224) and a != 127 and not (a == 169 and int(parts[1]) == 254)

static func _named(text: String) -> bool:
	var labels := text.split(".")
	if labels.size() < 2 or text.length() > MOST: return false
	for label in labels:
		if label.length() not in range(1,64) or label.begins_with("-") or label.ends_with("-"): return false
		if not _only(label,LETTERS+DIGITS+"-"): return false
	var ending := labels[-1]
	return ending.length() > 1 and ending[0] in LETTERS

## The eight numbers of an IPv6 address, empty when it is none.
static func _groups(text: String) -> Array:
	var halves := text.split("::")
	if halves.size() > 2: return []
	var sides := [[],[]]
	for i in halves.size():
		if halves[i].is_empty(): continue
		for part in halves[i].split(":"):
			if part.length() not in range(1,5) or not _only(part,DIGITS+"abcdef"): return []
			sides[i].append(part.hex_to_int())
	var gap: int = 8-sides[0].size()-sides[1].size()
	if gap != 0 if halves.size() == 1 else gap < 1: return []
	var zeros := []
	zeros.resize(gap)
	zeros.fill(0)
	return sides[0]+zeros+sides[1]

## Not this headset (::1), nor one that only counts on a single network card (fe80) or for a group (ff).
static func _usable(groups: Array) -> bool:
	return groups.size() == 8 and groups[0] != 0 and groups[0] & 0xffc0 != 0xfe80 and groups[0] & 0xff00 != 0xff00

## Lower case, no leading zeros, the longest run of zeros left out.
static func _written(groups: Array) -> String:
	var from := -1
	var length := 1
	for i in 8:
		var n := 0
		while i+n < 8 and groups[i+n] == 0: n += 1
		if n > length:
			from = i
			length = n
	var text := func(part: Array) -> String: return ":".join(part.map(func(g): return "%x" % g))
	return text.call(groups) if from < 0 else text.call(groups.slice(0,from))+"::"+text.call(groups.slice(from+length))

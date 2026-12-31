extends RefCounted
## Stands in for the player's side of naming (CaptureName.kt), closely enough to show and press the page.
var asked: Array = []
var saved: Array = []

func original_capture_supported() -> bool: return true
func original_capture_names(json: String) -> String:
	var requests: Dictionary = JSON.parse_string(json); asked.append(requests)
	var result := {}
	for kind in ["screenshot", "recording"]:
		var request: Dictionary = requests[kind]
		var rule: Dictionary = request.get("name_rule", {})
		var at := time(request.start_us) + ("--" + time(request.end_us) if kind == "recording" else "")
		var said := {"name": str(request.source_name).get_basename(), "title": str(request.get("title", "")), "time": at, "date": "20261231", "clock": "153012",
			"kind": kind, "layout": "2D" if int(request.mode.geometry) == 0 else "180_LR", "text": str(rule.get("text", ""))}
		if said.title.is_empty(): said.title = said.name
		if kind == "screenshot": result.parts = said
		var parts: Array = rule.get("parts", [])
		if parts.is_empty(): parts = ["name", "time"]
		result[kind] = str(rule.get("gap", "_")).join(parts.map(func(part): return said[part])) + (".jpg" if kind == "screenshot" else ".mkv")
	return JSON.stringify(result)

func original_capture_request(json: String) -> int:
	saved.append(JSON.parse_string(json)); return saved.size()

static func time(us: float) -> String:
	var ms := int(us) / 1000
	return "%02d-%02d-%02d.%03d" % [ms / 3600000, ms / 60000 % 60, ms / 1000 % 60, ms % 1000]

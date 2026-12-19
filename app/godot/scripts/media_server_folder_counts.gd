extends RefCounted
## An Emby-compatible server may announce a folder size that is not what the folder lists. A folder that
## has been opened shows what it listed. Once two folders of a server differed, its other sizes are not shown.
const MISSES := 2
const LIMIT := 4000
var _listed := {}
var _missed := {}

func _key(server_id: String, node: Dictionary) -> String: return server_id + "/" + str(node.get("id", ""))

func note(server_id: String, folder: Dictionary, count: int) -> void:
	var key := _key(server_id, folder)
	var announced := int(folder.get("child_count", -1))
	# Only plain folders are held against the server: a series may count seasons it does not list.
	if not _listed.has(key) and folder.get("type", "") == "Folder" and announced >= 0 and announced != count:
		_missed[server_id] = int(_missed.get(server_id, 0)) + 1
	if _listed.size() >= LIMIT: _listed.clear()
	_listed[key] = count

## [node] with the size to show: the listed one, the server's, or none.
func shown(server_id: String, node: Dictionary) -> Dictionary:
	var key := _key(server_id, node)
	if _listed.has(key): return node.merged({"child_count": _listed[key]}, true)
	if node.get("type", "") == "Folder" and int(_missed.get(server_id, 0)) >= MISSES: return node.merged({"count_unsure": true}, true)
	return node

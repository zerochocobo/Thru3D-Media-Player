extends RefCounted

const Move := preload("res://scripts/library_move.gd")
const I18n := preload("res://scripts/i18n.gd")
const Bindings := preload("res://scripts/controller_bindings.gd")
var host: Node
var menu: Node
var current := {}
var history: Array[Dictionary] = []
var caption := ""
var until := 0
var blocked_until := 0

func connect_player(player: Node, library: Node) -> void:
	host = player
	menu = library
	menu.file_actions.mover.completed.connect(_completed)
	menu.file_deleted.connect(_forget)

func _forget(uri: String) -> void:
	history = history.filter(func(entry): return entry.trash.uri != uri and not preload("res://scripts/media_uri.gd").inside(entry.trash.uri, uri))

func _notice(text: String, undo_id: String = "") -> void:
	caption = I18n.t(text)
	if not undo_id.is_empty():
		var keys: Array = host.controller_bindings.bindings(undo_id)
		if not keys.is_empty(): caption += "  ·  " + I18n.t("Undo") + " " + Bindings.describe(keys.front())
	until = Time.get_ticks_msec() + 2400
	if host.playback_status_overlay: host.playback_status_overlay.refresh()

static func index_of(queue: Array, uri: String) -> int:
	return queue.find_custom(func(row): return row.get("uri", "") == uri)

static func neighbor(queue: Array, at: int) -> String:
	if at < 0 or queue.size() < 2: return ""
	return str(queue[at + 1 if at + 1 < queue.size() else at - 1].uri)

func shortcut(id: String) -> void:
	var pictures: bool = host.photo_active
	if id not in Bindings.FILE_CHORDS or id.ends_with("photo") != pictures: return
	if not is_instance_valid(menu) or not current.is_empty() or Time.get_ticks_msec() < blocked_until: return
	if not menu.file_actions.enabled:
		_notice("Enable file management in General")
		return
	if not menu.file_actions.modal.is_empty() or not menu.file_actions.idle() or not host._has_open_media(): return
	var view: Node = host.photo if pictures else host.video
	if pictures:
		if view.archive_mode or view.gallery.mode != 0 or view.loading or view.pending_index >= 0 or view._presentation_pending \
			or view._transition_active or view._texture == null or not view.error.is_empty(): return
	else:
		if view.cast_token > 0 or view.media.frame_counter <= 0 or view._waiting_first or view.disc.menu_session \
			or not view.captures.recording.is_empty() or not view._pending_revision.is_empty(): return
	var uri: String = view.local_uri
	var queue: Array = view.queue if pictures else host.video_queue
	var at := index_of(queue, uri)
	if at < 0 or (pictures and at != view.index):
		_notice("File deletion unavailable for this source")
		return
	var row: Dictionary = queue[at] if pictures else queue[at].get("metadata", {})
	if uri.get_base_dir().get_file().to_lower() == Move.BIN or view.source_location.has("online_source"):
		_notice("File deletion unavailable for this source")
		return
	var item: Dictionary = {}
	var undo := id.begins_with("undo_")
	if undo:
		var prior := history.find_custom(func(entry): return entry.pictures == pictures and entry.row.uri.get_base_dir() == uri.get_base_dir() and entry.row.get("move_scope", "") == row.get("move_scope", ""))
		if prior < 0:
			_notice("Nothing to restore in this folder")
			return
		item = history[prior]
		if index_of(queue, item.row.uri) >= 0:
			_notice("A file with that name already exists")
			return
	else:
		if row.get("uri") != uri or row.get("kind", "video") != ("image" if pictures else "video") or not Move.supported(row):
			_notice("File deletion unavailable for this source")
			return
		item = {"row":row.duplicate(true), "pictures":pictures, "index":at, "next":neighbor(queue, at),
			"position":0 if pictures else maxi(0, int(view.media.last_pair.get("pts_us", 0)) / 1000)}
	# Keep the folder's queue and navigation context. The ordinary delete hook closes the whole viewer.
	if not undo:
		if pictures: view.close_image(false)
		else:
			host._cancel_video_queue_wait()
			view.close_video()
	current = {"item":item, "undo":undo, "uri":view.local_uri, "token":view._serial if pictures else view.media.session_id}
	var from: Dictionary = item.trash if undo else item.row
	if not menu.file_actions.mover.start(from, "restore" if undo else "trash", "", str(item.row.title) if undo else ""):
		_completed(from, {"state":"error", "error":"Move failed. Check the folder"}, "restore" if undo else "trash")

func _restore_row(row: Dictionary) -> void:
	# Only amend snapshots that still contain a sibling of the recovered file.
	for entries in menu.file_entry_snapshots():
		if index_of(entries, row.uri) >= 0: continue
		var sibling: int = entries.find_custom(func(e): return str(e.get("uri", "")).get_base_dir() == row.uri.get_base_dir())
		if sibling >= 0: entries.insert(sibling, row.duplicate(true))

func _completed(row: Dictionary, result: Dictionary, op: String) -> void:
	var ok: bool = result.get("state") == "ready"
	var plan := current
	current = {}
	if ok:
		host.video_queue = host.video_queue.filter(func(entry): return entry.uri != row.uri)
		host._relocate_file_records(row.uri, result.new_uri, result.new_title, int(row.size))
		if op == "trash":
			host.video.recent_files.forget(result.new_uri)
			host.video.recent_files.save()
		else: _forget(row.uri)
	if plan.is_empty(): return
	var item: Dictionary = plan.item
	var pictures: bool = item.pictures
	var view: Node = host.photo if pictures else host.video
	var resume: bool = host.photo_active == pictures and view.local_uri == plan.uri and \
		(view._serial if pictures else view.media.session_id) == plan.token and not menu.visible
	var to_open := ""
	var position := 0
	blocked_until = Time.get_ticks_msec() + 300
	if ok and op == "trash":
		var trash: Dictionary = row.duplicate(true)
		trash.uri = result.new_uri
		trash.title = result.new_title
		trash.move_key = result.get("move_key", "")
		trash.modified = int(result.modified)
		item.trash = trash
		history.push_front(item)
		if history.size() > 128: history.pop_back()
		if pictures and resume:
			var at := index_of(view.queue, row.uri)
			if at >= 0: view.queue.remove_at(at)
		to_open = item.next
		_notice("Moved to Deleted files", "undo_trash_photo" if pictures else "undo_trash_video")
	elif ok:
		_restore_row(item.row)
		if resume:
			var restored: Dictionary = item.row if pictures else {"uri":item.row.uri, "title":item.row.title, "metadata":item.row}
			var q: Array = view.queue if pictures else host.video_queue
			if index_of(q, item.row.uri) < 0: q.insert(mini(item.index, q.size()), restored)
		to_open = item.row.uri
		position = item.position
		_notice("File restored")
	else:
		_notice(str(result.get("error", "Move failed. Check the folder")))
		if plan.undo: return
		if result.get("error") != "Move result unknown. Check both folders":
			to_open = item.row.uri
			position = item.position
	if not resume: return
	var queue: Array = view.queue if pictures else host.video_queue
	var index := index_of(queue, to_open)
	if index < 0:
		menu.show_playback_files(true)
		menu.set_compact(false)
		host._close_current_media(false)
		return
	var chosen: Dictionary = queue[index]
	if pictures:
		if plan.undo: view.close_image(false)
		view.select_image(index)
	elif position > 0:
		view.requested_play = true
		view.open_local(chosen.uri, chosen.title, position, true, false, "", chosen.get("metadata", {}))
	else: host._open_queued_video(chosen, false)
	if host.player_menu and host.player_menu.visible: host.player_menu.refresh()

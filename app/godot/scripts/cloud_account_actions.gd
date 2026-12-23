extends RefCounted
## Account operations are separate from cloud file browsing; no remote files are deleted.
const I18n := preload("res://scripts/i18n.gd")
const UiTheme := preload("res://scripts/ui_theme.gd")
const EDIT := 82
const REMOVE := 83
const BACK := 84
const HIDDEN_MODE := 9390
var menu: Node
var mode := ""
var removing := {}
var request_id := 0

func _init(owner: Node) -> void:
	menu = owner

# Account names are editable. Identify the sign-in method from the saved
# provider even when two accounts have exactly the same title.
func describe_login(row: Dictionary, provider: String) -> Dictionary:
	if provider in ["115_open", "115_client"]:
		row.login_provider = provider
		row.detail = I18n.t("Client login" if provider == "115_client" else "Authorization login")
	return row

func draw_login(row: Dictionary, button: Dictionary, grid: bool) -> void:
	var client: bool = row.login_provider == "115_client"
	var light := UiTheme.light()
	var ink := Color("08604b" if light else "97f3cf") if client else Color("174e85" if light else "a5d9ff")
	var fill := Color("cdf4e3" if light else "163e35") if client else Color("cfe9ff" if light else "183a59")
	var node: MeshInstance3D = button.node
	var caption: Label3D = menu._label(row.detail, Vector3.ZERO, 22, node)
	caption.font = menu.ui_bold_font()
	caption.render_priority = 15
	caption.modulate = ink
	var text_width := caption.font.get_string_size(row.detail, HORIZONTAL_ALIGNMENT_LEFT, -1, caption.font_size).x * caption.pixel_size
	var width := clampf(text_width + 0.045, 0.184, 0.28)
	if text_width > width - 0.03: caption.pixel_size *= (width - 0.03) / text_width
	var centre := Vector3(0.0, -0.018, 0.006)
	if not grid:
		var title: Label3D = node.get_child(0)
		centre = Vector3(button.rect.size.x * 0.5 - 0.028 - width * 0.5, 0, 0.006)
		title.position.y = 0
		var room := centre.x - width * 0.5 - 0.035 - title.position.x
		title.text = menu._fit_title(row.title, "", room, 20 if menu.compact else menu.TEXT_BODY)
		if title.text != row.title: menu._tips[button.target] = row.title
	var surface: MeshInstance3D = menu._quad(Vector2(width, 0.052), centre, fill, 14)
	surface.material_override.set_shader_parameter("corner_radius", 0.021)
	surface.material_override.set_shader_parameter("keep_opacity", true)
	node.add_child(surface)
	caption.position = centre + Vector3(0, 0, 0.001)

func reset() -> void:
	mode = ""
	removing = {}

func changed() -> void:
	menu.collections.source_accounts.erase("cloud")
	menu.cloud_search.close()
	menu._cloud_setup = false
	reset()
	menu._cancel_cloud()
	menu._cloud_positions.clear()
	menu._cloud_location = ""
	menu._cloud_stack = []
	menu._cloud_entries = []
	menu._cloud_page = 0
	menu._cloud_offsets.assign([0])
	menu._cloud_next = -1
	menu._cloud_total = -1
	if menu.section == menu.Section.CLOUD:
		menu._load_cloud()
		menu.refresh()
	elif menu.visible and (menu.section == menu.Section.RECENT or menu.quick_access.shown()):
		menu.refresh()

func receive(id: int, payload: String) -> bool:
	if id != 0 and (request_id == 0 or id != request_id): return false
	var data: Variant = JSON.parse_string(payload)
	if id == 0:
		if data is Dictionary and data.get("source") == "cloud" and data.get("state") == "accounts_changed":
			changed()
			return true
		return false
	request_id = 0
	if data is Dictionary and data.get("state") == "ready":
		# Store notification normally refreshed already; older backends may only reply.
		if not mode.is_empty(): changed()
	elif menu.section == menu.Section.CLOUD and mode == "confirm":
		menu.status = str(data.get("error", "Cloud connection failed")) if data is Dictionary else "Cloud connection failed"
		menu.refresh()
	return true

func has_hidden_switch(allow_compact: bool = false) -> bool:
	return (mode.is_empty() and not menu._cloud_stack.is_empty() and menu.cloud_pagination.provider() == "115_client"
		and not menu.archives.browsing and not menu.cloud_search.active and not menu.account_panel.active()
		and not menu.subtitle_picker_mode and not menu.voice_picker_mode and not menu.image_picker_mode
		and not menu.audio_import_mode and not menu.directory_music.selecting and not menu.file_actions.editing
		and not menu.file_actions.has_selection() and (allow_compact or not menu.compact))

# The renderer can ask if the current mount has a live view, but never sees
# its native owner token. File pickers must not inherit private rows.
func can_resume_hidden() -> bool:
	if menu.section != menu.Section.CLOUD or not menu._file_browsing_plain() or menu.film_picker_mode: return false
	if menu.account_panel.active() or not has_hidden_switch(true): return false
	if not menu.PlatformMethods.supports(menu.platform, "account_hidden115_active"): return false
	return menu.platform.account_hidden115_active(str(menu._cloud_stack[0].id).trim_prefix("/"))

func open_hidden() -> void:
	var root := str(menu._cloud_stack[0].get("id", ""))
	var remote: String = menu._cloud_path()
	if root.is_empty() or (remote != root and not remote.begins_with(root + "/")): return
	menu._cancel_cloud()
	menu.cloud_error.clear()
	menu.account_panel.kind = "cloud"
	menu.account_panel.start("cloud", "115_client", root.trim_prefix("/"), {"hidden_path": "/" if remote == root else remote.trim_prefix(root)})

func draw_hidden_switch(centre: Vector2, hiding: bool, enabled: bool) -> void:
	menu._button(HIDDEN_MODE, I18n.t("Hidden mode"), centre, Vector2(0.308, 0.065), enabled)
	var node: MeshInstance3D = menu._buttons.back().node
	var label: Label3D = node.get_child(0)
	label.position.x = -0.039
	menu.set_label_size(label, 16)
	var toggle := "switch_on" if hiding else "switch_off"
	menu._icon(toggle, Vector3(0.108, 0, 0.006), 0.070, menu.ACCENT if hiding and enabled else menu.MUTED, node)
	menu._tips[HIDDEN_MODE] = I18n.t("View hidden files" if hiding else "Hide private files")

func action(target: int) -> bool:
	if target == HIDDEN_MODE and has_hidden_switch():
		if menu._cloud_busy or not menu.account_panel.supported(): return true
		open_hidden()
		return true
	if target not in [EDIT, REMOVE, BACK]: return false
	if request_id > 0: return true
	if target == EDIT:
		menu.account_panel.open("cloud", true)
	elif target == REMOVE:
		mode = "remove"
		removing = {}
		if not menu._cloud_stack.is_empty():
			menu._cloud_stack = []
			menu._load_cloud()
		menu._reset_navigation()
		menu.refresh()
	else:
		if mode == "confirm": mode = "remove"; removing = {}
		else: reset()
		menu._reset_navigation()
		menu.refresh()
	return true

func rows() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if mode == "confirm":
		result.append(describe_login({"title": I18n.t("Remove account") + ": " + str(removing.title), "icon": "trash", "cloud_confirm_remove": true}, str(removing.get("provider", ""))))
		result.append({"title": I18n.t("Cancel"), "icon": "up", "cloud_cancel_remove": true})
	else:
		for item in menu._cloud_entries:
			result.append(describe_login({"title": str(item.title), "icon": "trash", "cloud_remove": item}, str(item.get("provider", ""))))
	return result

func choose(row: Dictionary) -> bool:
	if mode.is_empty(): return false
	if request_id > 0: return true
	if row.has("cloud_remove"):
		removing = row.cloud_remove.duplicate(true)
		mode = "confirm"
	elif row.has("cloud_cancel_remove"):
		mode = "remove"; removing = {}
	elif row.has("cloud_confirm_remove") and menu.platform and not removing.is_empty():
		# Only the root account ID is accepted; never a file/folder operation.
		var account_id := str(removing.id).trim_prefix("/")
		if account_id.is_empty() or account_id.contains("/"): return true
		request_id = menu.platform.media_cloud_remove(account_id)
		menu.status = "Loading…" if request_id > 0 else "Cloud connection failed"
	menu._reset_navigation()
	menu.refresh()
	return true

func draw() -> void:
	var available: bool = menu.platform != null and request_id == 0
	if mode.is_empty():
		if has_hidden_switch():
			draw_hidden_switch(menu._action_position(0.58), true, available and not menu._cloud_busy and menu.account_panel.supported())
		if not menu._cloud_stack.is_empty(): return
		menu._button(EDIT, "", menu._title_action(0.47), Vector2(0.09, 0.07), available, "edit")
		menu._tips[EDIT] = I18n.t("Edit")
		menu._button(REMOVE, "", menu._title_action(0.58), Vector2(0.09, 0.07), available and menu.PlatformMethods.supports(menu.platform, "media_cloud_remove") and not menu._cloud_entries.is_empty(), "trash")
		menu._tips[REMOVE] = I18n.t("Remove account")
	else:
		var inset: float = menu._folder_header_inset()
		menu._button(BACK, "", Vector2(-0.52 + inset, 0.46), Vector2(0.09, 0.07), request_id == 0, "up")
		var label: Label3D = menu._label(I18n.t("Remove account"), Vector3(-0.42 + inset, 0.46, 0.004), 24)
		label.font = menu.ui_bold_font()
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT

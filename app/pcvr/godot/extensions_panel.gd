extends "res://scripts/web_browser_extensions_panel.gd"
## Edge's extensions, from its store or from a folder of the user's. WebView2 runs none of them in private pages,
## and every page is one while nothing is recorded: the tab says so instead of listing what does not work.
const FOLDER := BASE + 2

func draw(host: Node, list: Array, page: int, page_size: int) -> void:
	if state().get("off",false):
		host._icon("puzzle",Vector3(0.13,0.12,0.008),0.12,host.MUTED)
		var note := I18n.t("To use extensions, set “%s” to “%s”.")%[I18n.t("Playback and browsing history"),I18n.t("Record all")]
		host._label(host._fit_title(note,"",1.30,22),Vector3(0.13,-0.06,0.008),22).modulate = host.MUTED
		return
	super(host,list,page,page_size)
	var at := Vector2(0.13,-0.19) if list.is_empty() else Vector2(-0.345,-0.45)
	host._button(FOLDER,host._fit_title(I18n.t("Add from folder"),"",0.41 if list.is_empty() else 0.31,22),at,Vector2(0.44 if list.is_empty() else 0.33,0.10))

func action(target: int) -> bool:
	if target!=FOLDER: return super(target)
	var browser: RefCounted = owner.get_ref()
	if browser.active() and browser.history.active(browser.focused_window) and browser.history.mode=="extensions": browser.menu.pick_extension()
	return true

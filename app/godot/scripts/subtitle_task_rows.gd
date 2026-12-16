extends RefCounted
const Tasks := preload("res://scripts/subtitle_tasks.gd")
const I18n := preload("res://scripts/i18n.gd")
const SAVE_ERRORS := {"export_disabled": "Enable file management in General", "export_source": "No writable video folder",
	"export_read_only": "This source is read-only", "export_drive": "This drive cannot upload subtitles",
	"export_denied": "No permission to write here", "export_exists": "A subtitle with this name already exists",
	"export_changed": "The video is no longer where it was", "export_folder": "Check folder and write permissions",
	"export_check": "Copy result uncertain. Check destination", "export_space": "Not enough storage space",
	"export_login": "Please sign in to your cloud account again", "export_large": "Cloud folder too large"}
## The outcome of saving beside the film replaces nothing: it follows the state.
static func outcome(job: Dictionary) -> String:
	if job.get("saving", false): return " · " + I18n.t("Saving…")
	if not str(job.get("save_error", "")).is_empty() and str(job.get("saved", "")).is_empty(): return " · " + I18n.t(SAVE_ERRORS.get(str(job.save_error), "Unable to save subtitle"))
	if not str(job.get("saved", "")).is_empty(): return " · " + I18n.t("Saved") + " " + str(job.saved)
	return ""

static func rows(report: Dictionary) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	result.append({"title": I18n.t("Resume all" if report.get("paused", false) else "Pause all"), "icon": "play" if report.get("paused", false) else "pause",
		"setting": ["subtitle_task_command", {"operation": "resume_all" if report.get("paused", false) else "pause_all"}]})
	if int(report.get("adding", 0)) > 0: result.append({"title": I18n.t("Reading %d films…") % int(report.adding), "icon": "refresh", "enabled": false})
	elif not str(report.get("add_error", "")).is_empty():
		result.append({"title": I18n.t({"model_missing": "Download speech model", "queue_full": "The subtitle queue is full"}.get(str(report.add_error), "Unable to read audio from the source")), "icon": "info", "enabled": false})
	for job: Dictionary in report.get("jobs", []):
		# Direct icon buttons, most frequent action rightmost; names are hover tips.
		var actions := []
		if job.state not in ["complete", "cancelled"]:
			actions.append({"operation": "first", "icon": "arrow_up", "tip": "Move to front"})
			actions.append({"operation": "cancel", "icon": "close", "tip": "Cancel"})
			if job.state == "error": actions.append({"operation": "retry", "icon": "refresh", "tip": "Retry"})
			elif job.state == "paused": actions.append({"operation": "resume", "icon": "play", "tip": "Resume"})
			else: actions.append({"operation": "pause", "icon": "pause", "tip": "Pause"})
		else:
			if job.state == "cancelled": actions.append({"operation": "resume", "icon": "play", "tip": "Resume"})
			elif job.get("savable", false) and not job.get("saving", false): actions.append({"operation": "save", "icon": "save", "tip": "Save beside video"})
			actions.append({"operation": "remove", "icon": "trash", "tip": "Remove"})
		var progress := float(job.get("progress", 0)) / 100.0
		if job.state == "translating": progress = float(job.get("translated", 0)) / maxf(1, float(job.get("total", 0)))
		var model := "SenseVoice" if job.get("backend", "moonshine") == "sensevoice" else "Moonshine"
		var detail := model + " · " + Tasks.caption(job)
		if float(job.get("speed", 0)) > 0 and job.state == "listening": detail += " · %.1f×" % float(job.speed)
		detail += outcome(job)
		result.append({"title": str(job.title), "hint": detail, "info": str(job.title) + "\n" + model + " · " + str(job.language) + (" → " + str(job.target) if not str(job.target).is_empty() else "") + "\n" + I18n.t("Session only" if not job.get("persistent", false) else "Saved cache"),
			"task_id": str(job.id), "task_actions": actions, "task_progress": progress})
	if report.get("jobs", []).is_empty():
		if int(report.get("adding", 0)) == 0: result.append({"title": I18n.t("No subtitle tasks"), "icon": "subtitle", "enabled": false})
	elif not report.get("jobs", []).is_empty(): result.append({"title": I18n.t("Clear finished tasks"), "icon": "trash", "setting": ["subtitle_task_command", {"operation": "clear_done"}]})
	return result

extends RefCounted
## Which episode a media server's row is, in words for the eye. The title itself stays the
## server's own: the history, the queue, and the comment and subtitle searches go by it.
const I18n := preload("res://scripts/i18n.gd")
## Titles are cut at their end. A longer name than this many letters (half as many ideographs) would
## push the number behind it off the player's bar while recording.
const SHOW_LETTERS := 36

## {season: -1 unknown, episode}; empty for whatever is not a numbered episode of a server.
## The local library already puts the numbers into its titles.
static func numbers(item: Dictionary) -> Dictionary:
	if not _episode(item): return {}
	# Emby names its numbers for the episode picker; a special and the other servers have their own fields.
	for key in ["episode_number", "special_number", "search_episode"]:
		if int(item.get(key, 0)) > 0: return {"season": int(item.get("season_number", item.get("search_season", -1))), "episode": int(item[key])}
	return {}

static func _episode(item: Dictionary) -> bool:
	return str(item.get("type", "")).to_lower() == "episode" and str(item.get("uri", "")).begins_with("medialib://")

## S01E12, or E12 while the season is not known.
static func code(item: Dictionary) -> String:
	var found := numbers(item)
	if found.is_empty(): return ""
	return ("S%02d" % found.season if found.season >= 0 else "") + "E%02d" % found.episode

static func series(item: Dictionary) -> String:
	return str(item.get("series_title", "")).strip_edges() if _episode(item) else ""

## The title without the show's name, which Plex rows carry in front of it.
static func own_title(item: Dictionary) -> String:
	var title := str(item.get("title", "Video"))
	var show := series(item)
	return title if show.is_empty() else title.trim_prefix(show + " · ")

## For lists and cards: the number first, where a long title cannot push it out.
static func numbered(item: Dictionary, gap := "  ") -> String:
	return _with_code(code(item), str(item.get("title", "Video")), gap)

static func _with_code(label: String, title: String, gap: String) -> String:
	if label.is_empty() or title.to_upper().contains(label): return title
	return label if title.strip_edges().is_empty() else label + gap + title

## Where the show's name has room as well: 三体 S01E12 标题. [fit] cuts the name (first argument) so
## that it has room for the number (second); without it the name keeps to SHOW_LETTERS.
static func full(item: Dictionary, fit := Callable()) -> String:
	var show := series(item)
	var title := own_title(item)
	var named := _with_code(code(item), title, " ")
	# A file the server did not recognise is often titled after its show already.
	if show.is_empty() or title.to_lower().begins_with(show.to_lower()): return named
	if not fit.is_valid(): return _short(show) + " " + named
	var number := code(item)
	if number.is_empty() or not named.begins_with(number): return fit.call(show, "") + " " + named
	return fit.call(show, " " + number) + named.trim_prefix(number)

static func _short(show: String) -> String:
	var letters := 0
	for i in show.length():
		letters += 2 if show.unicode_at(i) >= 0x1100 else 1
		if letters > SHOW_LETTERS: return show.left(i).strip_edges() + "…"
	return show

## The line above an episode's title: 三体 · 第 1 季 第 12 集. [fit] cuts a text (first argument) so
## that it still has room for the one after it.
static func place(item: Dictionary, fit: Callable) -> String:
	var words := ""
	var found := numbers(item)
	if not found.is_empty():
		words = I18n.t("Episode %d") % found.episode
		if found.season == 0: words = I18n.t("Specials") + " " + words
		elif found.season > 0: words = I18n.t("Season %d") % found.season + " " + words
	var show := series(item)
	if show.is_empty(): return words
	return fit.call(show, "" if words.is_empty() else " · " + words)

## What names the playing episode. An internal reopen passes nothing of the film, so it keeps [before].
static func playing(before: Dictionary, uri: String, item: Dictionary) -> Dictionary:
	var known := item.merged({"uri": uri}, true)
	if not numbers(known).is_empty() or not series(known).is_empty():
		var result := {}
		for key in ["uri", "type", "title", "series_title", "season_number", "episode_number", "special_number", "search_season", "search_episode"]:
			if known.has(key): result[key] = known[key]
		return result
	return before if before.get("uri", "") == uri else {}

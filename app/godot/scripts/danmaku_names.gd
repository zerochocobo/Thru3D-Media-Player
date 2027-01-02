extends RefCounted
## Reads what a film is from its file name, its folders or a server's data, and tells whether a show
## a danmaku service offers is the same one. An episode number always has to agree; a title that only
## resembles the film's is left to the viewer.
const NUMBER := "[0-9零〇一二两三四五六七八九十百]+"
const CJK := "\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af"
const VIDEO := ["mp4", "mkv", "m4v", "avi", "ts", "mts", "m2ts", "wmv", "mov", "flv", "webm", "rmvb", "rm",
	"mpg", "mpeg", "vob", "ogm", "3gp", "m3u8", "strm", "iso", "insv", "osv"]
## Folders that say where something is kept, not what it is.
const PLACES := ["download", "downloads", "movie", "movies", "film", "films", "video", "videos", "tv", "tv shows",
	"tvshows", "series", "shows", "anime", "dcim", "camera", "media", "share", "public", "storage", "sdcard", "emulated", "0",
	"new folder", "电影", "電影", "影片", "视频", "視頻", "影视", "影視", "电视剧", "電視劇", "剧集", "劇集", "连续剧", "動漫", "动漫",
	"动画", "動畫", "番剧", "综艺", "綜藝", "纪录片", "紀錄片", "国产剧", "美剧", "日剧", "韩剧", "下载", "下載", "我的资源", "来自分享",
	"我的接收", "云下载", "雲下載", "正片", "新建文件夹", "追剧", "已完结", "完结", "连载", "最近", "收藏"]
## What players and servers call a film they have no name for.
const NAMELESS := ["index", "master", "playlist", "play", "player", "stream", "hls", "main", "manifest", "chunklist", "mixed", "output",
	"source", "file", "live", "vod", "sd", "hd", "default", "untitled", "unknown", "播放", "在线播放", "正在播放", "未知", "未命名"]
const SITES := ["爱奇艺", "腾讯视频", "优酷", "优酷视频", "芒果tv", "哔哩哔哩", "搜狐视频", "咪咕视频", "央视网", "youtube", "bilibili", "iqiyi", "youku", "mgtv", "netflix", "emby", "jellyfin", "plex"]
const PLATFORMS := {"iqiyi": "iQIYI", "qiyi": "iQIYI", "tencent": "Tencent Video", "qq": "Tencent Video", "youku": "Youku",
	"imgo": "Mango TV", "mango": "Mango TV", "mgtv": "Mango TV", "bilibili": "Bilibili", "dandan": "DanDanPlay"}
static var _made := {}
# A search's titles are read on a worker while the main thread may be reading a film's name.
static var _making := Mutex.new()

static func _re(pattern: String) -> RegEx:
	_making.lock()
	if not _made.has(pattern): _made[pattern] = RegEx.create_from_string(pattern)
	var made: RegEx = _made[pattern]
	_making.unlock()
	return made

## A recording or loop clip with the range kept of its film in its name (CaptureName.kt).
static func excerpt(name: String) -> bool:
	return _re("(?:^|[_\\- ])\\d{2,}-\\d{2}-\\d{2}\\.\\d{3}--\\d{2,}-\\d{2}-\\d{2}\\.\\d{3}(?=$|[_\\- .])").search(name) != null

## "十二" -> 12, "03" -> 3.
static func number(text: String) -> int:
	if text.is_valid_int(): return int(text)
	var total := 0
	var digit := -1
	for letter in text:
		if letter == "十" or letter == "百":
			total += (1 if digit < 0 else digit) * (10 if letter == "十" else 100)
			digit = -1
			continue
		var value := "零一二三四五六七八九".find(letter)
		if letter == "两": value = 2
		elif letter == "〇": value = 0
		elif letter.is_valid_int(): value = int(letter)
		if value < 0: return 0
		digit = value if digit <= 0 else digit * 10 + value
	return total + maxi(digit, 0)

## {names: the title in each of its languages, season: -1 unknown, episode: 0 unknown, part, year}
static func identity(info: Dictionary) -> Dictionary:
	var film := {"names": [], "season": -1, "episode": 0, "part": "", "year": 0}
	var series := str(info.get("series", "")).strip_edges()
	if not series.is_empty() and int(info.get("episode", 0)) > 0:
		var show := _title(series)
		film.names = show.names
		film.season = int(info.get("season", show.season))
		film.episode = int(info.episode)
		return film
	if not str(info.get("title", "")).strip_edges().is_empty():
		var known := season_of(str(info.title))
		film.names = _names(known.rest)
		film.season = known.number
		film.year = int(info.get("year", 0))
		return film
	var titled := bool(info.get("titled", false))
	var raw := _file(page_title(str(info.get("name", ""))) if titled else str(info.get("name", "")))
	if raw.is_empty() or (titled and (raw.to_lower() in NAMELESS or raw.to_lower() in PLACES)): return film
	var read := _split(raw)
	film.season = read.season
	film.episode = read.episode
	film.part = read.part
	var title := _title(read.title)
	film.names = title.names
	film.year = title.year if title.year > 0 else int(info.get("year", 0))
	if film.season < 0: film.season = title.season
	if not film.names.is_empty() and str(film.names[0]).to_lower() not in PLACES: return film
	film.names = []
	for folder in info.get("folders", []):
		var name := plain(str(folder))
		if name.is_empty() or name.to_lower() in PLACES or _code(name): continue
		var above := _title(name)
		if film.season < 0: film.season = above.season
		if above.names.is_empty() or str(above.names[0]).to_lower() in PLACES: continue
		film.names = above.names
		if film.year == 0: film.year = above.year
		return film
	if not str(read.after).is_empty(): film.names = _title(read.after).names
	return film

## What the service is asked. It reads S01E01 and a year between dots reliably, and little else.
static func query(film: Dictionary) -> String:
	if film.names.is_empty(): return ""
	var text := str(film.names[0]).left(160)
	if int(film.year) > 0: text += ".%d" % film.year
	if int(film.episode) > 0: text += (" " if int(film.year) == 0 else ".") + "S%02dE%02d" % [maxi(1, film.season), film.episode]
	return text

## The file's own name without its path or extension; empty when it says nothing or could carry a secret.
static func _file(name: String) -> String:
	if "://" in name: return ""
	var raw := name.get_slice("?", 0).get_slice("#", 0).replace("\\", "/").get_file()
	if raw.get_extension().to_lower() in VIDEO: raw = raw.get_basename()
	raw = _re("@[^@\\]】]{1,24}$").sub(plain(raw), "").strip_edges()
	if "@" in raw or "=" in raw or _code(raw): return ""
	return raw.left(180)

## The film in what a page or an app calls it: 正在播放《庆余年 第二季》第05集在线观看 - 某某影院 is 庆余年 第二季 第05集.
static func page_title(text: String) -> String:
	var whole := plain(text)
	if "://" in whole or whole.get_slice("?", 0).get_extension().to_lower() in VIDEO: return text
	whole = _re("[《》「」『』“”\"]+").sub(whole, " ", true).replace("/", " - ").replace("?", " ").replace("#", " ").strip_edges()
	whole = _re("(?i)^(?:(?:正在|在线|線上|免费)*(?:播放|观看|觀看|收看)|now playing|watch(?:ing)?)(?=[\\s:：" + CJK + "])[\\s:：]*").sub(whole, "")
	var parts := []
	var cut := _re("\\s+[-–—|·•]+\\s*|\\s*[-–—|·•]+\\s+|[_|｜]+|(?<=[0-9" + CJK + "])[-–—](?=[" + CJK + "])|(?<=[" + CJK + "])[-–—](?=\\d)")
	for item in cut.sub(whole, "\n", true).split("\n", false):
		var words := _re("(?i)[\\s(（]*(?:(?:免费|高清|超清|蓝光|正版|完整版?|全集|未删减|无删减|手机)*(?:在线|線上)?(?:免费|高清)*(?:观看|觀看|播放|收看)|(?:watch |full )?(?:online|free)\\b).*$").sub(item, "").strip_edges()
		if words.is_empty() or words.to_lower() in PLACES or words.to_lower() in SITES: continue
		if _re("(?i)(?:影院|影视|影視|影音|[电電]影[网網]|[动動]漫[网網]|[视視][频頻][网網]|资源网|官网|\\.(?:com|net|org|tv|cc|me|app|vip|xyz|top|cn))$").search(words): continue
		parts.append(words)
	if parts.is_empty(): return ""
	for index in parts.size():
		if int(_split(parts[index]).episode) <= 0: continue
		# The show stands right before its episode, unless one part names both.
		var found := str(parts[index])
		for before in range(index, -1, -1):
			if before < index: found = str(parts[before]) + " - " + found
			if not _title(_split(found).title).names.is_empty(): return found
		return found + (" - " + str(parts[index + 1]) if index + 1 < parts.size() else "")
	return parts[0]

static func plain(text: String) -> String:
	var result := ""
	for letter in text.strip_edges():
		var at := letter.unicode_at(0)
		result += String.chr(at - 0xfee0) if at >= 0xff01 and at <= 0xff5e and at not in [0xff0f, 0xff3c] else " " if at == 0x3000 else letter
	return result

## Names cameras, phones and storage make up. They are not worth asking about.
static func _code(text: String) -> bool:
	return _re("(?i)^(?:[a-f0-9]{20,}|[a-f0-9-]{32,40}|[a-z0-9_-]{40,}|(?:vid|img|mov|mvi|dsc|dji|gopr|gx|gh|pxl|vr|cam|rec|screen[ _-]?record(?:ing|er)?)[ _-]*\\d{3,}.*|\\d{8}[ _-]?\\d{4,}.*)$").search(text) != null

## Takes the season and episode out of a file name: {title, after, season, episode, part}.
static func _split(raw: String) -> Dictionary:
	var result := {"title": raw, "after": "", "season": -1, "episode": 0, "part": ""}
	var text := _bracketed(raw)
	var found := _re("(?i)(?<![a-z0-9])S(\\d{1,2})[ ._-]*E(?:P)?(\\d{1,4})").search(text)
	if not found: found = _re("(?<![\\dx])(\\d{1,2})x(\\d{2,3})(?![\\dx])").search(text)
	if found:
		result.season = int(found.get_string(1))
		result.episode = int(found.get_string(2))
	else:
		found = _re("第(" + NUMBER + ")[集话話回期]").search(text)
		if not found: found = _re("(?<![全共\\d])(?<!\\d-)(\\d{1,4})[集话話](?!全)").search(text)
		if not found: found = _re("(?i)(?<![a-z0-9])(?:EP[ ._-]?|E)(\\d{1,4})(?!\\d)").search(text)
		if not found: found = _leading(text)
		if not found: found = _re("(?<= - )((?!19\\d\\d|20\\d\\d)\\d{1,4})(?:v\\d)?(?=$|[ \\[(])").search(text)
		if not found: found = _tail(text)
		if not found: return result
		result.episode = number(found.get_string(found.get_group_count()))
	if result.episode <= 0: return result
	result.part = part(text.substr(found.get_end()))
	result.title = text.left(found.get_start())
	result.after = text.substr(found.get_end()).strip_edges()
	return result

## "01", "01 Its name" and "12.集名", but not "12 Monkeys" or "300".
static func _leading(text: String) -> RegExMatch:
	var short := _quiet(text)
	for pattern in ["^(\\d{1,3})(?:v\\d)?$", "^(?!007)(0\\d{1,2})(?=[ ._-])", "^(\\d{1,3})(?=[._、-] ?[" + CJK + "])"]:
		var found := _re(pattern).search(short)
		if found: return found
	return null

## "Title 03" and "剧名12": a number at the end counts as an episode only where it cannot be the title's own.
static func _tail(text: String) -> RegExMatch:
	var short := _quiet(text)
	var found := _re("(?<!\\d)(0\\d{1,2})$").search(short)
	if not found and _re("[" + CJK + "]").search(short): found = _re("(?<=[ ._-])(\\d{2,3})$").search(short)
	return found if found and found.get_start() > 0 else null

## [Group] Title - 03 [1080p], [Group][Title][03] and [Title][03]: the brackets opened up, without the group.
static func _bracketed(raw: String) -> String:
	var brackets := _re("[\\[【]([^\\]】]*)[\\]】]")
	var outside := _quiet(brackets.sub(raw, " ", true))
	var texts := []
	var numbers := []
	for found in brackets.search_all(raw):
		var inner := _quiet(found.get_string(1).strip_edges())
		if inner.is_empty(): continue
		if _re("^\\d{1,3}(?:v\\d)?$").search(inner): numbers.append(inner.get_slice("v", 0))
		else: texts.append(inner)
	var number_text := (" - " + str(numbers[0])) if not numbers.is_empty() else ""
	if not outside.is_empty() and not _re("^[\\d ._-]+$").search(outside): return brackets.sub(raw, " ", true).strip_edges() + number_text
	if texts.size() > 1: texts.pop_front()
	if texts.is_empty(): return (outside + number_text).trim_prefix(" - ")
	return " ".join(texts) + ((" - " + outside) if not outside.is_empty() and number_text.is_empty() else number_text)

## Without what only describes the file: resolution, source, codec, "全40集".
static func _quiet(text: String) -> String:
	text = _re("(?i)^[ ._-]*(?:(?:8k|4k|2k|\\d{3,4}p|\\d{2,3}fps|hdr|3d|sbs|vr)[ ._-]+)+(?=\\S)").sub(text, "")
	var short := _re("(?i)(?:^|[ ._\\-(\\[+]+)(?:8k|4k|2k|\\d{3,4}[pi]|\\d{4}x\\d{3,4}|\\d{2,3}fps|web-?dl|web-?rip|blu-?ray|bd-?rip|dvd-?rip|hdtv|remux|x26[45]|h\\.?26[45]|hevc|avc|av1|hdr(?:10)?|dovi|dv|10bit|aac|ddp|dts|atmos|flac|complete|uhd|3d|sbs|hsbs|half-?sbs|tab)(?![a-z0-9]).*").sub(text, "")
	short = _re("(?i)(?:[ ._-]*(?:4k|8k|1080[pi]|2160p|720p|60帧|高清|超清|蓝光|国语|粤语|中字|双语|无删减|未删减|完整版|[全共]\\d+[集话話]|\\d+[集话話]全|更新?至|全集|完结)).*").sub(short, "")
	return short.strip_edges().trim_suffix("-").trim_suffix("_").trim_suffix(".").strip_edges()

## {names, season, year} of a show's or film's title.
static func _title(text: String) -> Dictionary:
	var result := {"names": [], "season": -1, "year": 0}
	var brackets := _re("[\\[【][^\\]】]*[\\]】]")
	var rest := brackets.sub(text, " ", true).strip_edges()
	if rest.is_empty(): rest = _bracketed(text)
	rest = _quiet(rest)
	var year: RegExMatch
	for found in _re("(?<!\\d)((?:19|20)\\d{2})(?!\\d)").search_all(rest):
		if found.get_start() > 0 and int(found.get_string(1)) <= int(Time.get_date_dict_from_system().year) + 1: year = found
	if year and not rest.left(year.get_start()).strip_edges().is_empty() and _separated(rest, year):
		result.year = int(year.get_string(1))
		rest = rest.left(year.get_start())
	var season := season_of(rest)
	if season.number >= 0:
		result.season = season.number
		rest = season.rest
	result.names = _names(rest)
	return result

## A year stands apart from the words around it; "2049年" and "Room2046" are part of a title.
static func _separated(text: String, found: RegExMatch) -> bool:
	var before := text[found.get_start() - 1]
	var after := text.substr(found.get_end(), 1)
	return before in [" ", ".", "_", "-", "(", "（", "["] and (after.is_empty() or after in [" ", ".", "_", "-", ")", "）", "]"])

static func season_of(text: String) -> Dictionary:
	for pattern in ["第(" + NUMBER + ")[季部]", "(?i)(?<![a-z])Season[ ._-]*(\\d{1,2})(?!\\d)", "(?i)(?<![a-z0-9])S(\\d{1,2})(?![a-z0-9])", "(?i)(?<!\\d)(\\d{1,2})(?:st|nd|rd|th)[ ._-]*Season"]:
		var found := _re(pattern).search(text)
		if found: return {"number": number(found.get_string(1)), "rest": text.left(found.get_start()) + " " + text.substr(found.get_end())}
	return {"number": -1, "rest": text}

## A title in two languages is two titles. The Chinese, Japanese or Korean one goes first: the services know films by it.
static func _names(text: String) -> Array:
	var clean := _re("[ ._()（）\\[\\]]+").sub(text, " ", true).strip_edges()
	clean = _re("^[-–—:：,， ]+|[-–—:：,， ]+$").sub(clean, "", true).left(160)
	if not _re("[a-zA-Z\\x{00c0}-\\x{024f}\\x{0400}-\\x{04ff}" + CJK + "]").search(clean): return [clean] if _re("^\\d{3,4}$").search(clean) else []
	var own := _re("[" + CJK + "]")
	var words := clean.split(" ", false)
	var first := -1
	var last := -1
	for index in words.size():
		if own.search(words[index]):
			if first < 0: first = index
			last = index
	if first < 0: return [clean]
	while last + 1 < words.size() and words[last + 1].is_valid_int(): last += 1
	var local := " ".join(words.slice(first, last + 1))
	var other := " ".join(words.slice(0, first) + words.slice(last + 1)).strip_edges()
	if not _re("[a-zA-Z]{2,}").search(other): return [local if other.is_empty() else clean]
	return [local, other, clean]

## 上, 中 or 下 right after an episode number.
static func part(text: String) -> String:
	var found := _re("^[ ._-]*[（(]?([上中下])(?:[集部篇半]|[）) :：._-]|$)").search(text)
	return found.get_string(1) if found else ""

## {title, names, season, year, kind, from} of the title a service gives a show: 庆余年 第二季(2024)【电视剧】from tencent
static func show(text: String) -> Dictionary:
	var rest := text.strip_edges()
	var from := ""
	var found := _re("(?i)\\s*from\\s+(\\S+)\\s*$").search(rest)
	if found:
		from = found.get_string(1)
		rest = rest.left(found.get_start())
	var kind := ""
	found = _re("【([^】]*)】\\s*$").search(rest)
	if found:
		kind = found.get_string(1)
		rest = rest.left(found.get_start())
	var year := 0
	found = _re("[(（]((?:19|20)\\d{2}|N/A|null|undefined)[)）]\\s*$").search(rest)
	if found:
		year = int(found.get_string(1))
		rest = rest.left(found.get_start())
	var season := season_of(rest)
	return {"title": rest.strip_edges(), "names": _names(season.rest), "season": season.number, "year": year, "kind": kind, "from": from}

## The site its episodes are tagged with says more than the search engine a show was found by.
static func platform(from: String, site := "") -> String:
	return PLATFORMS.get(_re("\\d+$").sub(site.to_lower(), ""), PLATFORMS.get(_re("\\d+$").sub(from.to_lower(), ""), from))

## qiyi, of 【qiyi】 第3集.
static func site(text: String) -> String:
	var found := _re("^\\s*【([^】]*)】").search(text)
	return found.get_string(1) if found else ""

## What an episode's title adds to its show's: 庆余年第二季_03 of 庆余年 第二季 is 03, 流浪地球2(2023) of 流浪地球2 is nothing.
static func beyond(text: String, name: String) -> String:
	var words := episode_title(text)
	var known := key(name)
	if not known.is_empty() and key(words).begins_with(known):
		for index in range(1, words.length() + 1):
			if key(words.left(index)) != known: continue
			words = words.substr(index)
			break
	return _re("^[\\s_·:：-]*(?:[(（]\\d{4}[)）])?\\s*").sub(words, "")

## The episode's own words, without the 【platform】 in front of them.
static func episode_title(text: String) -> String:
	return _re("^\\s*【[^】]*】\\s*").sub(text, "").strip_edges()

static func episode_number(text: String) -> int:
	var plain := plain(episode_title(text))
	for pattern in ["(?i)(?<![a-z0-9])S\\d{1,2}[ ._-]*EP?(\\d{1,4})", "第(" + NUMBER + ")[集话話回期]", "(?<!\\d)(\\d{1,4})[集话話]",
			"(?i)(?<![a-z0-9])(?:EP[ ._-]?|E)(\\d{1,4})(?!\\d)", "(?i)Episode[ ._-]*(\\d{1,4})", "^(\\d{1,4})(?=$|[ ._:：、-])", "(?<=[ _-])(\\d{1,4})$"]:
		var found := _re(pattern).search(plain)
		if found: return number(found.get_string(1))
	return 0

static func episode_season(text: String) -> int:
	var found := _re("(?i)(?<![a-z0-9])S(\\d{1,2})[ ._-]*EP?\\d").search(text)
	return int(found.get_string(1)) if found else -1

static func extra(text: String) -> bool:
	return _re("(?i)预告|預告|花絮|片花|抢先看|速看|看点|彩蛋|trailer|teaser").search(text) != null

static func key(text: String) -> String:
	return _re("[\\s._()（）\\[\\]:：·•,，!！?？'’\"“”~～/／\\-–—]+").sub(plain(text).to_lower(), "", true)

## The same title and season. [show] is what show() returns.
static func same_show(film: Dictionary, offered: Dictionary) -> bool:
	if film.names.is_empty() or offered.names.is_empty() or film.season == 0: return false
	var mine: int = maxi(1, film.season)
	var theirs: int = maxi(1, offered.season)
	var early: bool = mine <= 1
	if int(film.year) > 0 and int(offered.year) > 0 and early and absi(film.year - offered.year) > 1: return false
	for name: String in film.names:
		for other: String in offered.names:
			if key(name) == key(other) and mine == theirs: return true
			# 庆余年2 is the second season of 庆余年, whichever side wrote it that way.
			if mine > 1 and offered.season < 0 and key(name) + str(mine) == key(other): return true
			if theirs > 1 and early and key(name) == key(other) + str(theirs): return true
	return false

## Sure enough to load without asking.
static func fits(film: Dictionary, offered: Dictionary, episode: String) -> bool:
	var spoken := episode_season(episode)
	var show_season: int = offered.season
	if spoken > 0 and show_season < 0: offered = offered.merged({"season": spoken}, true)
	if not same_show(film, offered) or extra(episode_title(episode)): return false
	var found := episode_number(episode)
	if int(film.episode) > 0:
		return found == int(film.episode) and part(_after_number(episode)) == str(film.part) and (spoken < 0 or spoken == maxi(1, film.season))
	return found == 0 or _re("(?i)电影|電影|剧场|劇場|movie|film").search(str(offered.kind)) != null

static func _after_number(text: String) -> String:
	var plain := plain(episode_title(text))
	var found := _re("第" + NUMBER + "[集话話回期]").search(plain)
	return plain.substr(found.get_end()) if found else ""

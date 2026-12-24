extends SceneTree
const I18n := preload("res://scripts/i18n.gd")
var failures: Array[String] = []
var checks := 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void:
	var locales := {"en_US": "en", "ja_JP": "ja", "ja": "ja", "zh_CN": "zh", "zh_SG": "zh",
		"zh_TW": "zh_Hant", "zh_HK": "zh_Hant", "zh_MO": "zh_Hant", "zh-Hant-CN": "zh_Hant",
		"zh-Hans-TW": "zh", "zh": "zh", "es_MX": "es", "es_419": "es", "ko_KR": "ko", "de_AT": "de", "sv_SE": "en", "": "en"}
	for locale in locales:
		check(I18n.resolve_locale(locale) == locales[locale], "Locale: " + locale)
	languages()
	catalogs()
	written_texts()
	widths()
	I18n.use("zh_Hant")
	check(I18n.t("Local files") == "本機檔案", "Traditional Chinese terminology")
	I18n.use("ja")
	check(I18n.t("Settings") == "設定" and I18n.t("Subtitles") == "字幕", "Japanese controls")
	I18n.use("zh")
	check(I18n.t("Local files") == "本地文件", "Existing saved zh choice preserved")
	I18n.use("bad-locale")
	check(I18n.choice == "auto", "Invalid stored choice falls back to system")
	I18n.use("en")
	check(I18n.t("Local files") == "Local files", "Switch back to English")
	print("i18n checks=%d failures=%d" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)

## The one list everything reads: complete entries, each with a file of texts.
func languages() -> void:
	check(I18n.ids().slice(0, 3) == ["zh", "zh_Hant", "ja"] and I18n.ids().back() == "en" and I18n.choices()[0] == "auto", "Order of the picker")
	var fonts := {}
	for entry in I18n.languages:
		check(entry.keys().all(func(key): return key in ["id", "name", "tag", "code", "script", "regions", "shared_widths", "fonts"]), "Known fields: " + entry.id)
		check(not entry.name.is_empty() and not entry.tag.is_empty() and not entry.fonts.is_empty(), "Complete entry: " + entry.id)
		check(I18n.resolve_locale(entry.tag) == entry.id, "Chosen by its own locale: " + entry.id)
		check(I18n.choice_name(entry.id) == entry.name, "Named in itself: " + entry.id)
		fonts[entry.id] = entry.fonts[0]
	check(fonts.zh != fonts.zh_Hant and fonts.zh != fonts.ja and fonts.zh != fonts.ko, "Han and Korean characters are drawn by the language's own font")
	var files := Array(DirAccess.get_files_at("res://i18n/ui")).map(func(file): return file.get_basename())
	files.sort()
	var expected: Array = I18n.translated_ids(); expected.sort()
	check(files == expected, "One file of texts per language: " + str(files))
	check(not FileAccess.file_exists("res://i18n/translations.json"), "Texts belong in i18n/ui/<language>.json; translations.json is no longer read")

## Every language says everything, once, with the same placeholders in the same order.
func catalogs() -> void:
	var placeholders := RegEx.new()
	placeholders.compile("%[-+0-9.]*[sdif]")
	var line := RegEx.new()
	line.compile("(?m)^  \"")
	var source: Dictionary = I18n.texts("zh")
	for language in I18n.translated_ids():
		I18n.use(language)
		var catalog: Dictionary = I18n.texts(language)
		check(catalog.size() == source.size(), "Catalog key count: " + language)
		check(line.search_all(FileAccess.get_file_as_string("res://i18n/ui/%s.json" % language)).size() == catalog.size(), "A text is listed twice: " + language)
		for key in source:
			check(catalog.has(key) and not I18n.t(key).is_empty(), language + " missing " + key)
			var expected := placeholders.search_all(key).map(func(hit): return hit.get_string())
			var actual := placeholders.search_all(I18n.t(key)).map(func(hit): return hit.get_string())
			check(expected == actual, language + " placeholders: " + key)
		for key in catalog: check(source.has(key), "Only in " + language + ": " + key)
		check(I18n.t("user_movie_日本語.mp4") == "user_movie_日本語.mp4", "User media names unchanged")

## What the scripts say is in the catalogs: otherwise every language shows it in English.
func written_texts() -> void:
	var source: Dictionary = I18n.texts("zh")
	var direct := RegEx.new()
	direct.compile("I18n\\.t\\(\\s*\"((?:[^\"\\\\]|\\\\.)*)\"")
	# Titles that reach I18n.t() through a parameter: check the literals where they are written.
	var titles := RegEx.new()
	titles.compile("_section_row\\(\"([^\"]+)\"|_TAB, \"([^\"]+)\"\\]")
	var found := {}
	var groups := 0
	for path in scripts("res://scripts"):
		var code := FileAccess.get_file_as_string(path)
		for hit in direct.search_all(code): found[hit.get_string(1).c_unescape()] = path
		if path.get_file() not in ["player_menu.gd", "library_menu.gd"]: continue
		for hit in titles.search_all(code):
			groups += 1
			found[hit.get_string(1) + hit.get_string(2)] = path
	check(found.size() > 1000 and groups >= 5, "Texts found in the scripts: %d, %d titles" % [found.size(), groups])
	for text in found: check(source.has(text), "Not in the catalogs (%s): %s" % [found[text], text])

func scripts(folder: String) -> Array[String]:
	var result: Array[String] = []
	for file in DirAccess.get_files_at(folder):
		if file.ends_with(".gd"): result.append(folder.path_join(file))
	for inner in DirAccess.get_directories_at(folder): result.append_array(scripts(folder.path_join(inner)))
	return result

## The first four share their widths; a language added on its own leaves theirs alone.
func widths() -> void:
	for language in ["zh", "zh_Hant", "ja", "en"]:
		I18n.use(language)
		check(I18n.width_ids() == ["zh", "zh_Hant", "ja", "en"], "Shared widths: " + language)
	for language in ["es", "ko", "de"]:
		I18n.use(language)
		check(I18n.width_ids() == [language], "Goes by its own texts: " + language)
	I18n.languages.append({"id": "sv", "name": "Svenska", "tag": "sv-SE", "code": "sv", "fonts": ["Noto Sans"]})
	I18n._tables["sv"] = {"Settings": "Inställningar"}
	I18n.use("sv")
	check(I18n.language == "sv" and I18n.width_ids() == ["sv"] and I18n.t("Settings") == "Inställningar", "A language is added by its entry and its file")
	check(I18n.t("Local files") == "Local files" and I18n.resolve_locale("sv_FI") == "sv", "Texts it lacks are shown in English")
	I18n.use("zh")
	check(not "sv" in I18n.width_ids(), "It does not widen the others")
	I18n.languages.pop_back(); I18n._tables.erase("sv")

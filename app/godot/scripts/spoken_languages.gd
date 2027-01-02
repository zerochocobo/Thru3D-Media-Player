extends RefCounted
## The languages speech is recognized in, by the code the translators use, with their English names.
## The first page of the picker is written in this order; what follows it is sorted by name.
const I18n := preload("res://scripts/i18n.gd")
const COMMON := {"ja": "Japanese", "en": "English", "zh": "Mandarin", "ko": "Korean", "yue": "Cantonese", "es": "Spanish", "fr": "French",
	"de": "German", "it": "Italian", "pt": "Portuguese", "ru": "Russian", "ar": "Arabic", "hi": "Hindi", "id": "Indonesian", "vi": "Vietnamese",
	"th": "Thai", "tr": "Turkish", "pl": "Polish", "nl": "Dutch", "uk": "Ukrainian"}
## By region, for interfaces whose names have no alphabetical order of their own.
const OTHERS := {"sv": "Swedish", "nb": "Norwegian", "da": "Danish", "fi": "Finnish", "is": "Icelandic", "cs": "Czech", "sk": "Slovak",
	"hu": "Hungarian", "ro": "Romanian", "bg": "Bulgarian", "el": "Greek", "sq": "Albanian", "sr-Cyrl": "Serbian", "hr": "Croatian",
	"bs": "Bosnian", "sl": "Slovenian", "mk": "Macedonian", "et": "Estonian", "lv": "Latvian", "lt": "Lithuanian", "be": "Belarusian",
	"af": "Afrikaans", "he": "Hebrew", "fa": "Persian", "ku": "Kurdish (Sorani)", "kmr": "Kurdish (Kurmanji)", "am": "Amharic",
	"ka": "Georgian", "hy": "Armenian", "az": "Azerbaijani", "kk": "Kazakh", "ky": "Kyrgyz", "uz": "Uzbek", "tg": "Tajik", "tk": "Turkmen",
	"tt": "Tatar", "ba": "Bashkir", "mn-Cyrl": "Mongolian", "ur": "Urdu", "bn": "Bengali", "mr": "Marathi", "gu": "Gujarati", "pa": "Punjabi",
	"or": "Odia", "as": "Assamese", "si": "Sinhala", "ta": "Tamil", "te": "Telugu", "kn": "Kannada", "ml": "Malayalam", "my": "Burmese",
	"km": "Khmer", "lo": "Lao", "ms": "Malay"}

static func english(code: String) -> String:
	return str(COMMON.get(code, OTHERS.get(code, "")))

static func name(code: String) -> String:
	var label := english(code)
	return I18n.t(label) if not label.is_empty() else code

static func codes() -> Array: return COMMON.keys() + OTHERS.keys()

## Every code in the order the picker shows it.
static func order() -> Array:
	var rest := OTHERS.keys()
	if I18n.language not in ["zh", "zh_Hant"]: rest.sort_custom(func(a, b): return name(a).naturalnocasecmp_to(name(b)) < 0)
	return COMMON.keys() + rest

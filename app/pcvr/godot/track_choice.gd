extends RefCounted
## Which of its tracks a film starts with: those kept for this very film, else the languages the settings prefer, by
## the headset's own rules (track_language.gd). The decoder asks for the sound once it has read the file's headers and
## before it opens any, so a film never starts with the wrong one. What a disc's menu chose never gets here.
const Display := preload("res://scripts/mpv_video_display.gd")
const TrackLanguage := preload("res://scripts/track_language.gd")
const TrackMemory := preload("res://scripts/file_track_memory.gd")
const META := "pcvr_choose_sound" # tracks.py

var order := {"audio":[],"subtitle":[],"script":"","automatic":false,"reading":""} ## TrackLanguage.resolve
var kept := {} ## chosen by hand for this film, by channel
var disc := false ## only a disc names no default track
var names := {} ## what a disc calls its tracks, by the stream's own id (disc.gd)
var picked := 0 ## the sound a preferred language started, 0 for the film's own

## The stream of a disc's title does not say what its tables know.
func named(track: Dictionary) -> Dictionary: return track.merged(names.get(int(track.get("source_id",-1)),{}),true)

## A choice from before a disc's tracks had their languages still counts.
func resolve(choice: Dictionary,tracks: Array) -> int:
	var id := TrackMemory.resolve(choice,tracks)
	if id==TrackMemory.UNRESOLVED and disc:
		id = TrackMemory.resolve(choice,tracks.map(func(track): return track.merged({"language":""},true)))
	return id

## Called on the worker that opens the film. 0 leaves it to the file.
func sound(found: Array) -> int:
	picked = 0
	var tracks := found.filter(func(track): return track.type=="audio").map(named)
	if kept.has("audio"): return maxi(resolve(kept.audio,tracks),0)
	var languages: Array = order.audio
	if disc and order.automatic: languages = TrackLanguage.disc_order(tracks,order.reading,Display._subtitle_language)
	picked = TrackLanguage.pick_audio(tracks,languages,Display._subtitle_language)
	return picked

func caption(tracks: Array) -> int:
	return TrackLanguage.pick(tracks,order.subtitle,Display._subtitle_language,order.script)

## The files beside a film to try one after the other, as places in [files]. A preferred language wins wherever it is;
## without one the film's own track that is [on] stays, and else the first file goes on. Also called on a worker.
func beside(files: Array,own: Array,on: int) -> Array:
	const FIRST := 1000000 # above every track of a film
	var rows := own.duplicate()
	for i in files.size(): rows.append(files[i].merged({"id":FIRST+i},true))
	var best := caption(rows)
	var tried := [best-FIRST] if best>=FIRST else []
	if best==0 or best>=FIRST:
		if on==0: tried.append_array(range(files.size()).filter(func(i): return i not in tried))
	return tried

## Which language of one file goes on, as a place in [rows]: [kept] from the last time, else a preferred one, the
## interface's, the first. Also called on a worker.
func language(rows: Array,kept: String) -> int:
	for i in rows.size(): if not kept.is_empty() and rows[i].language==kept: return i
	var tracks := range(rows.size()).map(func(i): return {"id":i+1,"title":"","language":rows[i].language})
	var id := caption(tracks)
	var screen: String = Display.I18n.language
	if id<=0: id = TrackLanguage.pick(tracks,[screen.get_slice("_",0)],Display._subtitle_language,"zh_Hans" if screen=="zh" else screen)
	return maxi(id,1)-1

func beside_names(paths: PackedStringArray,own: Array,on: int) -> Array:
	return beside(Array(paths).map(func(path): return {"title":path.get_file()}),own,on).map(func(i): return paths[i])

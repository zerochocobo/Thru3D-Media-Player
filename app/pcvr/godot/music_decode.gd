extends RefCounted
## Used on the original music import and playback workers. Input bytes only.
## The child has no path to the library, account headers or secondary streams.
const SMALL_TRACK := 8*1024*1024

static func load_track(path: String,limit: int) -> AudioStream:
	var source := FileAccess.open(path,FileAccess.READ)
	if not source or source.get_length()<8 or source.get_length()>limit: return null
	var length := source.get_length()
	var exe := preload("res://pcvr/inference.gd").program().get_base_dir().path_join("Thru3D-Film.exe")
	if not FileAccess.file_exists(exe): return null
	var child := preload("res://pcvr/children.gd").start(exe,["music"])
	if child.is_empty(): return null
	var pipe: FileAccess = child.stdio
	var header := PackedByteArray()
	header.resize(8)
	header.encode_u32(0,length)
	if not pipe.store_buffer(header): return null
	while source.get_position()<length:
		var n := mini(65536,length-source.get_position())
		var bytes := source.get_buffer(n)
		if bytes.size()!=n or not pipe.store_buffer(bytes): return null
	source.close()
	var pcm := PackedByteArray()
	var stream: AudioStream
	while true:
		header = pipe.get_buffer(8)
		if header.size()!=8 or header.decode_u32(4)!=1: return null
		var size := header.decode_u32(0)
		if size==0: break
		if size%4!=0 or size>SMALL_TRACK: return null
		var chunk := pipe.get_buffer(size)
		if chunk.size()!=size: return null
		if not stream and pcm.size()+size>SMALL_TRACK:
			if not ClassDB.class_exists("PcvrMusicStream"): return null
			stream = ClassDB.instantiate("PcvrMusicStream")
			if not pcm.is_empty() and not stream.append_pcm(pcm): return null
			pcm.clear()
		if stream:
			if not stream.append_pcm(chunk): return null
		else: pcm.append_array(chunk)
	if stream: return stream if stream.seal() else null
	if pcm.is_empty(): return null
	var audio := AudioStreamWAV.new()
	audio.format = AudioStreamWAV.FORMAT_16_BITS
	audio.stereo = true
	audio.mix_rate = 48000
	audio.data = pcm
	return audio

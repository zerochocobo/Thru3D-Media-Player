extends RefCounted
## One meter per connection. The first five slots in PcNative.stats are also
## used by the watchdog. RTP counters wrap independently at 4 GiB.
const Network := preload("res://scripts/network_stats.gd")
const I18n := preload("res://scripts/i18n.gd")
const COLUMNS := [
	[["Resolution","size"],["Frame rate","fps"],["Video encoding","codec"],["Input / decoded","frames"],["Target bitrate","bitrate"]],
	[["Receive speed","rate"],["Fastest so far","peak"],["Network latency","rtt"],["Wi-Fi","link"]]
]
const LOSS := [["Packet loss","loss"]] # a PS5's

var values := {}
var overlay := "— FPS    %s —    — Mbps" % I18n.t("Network latency")
var _last := []
var _at := 0
var _link_due := 0
var _peak := -1.0

static func rows(column: int, ps5: bool) -> Array:
	var all: Array = COLUMNS[column]
	return all.slice(0,3)+LOSS+all.slice(3) if ps5 and column == 1 else all

func sample(now: int, stats: Array, platform: Object) -> bool:
	if stats.size() < 13 or (not _last.is_empty() and now-_at < Network.SAMPLE_MS): return false
	if int(stats[5]) > 0 and int(stats[6]) > 0: values.size = "%d × %d" % [stats[5],stats[6]]
	if int(stats[7]) > 0: values.fps = "%d fps" % stats[7]
	if int(stats[8]) in [264,265]: values.codec = "HEVC" if int(stats[8]) == 265 else "H.264"
	if int(stats[9]) > 0: values.bitrate = "%.1f Mbps" % (float(stats[9])/1000)
	values.rtt = "%d ms" % stats[12] if int(stats[12]) >= 0 else "—"
	if now >= _link_due:
		_link_due = now + Network.LINK_MS
		values.link = Network.link_text(Network.read_link(platform))
	if not _last.is_empty():
		var seconds := (now-_at)*.001
		var bytes := 0
		for i in [10,11]: bytes += (int(stats[i])-int(_last[i])) & 0xffffffff
		var bps := bytes/seconds
		_peak = maxf(bps,_peak)
		values.rate = Network.rate_text(bps)
		values.peak = Network.rate_text(_peak)
		values.frames = "%.1f / %.1f fps" % [(int(stats[0])-int(_last[0]))/seconds,(int(stats[1])-int(_last[1]))/seconds]
		overlay = "%d FPS    %s %s    %.1f Mbps" % [roundi((int(stats[1])-int(_last[1]))/seconds),I18n.t("Network latency"),values.rtt,bps*8e-6]
		# Packets of a PS5's picture and how many were lost, both from the start.
		if stats.size() > 24 and int(stats[23]) > 0:
			var sent := (int(stats[23])-int(_last[23])) & 0xffffffff
			values.loss = "%.1f %%" % (100.0*((int(stats[24])-int(_last[24])) & 0xffffffff)/sent) if sent else "—"
			overlay += "    %s %s" % [I18n.t("Packet loss"),values.loss]
	_at = now
	_last = stats.duplicate()
	return true

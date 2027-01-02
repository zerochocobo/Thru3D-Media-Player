extends "res://scripts/scene_import/scene_gallery.gd"
## The same resumable downloader as reading fonts. Only the pinned model name
## is sent to a server. Photographs, masks and geometry stay on the device.
const ID := "david-depth-base"
const FILE := "david-base-ae3fc2900b52.mnn"
const BYTES := 114637484
const SHA := "ae3fc2900b5227cd2b26110bf5ca8013988cde9a6ab0a8553e8caefe76abd832"
const Methods := preload("res://scripts/platform_methods.gd")
const Channel := preload("res://scripts/distribution_channel.gd")
## Where this model is on the hub.
const REPOSITORY := "DAViD_Depth_MNN"
var repository := REPOSITORY

var world_sites: Array = WORLD
var mainland_sites: Array = MAINLAND

func _init() -> void:
	directory = "user://portrait_models"
	rows.append({"slug": ID, "tiers": {"all": {"file": FILE, "bytes": BYTES, "sha256": SHA}}})

## Use the device region rather than a network lookup or the player's UI language.
## A language-only Simplified Chinese locale is common on headsets.
## The hub comes first, our own servers stand in: R2 abroad; on the mainland and in the PICO China store build Aliyun, then R2.
static func model_mirrors(locale: String, channel: String, world: Array, mainland: Array, repo: String) -> Array:
	var tag := locale.replace("-", "_").to_lower()
	var prefer_cdn := channel == "pico_cn_store" or "cn" in tag.split("_") or tag in ["zh", "zh_hans"]
	var order: Array = mainland + world if prefer_cdn else world
	var hubs: Array = HUB_MAINLAND if prefer_cdn else HUB
	return hubs.map(func(site: Array): return [site[0], site[1], site[2], str(site[3]) + repo + "/resolve/main/", true]) \
		+ order.map(func(site: Array): return [site[0], site[1], site[2], "/models/"])

func model_sites(locale: String, channel: String, repo: String = REPOSITORY) -> Array:
	return model_mirrors(locale, channel, world_sites, mainland_sites, repo)

func site_order() -> Array:
	if not sites.is_empty(): return super.site_order()
	return model_sites(OS.get_locale(), Channel.current(), repository)

## Debug speed checks must distinguish a mainland transfer from a fallback.
func _transfer(job: Dictionary, partial: String, held: int, site: Array) -> Dictionary:
	var started := Time.get_ticks_msec()
	var outcome := super._transfer(job, partial, held, site)
	if OS.is_debug_build():
		var provider := "CDN" if MAINLAND.any(func(origin): return origin[0] == site[0]) else ("R2" if WORLD.any(func(origin): return origin[0] == site[0]) else ("hub" if site.size() > 4 else "test"))
		var size := FileAccess.get_size(partial) if FileAccess.file_exists(partial) else 0
		print("[PORTRAIT_MODEL] site=%s offset=%d size=%d elapsed_ms=%d complete=%s" % [
			provider, held, size, Time.get_ticks_msec() - started, outcome.is_empty()])
	return outcome

func file_path() -> String:
	return ProjectSettings.globalize_path(directory).path_join(FILE)

func available(platform: Object) -> bool:
	return Methods.supports(platform, "photo_splat_detail") and (state() == READY or not site_order().is_empty())

func state() -> String:
	var active := str(states.get(ID, {}).get("state", ""))
	if active in [LOADING, QUEUED]: return LOADING
	if FileAccess.file_exists(file_path()) and FileAccess.get_size(file_path()) == BYTES: return READY
	return FAILED if active in [FAILED, WITHDRAWN] else ""

func start() -> bool:
	if state() == READY: return true
	if state() == LOADING: return false
	states.erase(ID)
	return request(ID, "all")

func invalidate() -> void:
	DirAccess.remove_absolute(file_path())
	states[ID] = {"state": FAILED}

func percent() -> int:
	return clampi(int(progress(ID)*100), 0, 99)

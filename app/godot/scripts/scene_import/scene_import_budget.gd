extends RefCounted
## Per-device limits for user-imported scenes. Starting values from the import plan;
## recalibrate against headset frame timings before the feature is exposed.
const LOW := "low"    # Quest 2, PICO Neo3, PICO 4
const HIGH := "high"  # Quest 3, PICO 4 Ultra

## A scene's own lights are kept, strongest first, rescaled and unshadowed (see the loader).
## `normal_maps`: read on every pixel of a whole room, so not on the older chips.
## The renderer draws each mesh again for every lamp that reaches it, hence the small caps: on
## Quest 3 a 676k-triangle cafe held 72 fps with two lamps and fell to 69 with four (2026-11-17).
const TIERS := {
	LOW: {"triangles": 300000, "batches": 100, "texture_bytes": 128 * 1024 * 1024,
		"texture_size": 1024, "sky_width": 4096, "lights": 1, "file_bytes": 256 * 1024 * 1024, "normal_maps": false,
		"light": {"cells": 30000, "rays": 32, "sun": 1024, "mirror": 32, "eye": 1.5}},
	HIGH: {"triangles": 800000, "batches": 200, "texture_bytes": 384 * 1024 * 1024,
		"texture_size": 2048, "sky_width": 4096, "lights": 2, "file_bytes": 768 * 1024 * 1024,
		"light": {"cells": 70000, "rays": 48, "sun": 2048, "mirror": 128, "eye": 1.5, "fine": true}},
}

## A scene is thinned and joined to come within its tier. What still goes over is shown all the same,
## up to this many times the limits: past that only a few frames a second would be left.
const BEARABLE := 5

static func bearable(limits: Dictionary) -> Dictionary:
	return limits.merged({"triangles": int(limits.triangles) * BEARABLE, "batches": int(limits.batches) * BEARABLE}, true)

static func limits(tier: String) -> Dictionary:
	return TIERS.get(tier, TIERS[LOW])

## Names of the limits a scene still exceeds, in a stable order.
static func exceeded(stats: Dictionary, tier: String) -> Array[String]:
	var limit := limits(tier)
	var over: Array[String] = []
	for key in ["triangles", "batches", "texture_bytes"]:
		if int(stats.get(key, 0)) > int(limit[key]): over.append(key)
	return over

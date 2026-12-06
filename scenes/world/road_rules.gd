class_name RoadRules
extends RefCounted
## How many lanes each road has per side (Bacolod rules, data/map/road_lanes.json):
## big avenues (Lacson-type) up to 3, most main roads 2, small streets 1.
## Used by the city (lane paint), the road graph and traffic (which lane to drive in).

const PATH := "res://data/map/road_lanes.json"

static var _rules: Dictionary = {}


static func rules() -> Dictionary:
	if _rules.is_empty():
		var parsed: Variant = null
		if FileAccess.file_exists(PATH):
			parsed = JSON.parse_string(FileAccess.get_file_as_string(PATH))
		_rules = parsed if parsed is Dictionary else {"class_max": {}, "class_default": {}, "names": {}, "segments": {}}
	return _rules


## Lanes per side for a road piece. `mid` = its middle point (for per-piece overrides in the data).
static func lanes_per_side(road_class: String, width: float, road_name: String = "", mid: Vector2 = Vector2.INF) -> int:
	var r := rules()
	var lanes := 1
	var widths: Dictionary = r.get("min_width_for", {"2": 9.0, "3": 16.0})
	if width >= float(widths.get("3", 16.0)):
		lanes = 3
	elif width >= float(widths.get("2", 9.0)):
		lanes = 2
	var defaults: Dictionary = r.get("class_default", {})
	if defaults.has(road_class):
		lanes = maxi(lanes, int(defaults[road_class]))
	var caps: Dictionary = r.get("class_max", {})
	lanes = mini(lanes, int(caps.get(road_class, 3)))
	var names: Dictionary = r.get("names", {})
	if road_name != "" and names.has(road_name):
		lanes = int(names[road_name])
	var pieces: Dictionary = r.get("segments", {})
	if mid != Vector2.INF and not pieces.is_empty():
		var key := "%d,%d" % [roundi(mid.x), roundi(mid.y)]
		if pieces.has(key):
			return clampi(int(pieces[key]), 1, 3)
	# never squeeze lanes thinner than a car (a narrow piece of a big street keeps fewer)
	var fit := maxi(1, floori(width / (2.0 * float(r.get("min_lane_width", 2.6)))))
	return clampi(mini(lanes, fit), 1, 3)


## Width of one lane on a road `width` meters wide with `lanes` per side.
static func lane_width(width: float, lanes: int) -> float:
	return width / (2.0 * maxi(lanes, 1))

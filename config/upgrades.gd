class_name Upgrades
extends RefCounted
## Bike upgrades sold at the Motor Shop: prices and effects live here so they're easy to tweak.
## GameState.upgrades = parts on the bike you ride now, e.g. {"engine": 2, "paint": 1}.
## A number is the option's position in the list below + 1 (0 / missing = stock).

const BASE_STORAGE := 4        # items that fit in the stock rear box
const REPAINT_ONLY := ["paint", "neon"]   # colors: pick any one, no order

const LIST: Array = [
	{"id": "engine", "name": "Engine", "options": [
		{"name": "Tuned engine", "price": 8000, "info": "+8% top speed, +10% pickup", "speed": 1.08, "accel": 1.10},
		{"name": "Racing engine", "price": 18000, "info": "+16% top speed, +20% pickup", "speed": 1.16, "accel": 1.20}]},
	{"id": "box", "name": "Top box", "options": [
		{"name": "Big top box", "price": 3500, "info": "carries 8 items (stock box: 4)", "storage": 8},
		{"name": "Jumbo top box", "price": 7500, "info": "carries 14 items", "storage": 14}]},
	{"id": "lights", "name": "Headlight", "options": [
		{"name": "LED headlight", "price": 2500, "info": "see farther at night", "range": 44.0, "angle": 38.0, "energy": 7.0},
		{"name": "Projector + fog lamps", "price": 6500, "info": "far and wide at night", "range": 60.0, "angle": 46.0, "energy": 9.0}]},
	{"id": "guard", "name": "Crash guard", "options": [
		{"name": "Steel crash guard", "price": 4000, "info": "30% less damage from hits"}]},
	{"id": "muffler", "name": "Muffler", "options": [
		{"name": "Chrome muffler", "price": 4500, "info": "looks only"}]},
	{"id": "visor", "name": "Visor", "options": [
		{"name": "Smoked visor", "price": 1800, "info": "looks only"}]},
	{"id": "neon", "name": "Neon lights", "options": [
		{"name": "Blue", "price": 3000, "color": "#2f8fff"},
		{"name": "Pink", "price": 3000, "color": "#ff3fb4"},
		{"name": "Green", "price": 3000, "color": "#39ff7a"}]},
	{"id": "paint", "name": "Custom paint", "options": [
		{"name": "Matte black", "price": 2500, "color": "#16171a"},
		{"name": "Gold", "price": 2500, "color": "#d4a017"},
		{"name": "Purple", "price": 2500, "color": "#6a3fb5"},
		{"name": "Orange", "price": 2500, "color": "#f26b1d"},
		{"name": "Sky blue", "price": 2500, "color": "#49b6e8"}]},
]


static func get_part(id: String) -> Dictionary:
	for part: Dictionary in LIST:
		if part["id"] == id:
			return part
	return {}


## The fitted option of a part, or {} when stock.
static func fitted(upgrades: Dictionary, id: String) -> Dictionary:
	var level := int(upgrades.get(id, 0))
	var options: Array = get_part(id).get("options", [])
	return options[level - 1] if level > 0 and level <= options.size() else {}


## How many items the motor's box holds right now.
static func storage_capacity() -> int:
	return int(fitted(GameState.upgrades, "box").get("storage", BASE_STORAGE))

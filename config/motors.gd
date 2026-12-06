class_name Motors
extends RefCounted
## The list of motorcycles you can buy or rent, with their stats.
## All brands and models are made up for the game (no real trademarks).
##
## top_speed_kmh  - max speed on flat road
## acceleration   - meters per second^2 (bigger = faster pickup)
## handling       - steering multiplier (1.0 = normal, bigger = turns tighter)
## tank_liters    - fuel tank size
## km_per_liter   - fuel efficiency (see Economy.FUEL_USE_MULTIPLIER)
## colors         - body color options (hex). First one is the default.
## style          - "classic" = old-school motorcycle (round speedometer), otherwise scooter-type
## model          - which 3D model: scooter, sport, maxi, underbone or classic
##                  (assets/vehicles/<model>.glb, made by tools/blender/make_bikes_lowpoly.py)

const DEFAULT_MOTOR_ID: String = "lakbay_pitik"

## Older saves used other ids.
const OLD_IDS := {
	"honda_navi": "lakbay_munti", "suzuki_smash": "sikad_kidlat", "honda_beat": "lakbay_pitik",
	"yamaha_mio_i125": "bughaw_sigla", "honda_click_125i": "lakbay_liksi", "yamaha_aerox": "bughaw_alon",
}

const LIST: Array = [
	{
		"id": "bayani_100", "name": "Bayani Classic 100", "price": 28000, "tier": "Classic", "style": "classic", "model": "classic",
		"top_speed_kmh": 80.0, "acceleration": 3.4, "handling": 1.05,
		"tank_liters": 9.0, "km_per_liter": 62.0,
		"colors": ["#7a1f1f", "#1f4d37", "#17171a"],
	},
	{
		"id": "kuwago_125", "name": "Kuwago Retro 125", "price": 32500, "tier": "Classic", "style": "classic", "model": "classic",
		"top_speed_kmh": 90.0, "acceleration": 3.6, "handling": 1.0,
		"tank_liters": 10.0, "km_per_liter": 55.0,
		"colors": ["#1c2f5e", "#b8862b", "#8c8f94"],
	},
	{
		"id": "lakbay_munti", "name": "Lakbay Munti", "price": 56900, "tier": "Starter", "model": "scooter",
		"top_speed_kmh": 85.0, "acceleration": 3.6, "handling": 1.15,
		"tank_liters": 3.5, "km_per_liter": 59.0,
		"colors": ["#d64545", "#3a7d44", "#f2f2f2"],
	},
	{
		"id": "sikad_kidlat", "name": "Sikad Kidlat FI", "price": 67400, "tier": "Starter", "model": "underbone",
		"top_speed_kmh": 100.0, "acceleration": 3.8, "handling": 1.0,
		"tank_liters": 4.3, "km_per_liter": 50.0,
		"colors": ["#1f4e9c", "#c62828", "#222222"],
	},
	{
		"id": "lakbay_pitik", "name": "Lakbay Pitik", "price": 72400, "tier": "Starter", "model": "scooter",
		"top_speed_kmh": 88.0, "acceleration": 3.7, "handling": 1.1,
		"tank_liters": 4.2, "km_per_liter": 60.0,
		"colors": ["#e63946", "#2a9d8f", "#f4f1de"],
	},
	{
		"id": "bughaw_sigla", "name": "Bughaw Sigla 125", "price": 77900, "tier": "Mid", "model": "sport",
		"top_speed_kmh": 98.0, "acceleration": 4.1, "handling": 1.05,
		"tank_liters": 4.2, "km_per_liter": 50.0,
		"colors": ["#3d5a80", "#ee6c4d", "#e0e0e0"],
	},
	{
		"id": "lakbay_liksi", "name": "Lakbay Liksi 125i", "price": 81900, "tier": "Mid", "model": "sport",
		"top_speed_kmh": 100.0, "acceleration": 4.3, "handling": 1.0,
		"tank_liters": 5.5, "km_per_liter": 53.0,
		"colors": ["#111111", "#b00020", "#0077b6"],
	},
	{
		"id": "bughaw_alon", "name": "Bughaw Alon 155", "price": 125900, "tier": "Dream", "model": "maxi",
		"top_speed_kmh": 120.0, "acceleration": 5.2, "handling": 0.95,
		"tank_liters": 5.5, "km_per_liter": 44.0,
		"colors": ["#1d3557", "#ffb703", "#6a040f"],
	},
]


## Returns the stats dictionary for a motor id (falls back to the first motor).
static func get_motor(id: String) -> Dictionary:
	for m: Dictionary in LIST:
		if m["id"] == id:
			return m
	return LIST[0]

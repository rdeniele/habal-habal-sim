class_name Homes
extends RefCounted
## Lot, house designs, furniture and garage prices (Phase 5). Tweak them here.

const LOT_PRICE := 40000
const LOT_HALF := 12.0          # the lot is 24 x 24 meters
const STEPS: Array = ["Foundation", "Walls", "Roof", "Rooms"]

const DESIGNS: Array = [
	{"id": "kubo", "name": "Bahay kubo", "prices": [14000, 26000, 22000, 18000],
		"size": Vector2(7, 6), "floors": 1, "wall": "#c49a55", "roof": "#8a6a2f", "flat": false},
	{"id": "concrete", "name": "Small concrete house", "prices": [70000, 120000, 90000, 70000],
		"size": Vector2(9, 7), "floors": 1, "wall": "#e8e1d3", "roof": "#a8433a", "flat": false},
	{"id": "twostory", "name": "Two-story house", "prices": [180000, 320000, 220000, 180000],
		"size": Vector2(10, 8), "floors": 2, "wall": "#d9c2a5", "roof": "#4e5d6c", "flat": false},
	{"id": "modern", "name": "Modern house", "prices": [360000, 650000, 420000, 370000],
		"size": Vector2(12, 9), "floors": 2, "wall": "#f3f3f1", "roof": "#2f3338", "flat": true},
]

## "parts": [size, position, color] boxes; the piece stands on y = 0 and faces +Z.
const FURNITURE: Array = [
	{"id": "chair", "name": "Chair", "price": 1200, "parts": [
		[Vector3(0.5, 0.45, 0.5), Vector3(0, 0.23, 0), "#8a5a34"], [Vector3(0.5, 0.55, 0.08), Vector3(0, 0.72, -0.21), "#8a5a34"]]},
	{"id": "table", "name": "Dining table", "price": 4500, "parts": [
		[Vector3(1.6, 0.08, 0.9), Vector3(0, 0.76, 0), "#a9743f"], [Vector3(1.4, 0.72, 0.1), Vector3(0, 0.36, 0), "#6b4226"]]},
	{"id": "bed", "name": "Bed", "price": 8000, "parts": [
		[Vector3(1.4, 0.45, 2.0), Vector3(0, 0.23, 0), "#6b4226"], [Vector3(1.32, 0.16, 1.9), Vector3(0, 0.53, 0), "#7fb7d9"],
		[Vector3(0.9, 0.12, 0.4), Vector3(0, 0.66, -0.7), "#ffffff"]]},
	{"id": "sofa", "name": "Sofa", "price": 12000, "parts": [
		[Vector3(1.9, 0.45, 0.85), Vector3(0, 0.23, 0), "#2a9d8f"], [Vector3(1.9, 0.55, 0.22), Vector3(0, 0.72, -0.31), "#23857a"]]},
	{"id": "cabinet", "name": "Cabinet", "price": 7000, "parts": [
		[Vector3(1.2, 1.9, 0.5), Vector3(0, 0.95, 0), "#7a4e2d"], [Vector3(0.04, 1.7, 0.02), Vector3(0, 0.95, 0.26), "#3d2a1a"]]},
	{"id": "tv", "name": "TV with stand", "price": 18000, "parts": [
		[Vector3(1.4, 0.45, 0.45), Vector3(0, 0.23, 0), "#4a3a2c"], [Vector3(1.2, 0.72, 0.08), Vector3(0, 0.82, 0), "#15171c"]]},
	{"id": "ref", "name": "Refrigerator", "price": 22000, "parts": [
		[Vector3(0.75, 1.75, 0.7), Vector3(0, 0.88, 0), "#d9dee3"], [Vector3(0.05, 0.5, 0.05), Vector3(0.26, 1.15, 0.37), "#6b7785"]]},
	{"id": "fan", "name": "Electric fan", "price": 1800, "parts": [
		[Vector3(0.4, 0.06, 0.4), Vector3(0, 0.03, 0), "#3a86ff"], [Vector3(0.06, 1.0, 0.06), Vector3(0, 0.55, 0), "#c9ced4"],
		[Vector3(0.45, 0.45, 0.14), Vector3(0, 1.18, 0), "#3a86ff"]]},
	{"id": "plant", "name": "Potted plant", "price": 600, "parts": [
		[Vector3(0.35, 0.35, 0.35), Vector3(0, 0.18, 0), "#b5652b"], [Vector3(0.55, 0.55, 0.55), Vector3(0, 0.62, 0), "#4f9a3c"]]},
]

# --- Garage milestones -------------------------------------------------------
const REPAIR_STATION_PRICE := 25000
const REPAIR_STATION_DISCOUNT := 0.5      # your own repairs cost half
const PARKING_PRICE := 15000
const DRIVER_PRICE := 55000               # a second-hand motor and papers for your driver
const DRIVER_INCOME_MIN := 300            # your share per day
const DRIVER_INCOME_MAX := 600


static func design(id: String) -> Dictionary:
	for d: Dictionary in DESIGNS:
		if d["id"] == id:
			return d
	return {}


static func furniture(id: String) -> Dictionary:
	for f: Dictionary in FURNITURE:
		if f["id"] == id:
			return f
	return {}


static func new_home() -> Dictionary:
	return {"lot": false, "design": "", "step": 0, "repair": false, "parking": false, "driver": false,
		"ordered": [], "inventory": [], "placed": []}

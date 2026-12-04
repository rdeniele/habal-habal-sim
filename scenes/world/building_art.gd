class_name BuildingArt
extends RefCounted
## Realistic facades for city buildings: the images in assets/buildings (original art from
## tools/make_building_art.py) stacked into one texture array, so every building is still one
## material (no extra draw calls).

const DIR := "res://assets/buildings/"
## Layer order. UPPER floors first, then GROUND floor homes and shops, then the church.
## (No sari-sari fronts here: the stores you can buy from are the stalls with the yellow name.)
const NAMES := ["upper_home", "upper_jalousie", "upper_office", "upper_balcony", "upper_capiz", "upper_plants",
	"ground_house", "ground_gate", "ground_porch", "ground_apartment", "ground_karinderia", "ground_hardware",
	"ground_vulcanizing", "ground_bakery", "ground_pharmacy", "ground_barber", "ground_laundry", "ground_ukay",
	"ground_print", "church"]
const UPPER := [0, 1, 2, 3, 4, 5]
## Homes (6-9) are listed more often: most of a street is homes, with different shops in between.
const GROUND := [6, 6, 6, 7, 7, 7, 8, 8, 8, 9, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18]
const CHURCH := 19


static func wall_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://scenes/world/building_art.gdshader")
	m.set_shader_parameter("art", _stack(""))
	m.set_shader_parameter("lights", _stack("_lit"))
	m.set_meta("max_energy", 1.2)
	return m


static func roof_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = ImageTexture.create_from_image(_image(DIR + "roof.png"))
	m.vertex_color_use_as_albedo = true
	m.roughness = 0.6
	m.metallic = 0.15
	return m


static func _image(path: String) -> Image:
	var img: Image = (load(path) as Texture2D).get_image()
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	img.generate_mipmaps()
	return img


static func _stack(suffix: String) -> Texture2DArray:
	var images: Array[Image] = []
	for n: String in NAMES:
		images.append(_image(DIR + n + suffix + ".png"))
	var t := Texture2DArray.new()
	t.create_from_images(images)
	return t

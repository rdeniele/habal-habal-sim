class_name UiStyle
extends RefCounted
## The shared look of the inventory, shops and option menus: near-black panels,
## yellow accents, an angled title tab. Icons are Phosphor Icons (assets/ui/icons).

const YELLOW := Color("#ffc21c")
const PANEL := Color(0.06, 0.07, 0.085, 0.95)
const CARD := Color(0.13, 0.145, 0.17, 0.96)
const CARD_HOVER := Color(0.19, 0.21, 0.24, 0.98)
const LINE := Color(1, 1, 1, 0.1)
const TEXT := Color("#f3f4f6")
const MUTED := Color("#9aa2ad")
const DARK := Color("#14161a")

const BLUR_SHADER := """shader_type canvas_item;
uniform sampler2D screen : hint_screen_texture, filter_linear_mipmap;
void fragment() {
	COLOR = vec4(textureLod(screen, SCREEN_UV, 2.6).rgb * 0.45, 1.0);
}"""


static func box(color: Color, radius: int = 12, margin: int = 12, border: Color = Color(0, 0, 0, 0), width: int = 0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(radius)
	sb.set_content_margin_all(margin)
	sb.border_color = border
	sb.set_border_width_all(width)
	return sb


## The blurred, darkened game behind a full-screen menu.
static func blur_behind(rect: ColorRect) -> void:
	var shader := Shader.new()
	shader.code = BLUR_SHADER
	var mat := ShaderMaterial.new()
	mat.shader = shader
	rect.material = mat


static func icon(icon_name: String, size: int, color: Color = TEXT) -> TextureRect:
	var t := TextureRect.new()
	t.texture = load("res://assets/ui/icons/%s.svg" % icon_name)
	t.custom_minimum_size = Vector2(size, size)
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	t.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	t.modulate = color
	return t


static func label(parent: Control, text: String, size: int, color: Color = TEXT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	parent.add_child(l)
	return l


## The slanted tab with an icon, an italic title and a yellow line under it.
## Returns the title label.
static func title_tab(parent: Control, icon_name: String, text: String) -> Label:
	var tab := PanelContainer.new()
	var sb := box(PANEL, 4, 10, YELLOW, 0)
	sb.skew = Vector2(0.18, 0)
	sb.border_width_bottom = 3
	sb.content_margin_left = 22
	sb.content_margin_right = 34
	tab.add_theme_stylebox_override("panel", sb)
	tab.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	parent.add_child(tab)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	tab.add_child(row)
	row.add_child(icon(icon_name, 34, YELLOW))
	var title := label(row, text, 28)
	var italic := FontVariation.new()
	italic.base_font = ThemeDB.fallback_font
	italic.variation_transform = Transform2D(Vector2(1, 0), Vector2(0.22, 1), Vector2.ZERO)
	italic.variation_embolden = 0.6
	title.add_theme_font_override("font", italic)
	return title


## primary = the big yellow button; otherwise a dark card button.
static func button(parent: Control, text: String, primary: bool = false, icon_name: String = "") -> Button:
	var b := Button.new()
	b.text = text
	style_button(b, primary)
	if icon_name != "":
		b.icon = load("res://assets/ui/icons/%s.svg" % icon_name)
		b.add_theme_constant_override("icon_max_width", 20)
		b.add_theme_constant_override("h_separation", 8)
	parent.add_child(b)
	return b


static func style_button(b: Button, primary: bool = false) -> void:
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size.y = maxf(b.custom_minimum_size.y, 38.0)
	var ink := DARK if primary else TEXT
	for k: String in ["font_color", "font_hover_color", "font_pressed_color", "icon_normal_color",
			"icon_hover_color", "icon_pressed_color"]:
		b.add_theme_color_override(k, ink)
	b.add_theme_color_override("font_disabled_color", Color(1, 1, 1, 0.35))
	b.add_theme_color_override("icon_disabled_color", Color(1, 1, 1, 0.35))
	var normal := YELLOW if primary else CARD
	b.add_theme_stylebox_override("normal", box(normal, 9, 9, LINE, 0 if primary else 1))
	b.add_theme_stylebox_override("hover", box(normal.lightened(0.15) if primary else CARD_HOVER, 9, 9, YELLOW, 1))
	b.add_theme_stylebox_override("pressed", box(normal.darkened(0.15), 9, 9, YELLOW, 1))
	b.add_theme_stylebox_override("disabled", box(Color(0.16, 0.17, 0.19, 0.85), 9, 9))

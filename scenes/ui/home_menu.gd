class_name HomeMenu
extends ColorRect
## A simple list menu for your lot, garage and the mall's furniture counter.

signal chosen(action: String)

var _title: Label
var _icon: TextureRect
var _subtitle: Label
var _rows: VBoxContainer


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	UiStyle.blur_behind(self)
	visible = false
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(640, 0)
	panel.add_theme_stylebox_override("panel", UiStyle.box(UiStyle.PANEL, 16, 20, UiStyle.LINE, 1))
	center.add_child(panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 10)
	panel.add_child(col)
	_title = UiStyle.title_tab(col, "house-line", "")
	_icon = _title.get_parent().get_child(0)
	_subtitle = Label.new()
	_subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_subtitle)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 380)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	col.add_child(scroll)
	_rows = VBoxContainer.new()
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_rows)
	UiStyle.button(col, "Close  [Esc]", false, "x").pressed.connect(close_menu)


## rows: [{"text": String, "action": String ("" = just a line), "enabled": bool}]
## Rows about furniture ("order:id", "place:id") get a picture of it.
func open_menu(title: String, subtitle: String, rows: Array) -> void:
	_title.text = title
	_icon.texture = load("res://assets/ui/icons/%s.svg" % ("armchair" if title == "Furniture" else "house-line"))
	_subtitle.text = subtitle
	for c in _rows.get_children():
		_rows.remove_child(c)
		c.queue_free()
	for row: Dictionary in rows:
		var action := str(row.get("action", ""))
		if action == "":
			var line := Label.new()
			line.text = str(row["text"])
			_rows.add_child(line)
			continue
		var b := Button.new()
		b.text = str(row["text"])
		UiStyle.style_button(b)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		var parts := action.split(":")
		if parts[0] in ["order", "place", "hplace", "hbuy"]:
			b.custom_minimum_size.y = 62
			b.text = "                    " + b.text   # room for the picture
			var picture := ModelThumb.make("furniture:" + parts[1], Vector2(70, 54))
			picture.position = Vector2(6, 4)
			picture.size = Vector2(70, 54)
			b.add_child(picture)
		b.disabled = not bool(row.get("enabled", true))
		b.pressed.connect(func() -> void: chosen.emit(action))
		_rows.add_child(b)
	visible = true


func close_menu() -> void:
	visible = false


func _unhandled_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("pause"):
		get_viewport().set_input_as_handled()
		close_menu()

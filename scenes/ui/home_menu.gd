class_name HomeMenu
extends ColorRect
## A simple list menu for your lot, garage and the mall's furniture counter.

signal chosen(action: String)

var _title: Label
var _subtitle: Label
var _rows: VBoxContainer


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	color = Color(0, 0, 0, 0.5)
	visible = false
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(640, 0)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#2b3644")
	sb.set_corner_radius_all(18)
	sb.set_content_margin_all(20)
	panel.add_theme_stylebox_override("panel", sb)
	center.add_child(panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 10)
	panel.add_child(col)
	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 24)
	col.add_child(_title)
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
	var close := Button.new()
	close.text = "Close  [Esc]"
	close.focus_mode = Control.FOCUS_NONE
	close.pressed.connect(close_menu)
	col.add_child(close)


## rows: [{"text": String, "action": String ("" = just a line), "enabled": bool}]
func open_menu(title: String, subtitle: String, rows: Array) -> void:
	_title.text = title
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
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size.y = 34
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

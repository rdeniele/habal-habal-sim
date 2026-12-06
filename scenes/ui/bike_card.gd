class_name BikeCard
extends ColorRect
## The card you see when you press E at a bike in the Motor Shop showroom:
## a picture, the name, price and stats, a color to pick, and Bakal (Buy).
## If you don't have enough money it says "Kulang ang kwarta" instead.
## Only shows the choice; the game pays and delivers the bike (game.gd `_buy_bike`).

signal buy(motor_id: String, color_index: int)
signal closed

var motor_id := ""
var color_index := 0
var _money := 0
var _note := ""
var _body: VBoxContainer


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	UiStyle.blur_behind(self)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(560, 0)
	panel.add_theme_stylebox_override("panel", UiStyle.box(UiStyle.PANEL, 16, 20))
	center.add_child(panel)
	_body = VBoxContainer.new()
	_body.add_theme_constant_override("separation", 10)
	panel.add_child(_body)


## `note`: a line under the price (e.g. where the bike will go after you buy it).
func open_card(id: String, money: int, note: String = "") -> void:
	motor_id = id
	color_index = 0
	_money = money
	_note = note
	_rebuild()
	visible = true


func close_card() -> void:
	if visible:
		visible = false
		closed.emit()


func can_afford() -> bool:
	return _money >= int(Motors.get_motor(motor_id)["price"])


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("pause"):
		get_viewport().set_input_as_handled()
		close_card()


func _rebuild() -> void:
	for c in _body.get_children():
		_body.remove_child(c)
		c.queue_free()
	var m := Motors.get_motor(motor_id)
	var colors: Array = m["colors"]
	UiStyle.title_tab(_body, "motorcycle", str(m["name"]))
	UiStyle.label(_body, "%s  ·  %s" % [str(m["tier"]).to_upper(), "Classic" if str(m.get("style", "")) == "classic" else "Scooter"],
		13, UiStyle.YELLOW)

	var pic := ModelThumb.make("motor:%s:%s" % [motor_id, colors[color_index]], Vector2(520, 230))
	_body.add_child(pic)

	# color swatches
	var swatches := HBoxContainer.new()
	swatches.add_theme_constant_override("separation", 8)
	swatches.alignment = BoxContainer.ALIGNMENT_CENTER
	_body.add_child(swatches)
	for i in colors.size():
		var sw := Button.new()
		sw.custom_minimum_size = Vector2(34, 24)
		sw.focus_mode = Control.FOCUS_NONE
		var sb := UiStyle.box(Color(str(colors[i])), 6, 0)
		if i == color_index:
			sb.border_color = UiStyle.YELLOW
			sb.set_border_width_all(3)
		for st: String in ["normal", "hover", "pressed"]:
			sw.add_theme_stylebox_override(st, sb)
		var idx := i
		sw.pressed.connect(func() -> void:
			color_index = idx
			_rebuild())
		swatches.add_child(sw)

	# stats as bars (0..1 between the slowest and the best bike in the shop)
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 6)
	_body.add_child(grid)
	_stat(grid, "Kadasigon (Top speed)", "%d km/h" % int(m["top_speed_kmh"]), _rank("top_speed_kmh", m))
	_stat(grid, "Arangkada (Pickup)", "%.1f" % float(m["acceleration"]), _rank("acceleration", m))
	_stat(grid, "Liko (Handling)", "%.2f" % float(m["handling"]), _rank("handling", m))
	_stat(grid, "Tangke (Tank)", "%.1f L" % float(m["tank_liters"]), _rank("tank_liters", m))
	_stat(grid, "Gasolina (Fuel use)", "%d km/L" % int(m["km_per_liter"]), _rank("km_per_liter", m))

	# price, and what happens next
	var price := int(m["price"])
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	_body.add_child(row)
	var price_col := VBoxContainer.new()
	price_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(price_col)
	UiStyle.label(price_col, Economy.format_peso(price), 28, UiStyle.TEXT)
	if can_afford():
		if _note != "":
			UiStyle.label(price_col, _note, 13, UiStyle.MUTED)
	else:
		UiStyle.label(price_col, "Kulang ang kwarta! (Not enough money: %s short)" % Economy.format_peso(price - _money),
			14, Color("#ff6b6b"))
	var back := UiStyle.button(row, "Balik  (Back)")
	back.custom_minimum_size.x = 130
	back.pressed.connect(close_card)
	var buy_btn := UiStyle.button(row, "Bakal  (Buy)", true, "check")
	buy_btn.custom_minimum_size.x = 150
	buy_btn.disabled = not can_afford()
	buy_btn.pressed.connect(func() -> void: buy.emit(motor_id, color_index))


func _stat(grid: GridContainer, title: String, value: String, amount: float) -> void:
	var name_l := UiStyle.label(grid, title, 14, UiStyle.MUTED)
	name_l.custom_minimum_size.x = 190
	var bar := ProgressBar.new()
	bar.custom_minimum_size = Vector2(200, 12)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.show_percentage = false
	bar.max_value = 1.0
	bar.step = 0.0
	bar.value = clampf(0.15 + amount * 0.85, 0.0, 1.0)
	bar.add_theme_stylebox_override("background", UiStyle.box(UiStyle.CARD, 6, 0))
	bar.add_theme_stylebox_override("fill", UiStyle.box(UiStyle.YELLOW, 6, 0))
	grid.add_child(bar)
	UiStyle.label(grid, value, 14, UiStyle.TEXT)


## Where this bike's stat sits between the lowest and highest in the shop (0..1).
static func _rank(key: String, m: Dictionary) -> float:
	var lo := INF
	var hi := -INF
	for other: Dictionary in Motors.LIST:
		lo = minf(lo, float(other[key]))
		hi = maxf(hi, float(other[key]))
	return 0.5 if hi <= lo else (float(m[key]) - lo) / (hi - lo)

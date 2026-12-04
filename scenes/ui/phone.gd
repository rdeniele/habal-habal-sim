class_name Phone
extends PanelContainer
## Your smartphone: a home screen with apps. "Sakay" is the rider app (our own fictional
## ride-hailing brand, with your suki inside); plus Maps, Tracker, News and Challenges.
## Slides in from the right. Two ways it can be open:
##   - "peek": pops up by itself for a new booking; mouse stays locked (use keys 1 / 2)
##   - focused: opened with Tab; mouse is free so you can click buttons
## The BookingSystem tells the Sakay app what to show; the phone sends back button presses.

signal online_toggled(go_online: bool)
signal accept_pressed
signal decline_pressed
signal cancel_pressed
signal last_ride_pressed
signal break_pressed
signal tracker_pressed
signal suki_pressed
signal news_pressed
signal challenges_pressed

const W := 320.0
const H := 620.0
## [app id, name under the icon, icon color]
const APPS := [["sakay", "Sakay", "#14a39a"], ["maps", "Maps", "#2e9e55"], ["tracker", "Tracker", "#e8862e"],
	["news", "Balita", "#3a78d8"], ["challenges", "Challenges", "#8338ec"]]
const TEAL := Color("#14a39a")
const TEAL_DARK := Color("#0e7c75")
const INK := Color("#1d2733")
const MUTED := Color("#6b7785")
const SCREEN_BG := Color("#f4f7f9")
const GREEN := Color("#2ecc71")
const ORANGE := Color("#ff8c42")
const RED := Color("#ef476f")

var app := "home"        # "home", "sakay", "maps" or "info" (News / Challenges pages)
var map: Minimap         # the Maps app: free riding
var ride_map: Minimap    # inside Sakay: the way to your passenger / drop-off
signal big_map_pressed
var is_open := false
var has_mouse := false   # opened with Tab (mouse visible)

var _slide := 0.0        # 0 = hidden, 1 = shown
var _side_gap := 24.0    # space between the phone and the right edge of the screen
var docked := false      # true = in the motor's holder, drawn on its 3D screen
var _tween: Tween
var _online := false
var _status_pill: Label
var _toggle_btn: Button
var _last_ride_btn: Button
var _break_btn: Button
var _earn_label: Label
var _rides_label: Label
var _rating_label: Label
var _content: VBoxContainer
var _timer_bar: ProgressBar
var _detail_label: Label
var _scroll: ScrollContainer
var _body: VBoxContainer
var _pages := {}          # app id -> its page
var _header: PanelContainer
var _header_style: StyleBoxFlat
var _header_title: Label
var _time_label: Label
var _day_label: Label
var _home_time: Label
var _home_day: Label
var _info_title: Label
var _maps_hint: Label
var _info_body: Label


func _ready() -> void:
	# Anchor to the right edge, vertically centered (a bit above center).
	anchor_left = 1.0
	anchor_right = 1.0
	anchor_top = 0.5
	anchor_bottom = 0.5
	offset_top = -H * 0.5 - 20.0
	offset_bottom = H * 0.5 - 20.0
	custom_minimum_size = Vector2(W, H)
	_apply_slide(0.0)
	mouse_filter = Control.MOUSE_FILTER_STOP

	# Phone body (dark bezel)
	var bezel := _box(Color("#111418"), 38, 9)
	bezel.border_color = Color("#3a4048")
	bezel.set_border_width_all(2)
	add_theme_stylebox_override("panel", bezel)
	var screen := PanelContainer.new()
	screen.add_theme_stylebox_override("panel", _box(SCREEN_BG, 30, 0))
	add_child(screen)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 0)
	screen.add_child(col)

	_build_status_bar(col)
	_build_header(col)

	# the open app, scrollable with the mouse wheel
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.follow_focus = true
	col.add_child(_scroll)
	var body_margin := MarginContainer.new()
	for side: String in ["left", "right", "top", "bottom"]:
		body_margin.add_theme_constant_override("margin_" + side, 14)
	body_margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(body_margin)
	var pages := VBoxContainer.new()
	body_margin.add_child(pages)

	_build_home(pages)
	_build_sakay(pages)
	_build_maps(pages)
	_build_info(pages)

	# Home button, like the bar at the bottom of a real phone
	var home := _button(col, "▬▬▬", Color("#c9d1da"))
	home.custom_minimum_size = Vector2(130, 24)
	home.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	home.add_theme_font_size_override("font_size", 9)
	home.tooltip_text = "Home"
	home.pressed.connect(func() -> void: open_app("home"))
	var pad := Control.new()
	pad.custom_minimum_size.y = 6
	col.add_child(pad)

	set_online(false)
	show_message("You're offline", "Go online to start getting bookings from passengers around Bacolod.")
	open_app("home")


func _build_status_bar(col: VBoxContainer) -> void:
	var bar := PanelContainer.new()
	var style := _box(Color("#0c1116"), 0, 4)
	style.corner_radius_top_left = 30
	style.corner_radius_top_right = 30
	style.content_margin_left = 22
	style.content_margin_right = 22
	bar.add_theme_stylebox_override("panel", style)
	col.add_child(bar)
	var row := HBoxContainer.new()
	bar.add_child(row)
	_time_label = _label(row, "7:00 AM", 12, Color.WHITE)
	_spacer_h(row)
	# camera dot in the middle
	var lens := Panel.new()
	lens.custom_minimum_size = Vector2(12, 12)
	lens.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	lens.add_theme_stylebox_override("panel", _box(Color("#232b35"), 6, 0))
	row.add_child(lens)
	_spacer_h(row)
	_day_label = _label(row, "Day 1", 12, Color.WHITE)


## The colored title bar of the open app (hidden on the home screen).
func _build_header(col: VBoxContainer) -> void:
	_header = PanelContainer.new()
	_header_style = _box(TEAL, 0, 10)
	_header.add_theme_stylebox_override("panel", _header_style)
	col.add_child(_header)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	_header.add_child(row)
	var back := _button(row, "‹", Color(0, 0, 0, 0.18))
	back.custom_minimum_size = Vector2(34, 32)
	back.pressed.connect(func() -> void: open_app("home"))
	_header_title = _label(row, "sakay", 22, Color.WHITE)
	_spacer_h(row)
	_status_pill = _label(row, " OFFLINE ", 13, Color.WHITE)
	_status_pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER


func _build_home(pages: VBoxContainer) -> void:
	var page := _page(pages, "home")
	_home_time = _label(page, "7:00", 44, INK)
	_home_time.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_home_day = _label(page, "Day 1 · Bacolod City", 13, MUTED)
	_home_day.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var gap := Control.new()
	gap.custom_minimum_size.y = 18
	page.add_child(gap)
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 20)
	grid.add_theme_constant_override("v_separation", 16)
	grid.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	page.add_child(grid)
	for entry: Array in APPS:
		var cell := VBoxContainer.new()
		cell.add_theme_constant_override("separation", 4)
		grid.add_child(cell)
		var icon := _button(cell, "", Color(str(entry[2])))
		icon.custom_minimum_size = Vector2(68, 68)
		var id: String = entry[0]
		icon.draw.connect(_draw_icon.bind(icon, id))
		icon.pressed.connect(_on_app_icon.bind(id))
		var label := _label(cell, entry[1], 12, INK)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER


func _build_sakay(pages: VBoxContainer) -> void:
	var body := _page(pages, "sakay")
	_body = body
	_toggle_btn = _button(body, "GO ONLINE", TEAL)
	_toggle_btn.custom_minimum_size.y = 46
	_toggle_btn.pressed.connect(func() -> void: online_toggled.emit(not _online))
	_last_ride_btn = _button(body, "LAST RIDE  (end the day near home)", Color("#8338ec"))
	_last_ride_btn.add_theme_font_size_override("font_size", 13)
	_last_ride_btn.pressed.connect(func() -> void: last_ride_pressed.emit())
	_last_ride_btn.visible = false
	_break_btn = _button(body, "TAKE A BREAK  (eat, drink, rest)", Color("#f4a261"))
	_break_btn.add_theme_font_size_override("font_size", 13)
	_break_btn.pressed.connect(func() -> void: break_pressed.emit())
	_break_btn.visible = false

	var stats := HBoxContainer.new()
	stats.add_theme_constant_override("separation", 8)
	body.add_child(stats)
	_earn_label = _stat_card(stats, "TODAY")
	_rides_label = _stat_card(stats, "RIDES")
	_rating_label = _stat_card(stats, "RATING")

	ride_map = Minimap.new()
	ride_map.custom_minimum_size = Vector2(W - 50.0, 230)
	ride_map.meters_across = 300.0
	ride_map.visible = false
	body.add_child(ride_map)

	_content = VBoxContainer.new()
	_content.add_theme_constant_override("separation", 6)
	_content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(_content)

	var suki := _button(body, "MGA SUKI  (your regulars)", TEAL_DARK)
	suki.pressed.connect(func() -> void: suki_pressed.emit())
	var hint := _label(body, "Tab  phone  ·  1 accept  ·  2 decline", 11, MUTED)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER


func _build_maps(pages: VBoxContainer) -> void:
	var page := _page(pages, "maps")
	map = Minimap.new()
	map.custom_minimum_size = Vector2(W - 50.0, 390)
	map.meters_across = 420.0
	page.add_child(map)
	var big := _button(page, "BIG MAP  (drop a pin)", Color("#2e9e55"))
	big.pressed.connect(func() -> void: big_map_pressed.emit())
	_maps_hint = _label(page, "For free riding", 11, MUTED)
	_maps_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER


func _build_info(pages: VBoxContainer) -> void:
	var page := _page(pages, "info")
	_info_title = _wrap_label(page, "", 19, INK)
	_info_body = _wrap_label(page, "", 14, MUTED)


func _page(parent: Control, id: String) -> VBoxContainer:
	var page := VBoxContainer.new()
	page.add_theme_constant_override("separation", 10)
	page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(page)
	_pages[id] = page
	return page


# --- Apps --------------------------------------------------------------------

func _on_app_icon(id: String) -> void:
	match id:
		"tracker":
			tracker_pressed.emit()
		"news":
			news_pressed.emit()
		"challenges":
			challenges_pressed.emit()
		_:
			open_app(id)


func open_app(id: String) -> void:
	app = id
	for key: String in _pages:
		(_pages[key] as Control).visible = key == id
	_header.visible = id != "home"
	_status_pill.visible = id == "sakay"
	if id == "sakay":
		_set_header("sakay rider", TEAL)
	elif id == "maps":
		_set_header("Maps", Color("#2e9e55"))
	_scroll.scroll_vertical = 0
	if id == "sakay":
		_show_new_content()


## A reading page for the News and Challenges apps.
func show_app(name_of_app: String, color: Color, title: String, body: String) -> void:
	_info_title.text = title
	_info_body.text = body
	open_app("info")
	_set_header(name_of_app, color)


func _set_header(text: String, color: Color) -> void:
	_header_title.text = text
	_header_style.bg_color = color


## Show the booking map in Sakay while a ride is running.
func set_ride_map(on: bool) -> void:
	ride_map.visible = on
	_maps_hint.text = "Your booking route is in the Sakay app" if on else "For free riding"


func set_clock(day: int, time_text: String) -> void:
	_time_label.text = time_text
	_day_label.text = "Day %d" % day
	_home_time.text = time_text
	_home_day.text = "Day %d · Bacolod City" % day


## Simple drawn icons (no image files).
func _draw_icon(icon: Button, id: String) -> void:
	var c := icon.size * 0.5
	var white := Color.WHITE
	match id:
		"sakay":   # a helmet
			icon.draw_circle(c + Vector2(0, -2), 19.0, white)
			icon.draw_rect(Rect2(c + Vector2(-1, -9), Vector2(21, 11)), Color("#0e4f4a"))
			icon.draw_rect(Rect2(c + Vector2(-19, 8), Vector2(38, 8)), white)
		"maps":    # a map pin
			icon.draw_colored_polygon(PackedVector2Array([c + Vector2(-13, -3), c + Vector2(13, -3), c + Vector2(0, 22)]), white)
			icon.draw_circle(c + Vector2(0, -7), 14.0, white)
			icon.draw_circle(c + Vector2(0, -7), 5.5, Color("#2e9e55"))
		"tracker":  # a target
			for r: float in [19.0, 10.0]:
				icon.draw_arc(c, r, 0.0, TAU, 32, white, 3.5, true)
			icon.draw_circle(c, 3.5, white)
		"news":    # a newspaper
			icon.draw_rect(Rect2(c + Vector2(-18, -17), Vector2(36, 34)), white)
			icon.draw_rect(Rect2(c + Vector2(-13, -12), Vector2(26, 8)), Color("#3a78d8"))
			for y: float in [1.0, 7.0, 12.0]:
				icon.draw_rect(Rect2(c + Vector2(-13, y), Vector2(26, 2.5)), Color("#3a78d8"))
		"challenges":  # a trophy
			icon.draw_colored_polygon(PackedVector2Array([c + Vector2(-14, -17), c + Vector2(14, -17), c + Vector2(8, 3), c + Vector2(-8, 3)]), white)
			icon.draw_rect(Rect2(c + Vector2(-3, 3), Vector2(6, 9)), white)
			icon.draw_rect(Rect2(c + Vector2(-11, 12), Vector2(22, 5)), white)


# --- Scrolling ---------------------------------------------------------------

const SCROLL_STEP := 60

## While the phone only "peeked" (mouse locked) the wheel still scrolls it.
func _unhandled_input(event: InputEvent) -> void:
	if not is_open or has_mouse or not (event is InputEventMouseButton) or not event.pressed:
		return
	var button: int = (event as InputEventMouseButton).button_index
	if button == MOUSE_BUTTON_WHEEL_DOWN or button == MOUSE_BUTTON_WHEEL_UP:
		scroll_by(SCROLL_STEP if button == MOUSE_BUTTON_WHEEL_DOWN else -SCROLL_STEP)
		get_viewport().set_input_as_handled()


func scroll_by(pixels: int) -> void:
	_scroll.scroll_vertical += pixels


## A new screen: if it's too tall, scroll down far enough to show it.
func _show_new_content() -> void:
	if not is_inside_tree():
		return
	await get_tree().process_frame
	await get_tree().process_frame   # let the labels wrap and get their height
	if app != "sakay":
		return
	var bar := _scroll.get_v_scroll_bar()
	var hidden := maxf(0.0, bar.max_value - bar.page)
	var top: float = _content.global_position.y - (_scroll.get_child(0) as Control).global_position.y
	_scroll.scroll_vertical = int(minf(top, hidden))


# --- Opening / closing -------------------------------------------------------

## Slide in. `with_mouse` = the player wants to click (opened with Tab).
func open(with_mouse: bool) -> void:
	has_mouse = with_mouse
	if is_open:
		return
	is_open = true
	if docked:
		visible = true
		_slide = 1.0
		return
	_animate(1.0)


func close() -> void:
	has_mouse = false
	if not is_open:
		return
	is_open = false
	if docked:
		visible = false
		_slide = 0.0
		return
	_animate(0.0)


func _animate(to: float) -> void:
	if _tween != null:
		_tween.kill()
	_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tween.tween_method(_apply_slide, _slide, to, 0.25)


func _apply_slide(v: float) -> void:
	_slide = v
	if docked:
		return
	# Hidden: just off the right edge. Shown: _side_gap from the right edge.
	offset_left = lerpf(20.0, -W - _side_gap, v)
	offset_right = offset_left + W


func set_side_gap(gap: float) -> void:
	if gap != _side_gap:
		_side_gap = gap
		_apply_slide(_slide)


## Move the phone into `holder_screen` (the motor's holder) or back onto `screen_layer`.
func set_docked(on: bool, holder_screen: Node, screen_layer: Node, screen_index: int) -> void:
	if on == docked:
		return
	docked = on
	if _tween != null:
		_tween.kill()
	reparent(holder_screen if on else screen_layer, false)
	if on:
		set_anchors_preset(Control.PRESET_TOP_LEFT)
		position = Vector2.ZERO
		size = Vector2(W, H)
		visible = is_open
	else:
		screen_layer.move_child(self, screen_index)
		anchor_left = 1.0
		anchor_right = 1.0
		anchor_top = 0.5
		anchor_bottom = 0.5
		offset_top = -H * 0.5 - 20.0
		offset_bottom = H * 0.5 - 20.0
		visible = true
		_apply_slide(1.0 if is_open else 0.0)


# --- What the app shows ------------------------------------------------------

func set_online(on: bool) -> void:
	_online = on
	_toggle_btn.text = "GO OFFLINE" if on else "GO ONLINE"
	_set_button_color(_toggle_btn, Color("#5c6773") if on else TEAL)
	_status_pill.text = " ● ONLINE " if on else " OFFLINE "
	_status_pill.add_theme_color_override("font_color", Color("#c8ffd9") if on else Color(1, 1, 1, 0.7))


## Show the Last Ride button while online; grey it out once it's switched on.
func set_last_ride_state(online: bool, active: bool) -> void:
	_last_ride_btn.visible = online
	_last_ride_btn.disabled = active
	_last_ride_btn.text = "LAST RIDE ON  ·  next trip ends near home" if active else "LAST RIDE  (end the day near home)"


## Break button: shown while online; "END BREAK" while on break; disabled during a trip.
func set_break_state(online: bool, on_break: bool, can_toggle: bool) -> void:
	_break_btn.visible = online
	_break_btn.disabled = not can_toggle
	_break_btn.text = "END BREAK  · back to work" if on_break else "TAKE A BREAK  (eat, drink, rest)"


func set_status_text(text: String) -> void:
	_status_pill.text = text


func set_toggle_enabled(enabled: bool) -> void:
	_toggle_btn.disabled = not enabled


func set_stats(earnings: int, rides: int, rating: float) -> void:
	_earn_label.text = Economy.format_peso(earnings)
	_rides_label.text = str(rides)
	_rating_label.text = "★ %.2f" % rating


func show_message(title: String, body: String) -> void:
	_clear()
	_label(_content, title, 20, INK)
	_wrap_label(_content, body, 14, MUTED)


## A new booking request card. `req` comes from BookingSystem.
func show_request(req: Dictionary) -> void:
	open_app("sakay")   # a booking always brings the rider app to the front
	_clear()
	var tag := _label(_content, " PERSONAL REQUEST " if bool(req.get("personal", false)) else " NEW BOOKING ", 12, Color.WHITE)
	tag.add_theme_stylebox_override("normal", _box(ORANGE, 6, 2))
	tag.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN

	var who := HBoxContainer.new()
	_content.add_child(who)
	_label(who, str(req["name"]), 22, INK)
	_spacer_h(who)
	_label(who, "★ %.1f" % float(req["rating"]), 16, Color("#e0a800"))

	_wrap_label(_content, "● Pickup: %s  (%s away)" % [req["pickup"]["label"], _dist(req["pickup_m"])], 14, Color("#1e8f4e"))
	_wrap_label(_content, "● Drop-off: %s" % req["dropoff"]["label"], 14, Color("#d9601a"))

	var fare_row := HBoxContainer.new()
	_wrap_label(_content, str(req["pace_label"]), 14, INK)
	_content.add_child(fare_row)
	_label(fare_row, Economy.format_peso(int(req["fare"])), 30, INK)
	var trip := _label(fare_row, "   %s trip" % _dist(req["trip_m"]), 14, MUTED)
	trip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if bool(req["surge"]):
		var surge := _label(fare_row, " SURGE ", 11, Color.WHITE)
		surge.add_theme_stylebox_override("normal", _box(RED, 6, 2))
		surge.size_flags_vertical = Control.SIZE_SHRINK_CENTER

	var job: Dictionary = req.get("job", {})
	if job.has("tag"):
		var chip := _label(_content, " %s " % job["tag"], 12, Color.WHITE)
		chip.add_theme_stylebox_override("normal", _box(Color("#8338ec"), 6, 2))
		chip.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		_wrap_label(_content, str(job["note"]), 13, MUTED)

	_timer_bar = ProgressBar.new()
	_timer_bar.show_percentage = false
	_timer_bar.custom_minimum_size.y = 8
	_timer_bar.max_value = 1.0
	_timer_bar.value = 1.0
	_timer_bar.add_theme_stylebox_override("background", _box(Color(0, 0, 0, 0.08), 4, 0))
	_timer_bar.add_theme_stylebox_override("fill", _box(ORANGE, 4, 0))
	_content.add_child(_timer_bar)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 8)
	_content.add_child(buttons)
	var decline := _button(buttons, "Decline  [2]", Color("#9aa5b1"))
	decline.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	decline.pressed.connect(func() -> void: decline_pressed.emit())
	var accept := _button(buttons, "Accept  [1]", GREEN)
	accept.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	accept.pressed.connect(func() -> void: accept_pressed.emit())


func update_request_timer(ratio: float) -> void:
	if _timer_bar != null and is_instance_valid(_timer_bar):
		_timer_bar.value = ratio


## Active trip screen. `rows` are extra info lines.
func show_trip(title: String, rows: Array, can_cancel: bool) -> void:
	_clear()
	_label(_content, title, 20, INK)
	for r in rows:
		_wrap_label(_content, str(r), 14, MUTED)
	_detail_label = _label(_content, "", 26, TEAL_DARK)
	if can_cancel:
		var cancel := _button(_content, "Cancel trip", Color("#9aa5b1"))
		cancel.pressed.connect(func() -> void: cancel_pressed.emit())


## Live line on the trip screen (distance left, etc.)
func set_trip_detail(text: String) -> void:
	if _detail_label != null and is_instance_valid(_detail_label):
		_detail_label.text = text


# --- Small UI builders -------------------------------------------------------

func _clear() -> void:
	for c in _content.get_children():
		_content.remove_child(c)
		c.queue_free()
	_timer_bar = null
	_detail_label = null
	_show_new_content()


func _dist(meters: Variant) -> String:
	var m := float(meters)
	return "%d m" % int(m) if m < 1000.0 else "%.1f km" % (m / 1000.0)


func _box(color: Color, radius: int, margin: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(radius)
	sb.set_content_margin_all(margin)
	return sb


func _label(parent: Control, text: String, font_size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	parent.add_child(l)
	return l


func _wrap_label(parent: Control, text: String, font_size: int, color: Color) -> Label:
	var l := _label(parent, text, font_size, color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = W - 60.0
	return l


func _stat_card(parent: Control, title: String) -> Label:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", _box(Color.WHITE, 12, 8))
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(card)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	card.add_child(v)
	_label(v, title, 10, MUTED)
	return _label(v, "-", 16, INK)


func _button(parent: Control, text: String, color: Color) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE   # so Space (handbrake) never "clicks" a button
	b.custom_minimum_size.y = 40
	b.add_theme_font_size_override("font_size", 15)
	for c: String in ["font_color", "font_hover_color", "font_pressed_color"]:
		b.add_theme_color_override(c, Color.WHITE)
	b.add_theme_color_override("font_disabled_color", Color(1, 1, 1, 0.5))
	_set_button_color(b, color)
	parent.add_child(b)
	return b


func _set_button_color(b: Button, color: Color) -> void:
	b.add_theme_stylebox_override("normal", _box(color, 12, 8))
	b.add_theme_stylebox_override("hover", _box(color.lightened(0.1), 12, 8))
	b.add_theme_stylebox_override("pressed", _box(color.darkened(0.15), 12, 8))
	b.add_theme_stylebox_override("disabled", _box(color.darkened(0.3), 12, 8))


func _spacer_h(parent: Control) -> void:
	var s := Control.new()
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(s)

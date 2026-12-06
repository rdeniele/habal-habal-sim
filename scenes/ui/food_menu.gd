class_name FoodMenu
extends ColorRect
## The item screen, used two ways:
##   inventory - your backpack and the motor box, with your money (key I, or E on a stopped motor)
##   shop      - the same grid showing what a store sells
## Left: tabs. Middle: item slots with pictures. Right: the picked item and what you can do.

signal item_chosen(item: Dictionary)
signal closed

const COLUMNS := 5
const SLOTS := 20
## Things you always carry. They don't take backpack space and can't be dropped.
const PERSONAL := [
	{"id": "phone", "name": "Phone", "info": "Your Sakay phone: bookings, maps and messages.", "use": "Open"},
	{"id": "wallet", "name": "Wallet", "info": "Your money. Count it here."},
	{"id": "key", "name": "Motor key", "info": "Starts your motorcycle."},
]

var title: Label
var storage_mode := false     # true = your own things, false = a shop
var tab := "backpack"         # "backpack" or "box"
var box_here := false         # the motor (and its box) is close enough to reach
## Asked before you use something: return false to say "not now" (the item stays where it is).
var can_use: Callable = Callable()
var selected := 0
var filter := ""              # shop: "drinks" = only drinks (water refilling station)
var _tabs: VBoxContainer
var _grid: GridContainer
var _detail: VBoxContainer
var _money: PanelContainer
var _money_label: Label
var _info: Label
var _hints: HBoxContainer


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	UiStyle.blur_behind(self)
	visible = false

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 10)
	center.add_child(col)

	var head := HBoxContainer.new()
	col.add_child(head)
	title = UiStyle.title_tab(head, "backpack", "Inventory")
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(gap)
	_money = PanelContainer.new()
	var money_box := UiStyle.box(UiStyle.PANEL, 6, 10, UiStyle.YELLOW, 2)
	money_box.skew = Vector2(0.18, 0)
	money_box.content_margin_left = 24
	money_box.content_margin_right = 24
	_money.add_theme_stylebox_override("panel", money_box)
	head.add_child(_money)
	_money_label = UiStyle.label(_money, "", 26, UiStyle.YELLOW)

	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UiStyle.box(UiStyle.PANEL, 16, 16, UiStyle.LINE, 1))
	col.add_child(panel)
	var body := HBoxContainer.new()
	body.add_theme_constant_override("separation", 16)
	panel.add_child(body)

	_tabs = VBoxContainer.new()
	_tabs.custom_minimum_size.x = 190
	_tabs.add_theme_constant_override("separation", 8)
	body.add_child(_tabs)

	var middle := VBoxContainer.new()
	middle.add_theme_constant_override("separation", 8)
	body.add_child(middle)
	_grid = GridContainer.new()
	_grid.columns = COLUMNS
	_grid.add_theme_constant_override("h_separation", 8)
	_grid.add_theme_constant_override("v_separation", 8)
	middle.add_child(_grid)
	_info = UiStyle.label(middle, "", 13, UiStyle.MUTED)

	var side := PanelContainer.new()
	side.custom_minimum_size.x = 260
	side.add_theme_stylebox_override("panel", UiStyle.box(UiStyle.CARD, 12, 14, UiStyle.LINE, 1))
	body.add_child(side)
	_detail = VBoxContainer.new()
	_detail.add_theme_constant_override("separation", 8)
	side.add_child(_detail)

	_hints = HBoxContainer.new()
	_hints.alignment = BoxContainer.ALIGNMENT_END
	_hints.add_theme_constant_override("separation", 16)
	col.add_child(_hints)


# --- Opening and closing ------------------------------------------------------

## A shop.
func open_menu(store_name: String = "Sari-sari store", p_filter: String = "") -> void:
	storage_mode = false
	filter = p_filter
	title.text = store_name
	selected = 0
	_open()


## Your own things. `reach_box`: the motor is here, so its box can be opened.
func open_inventory(reach_box: bool, start_tab: String = "backpack") -> void:
	storage_mode = true
	box_here = reach_box
	tab = start_tab if (start_tab != "box" or reach_box) else "backpack"
	title.text = "Inventory"
	selected = 0
	_open()


func open_storage() -> void:
	open_inventory(true, "box")


func close_menu() -> void:
	if visible:
		visible = false
		closed.emit()


func _open() -> void:
	visible = true
	_refresh()


# --- What's on the grid -------------------------------------------------------

func _list() -> Array[Dictionary]:
	return GameState.motor_storage if tab == "box" else GameState.backpack


## The slots to show: one entry per kind of item, with how many.
func entries() -> Array:
	var out: Array = []
	if not storage_mode:
		for item: Dictionary in Economy.FOOD_ITEMS:
			if filter == "drinks" and not WorldRules.is_drink(item):
				continue
			out.append({"item": item, "count": 0, "kind": "shop"})
		return out
	# one slot per kind of item (expired ones in their own slot); the slot shows the oldest one
	var seen := {}
	for item: Dictionary in _list():
		var key := "%s|%s" % [str(item["name"]), WorldRules.is_expired(item)]
		if seen.has(key):
			var e: Dictionary = out[seen[key]]
			e["count"] += 1
			if float(item.get("bought_at", 0.0)) < float(e["item"].get("bought_at", 0.0)):
				e["item"] = item
		else:
			seen[key] = out.size()
			out.append({"item": item, "count": 1, "kind": "food"})
	if tab == "backpack":
		for item: Dictionary in PERSONAL:
			if item["id"] == "key" and not GameState.motor_available():
				continue
			out.append({"item": item, "count": 1, "kind": "personal"})
	return out


static func art_of(item: Dictionary) -> String:
	if item.has("id"):
		return str(item["id"])
	for known: Dictionary in Economy.FOOD_ITEMS:
		if known["name"] == item.get("name", ""):
			return str(known["id"])
	return ""


# --- Actions ------------------------------------------------------------------

func select(index: int) -> void:
	if index >= 0 and index < entries().size():
		selected = index
		_refresh()


## Buy (in a shop) or use (in the inventory) the item in slot `index`.
func choose(index: int) -> void:
	var list := entries()
	if not visible or index < 0 or index >= list.size():
		return
	selected = index
	var entry: Dictionary = list[index]
	var item: Dictionary = entry["item"]
	match str(entry["kind"]):
		"shop":
			if int(item["price"]) <= GameState.money:
				item_chosen.emit(item)
		"food":
			if WorldRules.is_expired(item) and not WorldRules.EXPIRED_CAN_EAT:
				item_chosen.emit({"_expired": true, "name": item["name"]})
				return
			if can_use.is_valid() and not bool(can_use.call(item)):
				return
			_take_one(item)
			item_chosen.emit({"_storage_use": true, "item": item, "from": tab})
		"personal":
			if item["id"] == "phone":
				close_menu()
				item_chosen.emit({"_open_phone": true})
				return
	_refresh()


## Move one of the picked item between the backpack and the motor box.
func move_selected() -> void:
	var item := _selected_food()
	if item.is_empty() or not box_here or not GameState.motor_available():
		return
	var to := GameState.backpack if tab == "box" else GameState.motor_storage
	var room := GameState.BACKPACK_SIZE if tab == "box" else Upgrades.storage_capacity()
	if to.size() >= room:
		return
	_take_one(item)
	to.append(item.duplicate(true))
	_refresh()


func drop_selected() -> void:
	var item := _selected_food()
	if not item.is_empty():
		_take_one(item)
		_refresh()


func _selected_food() -> Dictionary:
	var list := entries()
	if not storage_mode or selected >= list.size() or list[selected]["kind"] != "food":
		return {}
	return list[selected]["item"]


## Take this exact item out (the oldest of its kind is the one shown, so it goes first).
func _take_one(item: Dictionary) -> void:
	var list := _list()
	for i in list.size():
		if is_same(list[i], item):
			list.remove_at(i)
			return
	var oldest := -1
	for i in list.size():
		if list[i]["name"] == item["name"] and (oldest < 0
				or float(list[i].get("bought_at", 0.0)) < float(list[oldest].get("bought_at", 0.0))):
			oldest = i
	if oldest >= 0:
		list.remove_at(oldest)


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if not visible or not storage_mode or key == null or not key.pressed or key.echo:
		return
	if key.physical_keycode == KEY_R:
		move_selected()
	elif key.physical_keycode == KEY_DELETE:
		drop_selected()


# --- Drawing ------------------------------------------------------------------

func _refresh() -> void:
	var list := entries()
	selected = clampi(selected, 0, maxi(0, list.size() - 1))
	_money.visible = storage_mode   # you only count your money in your own inventory
	_money_label.text = Economy.format_peso(GameState.money)
	_money_label.add_theme_color_override("font_color", Color("#ff5d6c") if GameState.money < 0 else UiStyle.YELLOW)

	_clear(_tabs)
	if storage_mode:
		_tab_button("backpack", "backpack", "Backpack (%d/%d)" % [GameState.backpack.size(), GameState.BACKPACK_SIZE], true)
		_tab_button("box", "package", "Motor Box (%d/%d)" % [GameState.motor_storage.size(), Upgrades.storage_capacity()], box_here)
		_info.text = "" if box_here else "Go to your motor to open its box."
	else:
		_tab_button(tab, "storefront", "Drinks for sale" if filter == "drinks" else "For sale", true)
		_info.text = "Food %d%%  ·  Water %d%%  ·  Energy %d%%" % [int(GameState.hunger), int(GameState.thirst), int(GameState.energy)]

	_clear(_grid)
	for i in SLOTS:
		_grid.add_child(_slot(i, list[i] if i < list.size() else {}))

	_draw_detail(list[selected] if selected < list.size() else {})

	_clear(_hints)
	if storage_mode:
		_hint("Double-click", "Use")
		_hint("R", "Move")
		_hint("Del", "Drop")
	else:
		_hint("1-6", "Buy")
	_hint("Esc", "Back")


func _tab_button(id: String, icon_name: String, text: String, enabled: bool) -> void:
	var b := UiStyle.button(_tabs, text, tab == id, icon_name)
	b.custom_minimum_size.y = 52
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.disabled = not enabled
	b.pressed.connect(func() -> void:
		tab = id
		selected = 0
		_refresh())


func _slot(index: int, entry: Dictionary) -> Control:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(96, 96)
	var picked := not entry.is_empty() and index == selected
	var style := UiStyle.box(UiStyle.CARD if not entry.is_empty() else Color(0.11, 0.12, 0.14, 0.6),
		10, 4, UiStyle.YELLOW if picked else UiStyle.LINE, 2 if picked else 1)
	if picked:   # the glow around the picked slot
		style.shadow_color = Color(1.0, 0.76, 0.11, 0.35)
		style.shadow_size = 8
	for state: String in ["normal", "hover", "pressed", "disabled"]:
		b.add_theme_stylebox_override(state, style)
	if entry.is_empty():
		b.disabled = true
		return b
	var item: Dictionary = entry["item"]
	b.tooltip_text = str(item["name"])
	var picture := ModelThumb.make(art_of(item), Vector2(76, 76))
	picture.position = Vector2(10, 6)
	picture.size = Vector2(76, 76)
	b.add_child(picture)
	var tag := Economy.format_peso(int(item["price"])) if entry["kind"] == "shop" else str(entry["count"])
	var badge := Label.new()
	badge.text = tag
	badge.add_theme_font_size_override("font_size", 14)
	badge.add_theme_stylebox_override("normal", UiStyle.box(UiStyle.DARK, 5, 2))
	badge.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT, Control.PRESET_MODE_MINSIZE, 4)
	badge.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	badge.grow_vertical = Control.GROW_DIRECTION_BEGIN
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(badge)
	if entry["kind"] == "food" and item.has("hunger"):
		# how long it stays good (top left); red when it has gone bad
		var fresh := Label.new()
		fresh.text = WorldRules.freshness_text(item, true)
		fresh.add_theme_font_size_override("font_size", 12)
		var bad := WorldRules.is_expired(item)
		var soon := WorldRules.hours_left(item) < 12.0
		fresh.add_theme_stylebox_override("normal", UiStyle.box(Color("#b3261e") if bad else (Color("#8a5a00") if soon else UiStyle.DARK), 5, 2))
		fresh.position = Vector2(4, 4)
		fresh.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(fresh)
		if bad:
			picture.modulate = Color(0.55, 0.6, 0.45)
	b.gui_input.connect(func(event: InputEvent) -> void:
		var click := event as InputEventMouseButton
		if click == null or not click.pressed or click.button_index != MOUSE_BUTTON_LEFT:
			return
		b.accept_event()
		if click.double_click and storage_mode:
			choose.call_deferred(index)
		else:
			select.call_deferred(index))
	return b


func _draw_detail(entry: Dictionary) -> void:
	_clear(_detail)
	if entry.is_empty():
		UiStyle.label(_detail, "Nothing here yet.", 16, UiStyle.MUTED)
		return
	var item: Dictionary = entry["item"]
	var picture := ModelThumb.make(art_of(item), Vector2(180, 150))
	picture.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_detail.add_child(picture)
	var item_name := UiStyle.label(_detail, str(item["name"]), 21)
	item_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail.add_child(HSeparator.new())
	var info := UiStyle.label(_detail, str(item.get("info", "")), 14, UiStyle.MUTED)
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if item.has("hunger"):
		UiStyle.label(_detail, _effects(item), 14, Color("#7be0a0"))
		if entry["kind"] == "food":
			var bad := WorldRules.is_expired(item)
			UiStyle.label(_detail, "Expired: throw it away (Del)" if bad else WorldRules.freshness_text(item), 14,
				Color("#ff6b6b") if bad else UiStyle.MUTED)
		else:
			UiStyle.label(_detail, "Stays good for %s" % ("about a month" if WorldRules.is_drink(item) else "3 days"), 13, UiStyle.MUTED)
	if item.get("id", "") == "wallet":
		UiStyle.label(_detail, Economy.format_peso(GameState.money), 28, UiStyle.YELLOW)
	var gap := Control.new()
	gap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_detail.add_child(gap)

	var index := selected
	var action := ""
	if entry["kind"] == "shop":
		var price := int(item["price"])
		action = "Buy  %s" % Economy.format_peso(price)
	elif entry["kind"] == "food":
		action = "Use" if not WorldRules.is_expired(item) else ""
	else:
		action = str(item.get("use", ""))
	if action == "":
		return
	var main := UiStyle.button(_detail, action, true, "play")
	main.custom_minimum_size.y = 48
	if entry["kind"] == "shop" and int(item["price"]) > GameState.money:
		main.disabled = true
		main.text = "Not enough money  (%s)" % Economy.format_peso(int(item["price"]))
	main.pressed.connect(func() -> void: choose.call_deferred(index))
	if entry["kind"] == "food" and box_here and GameState.motor_available():
		var move := UiStyle.button(_detail, "Move to %s" % ("backpack" if tab == "box" else "motor box"))
		move.pressed.connect(func() -> void: move_selected.call_deferred())


func _hint(key: String, does: String) -> void:
	var cap := PanelContainer.new()
	cap.add_theme_stylebox_override("panel", UiStyle.box(UiStyle.PANEL, 6, 5, UiStyle.LINE, 1))
	_hints.add_child(cap)
	UiStyle.label(cap, key, 13)
	UiStyle.label(_hints, does, 14, UiStyle.TEXT)


func _clear(node: Node) -> void:
	for c in node.get_children():
		node.remove_child(c)
		c.queue_free()


func _effects(item: Dictionary) -> String:
	var out: Array[String] = []
	for pair in [["hunger", "Food"], ["thirst", "Water"], ["energy", "Energy"]]:
		var v := int(item[pair[0]])
		if v != 0:
			out.append("%+d %s" % [v, pair[1]])
	return "   ".join(out)

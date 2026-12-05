extends Control
class_name Hud

## Интерфейс партии.
##
## - Сверху — строка характеристик: актуальные значения (с учётом местности и
##   ауры) с разложением источника бонуса прямо в строке.
## - У выбранной фигуры (справа от неё) — плашка кнопок передвижение/атака/действие.
## - Подсказка при наведении: фигура + эффект террейна.

const ICON_DAMAGE := preload("res://assets/ui/damage.png")
const ICON_MOVE := preload("res://assets/ui/move.png")
const ICON_ARMOR := preload("res://assets/ui/armor.png")
const ICON_ACTION := preload("res://assets/ui/action.png")

const COLOR_TEXT := Color(0.94, 0.94, 0.92)
const COLOR_DIM := Color(0.72, 0.74, 0.78)
const COLOR_ACCENT := Color("#ffd447")

const ICON_SIZE := Vector2(56.0, 56.0)
const STAT_ICON_SIZE := Vector2(30.0, 30.0)

var grid: HexGrid = null
var selected: Unit = null
var hovered: Unit = null
var hovered_coord: Vector2i = Vector2i.ZERO
var has_tile_hover: bool = false

var _actions: PanelContainer
var _btn_move: TextureButton
var _btn_attack: TextureButton
var _btn_action: TextureButton
var _btn_castle: Button
var _btn_surge: Button
var _btn_fusion: Button
var _btn_teleport: Button
var _btn_ice_lance: Button
var _btn_magnetism: Button
var _btn_restore_elemental: Button
var _elemental_menu: PopupMenu
var _spell_menu: PopupMenu
var _stats: PanelContainer
var _lbl_damage: Label
var _lbl_damage_src: Label
var _lbl_move: Label
var _lbl_armor: Label
var _lbl_armor_src: Label
var _lbl_resource: Label
var _tooltip: PanelContainer
var _lbl_tooltip: Label
var _boost_panel: PanelContainer
var _move_panel: PanelContainer
## Панель ответа защитника: «Броня +1» за биомассу или пропустить (ADR-015).
var _defend_panel: PanelContainer
var _defend_title: Label
var _btn_armor: Button
var _btn_armor_two: Button
var _btn_damage_two: Button
var _btn_move_three: Button
var _btn_skip_defense: Button
var _btn_end: Button
var _btn_nature: Button
var _btn_urn: Button
var _btn_cocoon: Button
var _btn_barricade: Button
var _btn_magic_shield: Button
## Подсказка ходит за курсором; на снимке её ставят в заданную точку.
var _follow_mouse: bool = true


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_actions()
	_spell_menu = PopupMenu.new()
	_spell_menu.name = "SpellMenu"
	_spell_menu.id_pressed.connect(func(id: int): grid.choose_spell(
		_spell_menu.get_item_metadata(_spell_menu.get_item_index(id))))
	add_child(_spell_menu)
	_build_stats()
	_build_boost()
	_build_move_boost()
	_build_defend()
	_build_tooltip()
	_build_end_turn()
	_build_nature_energy()
	_build_urn()
	_build_cocoon()
	_build_barricade()
	_build_magic_shield()
	_refresh_resource()


func bind(grid_: HexGrid) -> void:
	grid = grid_
	grid.unit_selected_changed.connect(_on_selected_changed)
	grid.unit_hovered_changed.connect(_on_hovered_changed)
	grid.action_changed.connect(_on_action_changed)
	grid.tile_hovered_changed.connect(_on_tile_hovered_changed)
	grid.defense_requested.connect(_on_defense_requested)
	if grid.client != null:
		grid.network_selection_changed.connect(_refresh_network_actions)
		grid.network_spell_menu_requested.connect(_show_spell_menu)
		grid.network_defense_changed.connect(_refresh_network_defense)
		_btn_move.hide()
		_btn_attack.hide()
		_btn_action.tooltip_text = "Заклинания Некроманта"
		_refresh_network_defense()
	_refresh_nature_energy()
	_refresh_starting_fusion()


# --- Построение --------------------------------------------------------------

## Плашка кнопок — позиционируется справа от выбранной фигуры.
func _build_actions() -> void:
	_actions = PanelContainer.new()
	_actions.mouse_filter = Control.MOUSE_FILTER_STOP
	_actions.add_theme_stylebox_override("panel", _panel_style())
	add_child(_actions)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	_actions.add_child(row)

	_btn_move = _make_button(ICON_MOVE, "Передвижение")
	_btn_move.pressed.connect(func(): _choose("move"))
	_btn_attack = _make_button(ICON_DAMAGE, "Атака")
	_btn_attack.pressed.connect(func(): _choose("attack"))
	_btn_action = _make_button(ICON_ACTION, "Действие")
	_btn_action.pressed.connect(func(): _choose("action"))
	row.add_child(_btn_move)
	row.add_child(_btn_attack)
	row.add_child(_btn_action)
	_btn_castle = _boost_button(row, "Рокировка")
	_btn_castle.name = "Castle"
	_btn_castle.pressed.connect(func(): grid.choose_castling())
	_btn_castle.hide()
	_btn_fusion = _boost_button(row, "Слияние")
	_btn_fusion.name = "Fusion"
	_btn_fusion.pressed.connect(func(): grid.choose_fusion())
	_btn_fusion.hide()
	_btn_teleport = _boost_button(row, "Телепортация")
	_btn_teleport.name = "LavaTeleport"
	_btn_teleport.pressed.connect(func(): grid.choose_teleport())
	_btn_teleport.hide()
	_btn_ice_lance = _boost_button(row, "Ледяной шип")
	_btn_ice_lance.name = "IceLance"
	_btn_ice_lance.pressed.connect(func(): grid.choose_ice_lance())
	_btn_ice_lance.hide()
	_btn_magnetism = _boost_button(row, "Притянуть союзника")
	_btn_magnetism.name = "Magnetism"
	_btn_magnetism.pressed.connect(func(): grid.choose_magnetism())
	_btn_magnetism.hide()
	_btn_restore_elemental = _boost_button(row, "Возродить элементаля")
	_btn_restore_elemental.name = "RestoreElemental"
	_btn_restore_elemental.pressed.connect(_show_elemental_menu)
	_btn_restore_elemental.hide()
	_elemental_menu = PopupMenu.new()
	_elemental_menu.name = "RestoreElementalMenu"
	_elemental_menu.id_pressed.connect(func(index: int):
		grid.choose_element_for_resurrection(str(_elemental_menu.get_item_metadata(index))))
	add_child(_elemental_menu)
	_btn_surge = _boost_button(row, "Всплеск")
	_btn_surge.name = "EssenceSurge"
	_btn_surge.pressed.connect(func(): grid.choose_essence_surge())
	_btn_surge.hide()
	_actions.visible = false


## Строка характеристик сверху: актуальные значения + источник бонуса.
func _build_stats() -> void:
	_stats = PanelContainer.new()
	_stats.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stats.anchor_left = 0.5
	_stats.anchor_right = 0.5
	_stats.anchor_top = 0.0
	_stats.anchor_bottom = 0.0
	_stats.offset_left = -330.0
	_stats.offset_right = 330.0
	_stats.offset_top = 12.0
	_stats.offset_bottom = 78.0
	_stats.add_theme_stylebox_override("panel", _panel_style())
	add_child(_stats)

	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 24)
	_stats.add_child(row)

	var damage := _stat_box(ICON_DAMAGE)
	_lbl_damage = damage[1]
	_lbl_damage_src = damage[2]
	row.add_child(damage[0])

	var move := _stat_box(ICON_MOVE)
	_lbl_move = move[1]
	row.add_child(move[0])

	var armor := _stat_box(ICON_ARMOR)
	_lbl_armor = armor[1]
	_lbl_armor_src = armor[2]
	row.add_child(armor[0])

	var sep := VSeparator.new()
	row.add_child(sep)

	_lbl_resource = Label.new()
	_lbl_resource.add_theme_font_size_override("font_size", 18)
	_lbl_resource.add_theme_color_override("font_color", COLOR_ACCENT)
	_lbl_resource.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(_lbl_resource)
	_stats.visible = false


## Панель усиления атаки биомассой — всплывает под плашкой после «Атака».
func _build_boost() -> void:
	_boost_panel = PanelContainer.new()
	_boost_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_boost_panel.add_theme_stylebox_override("panel", _panel_style(Color(0.10, 0.07, 0.09, 0.94)))
	add_child(_boost_panel)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	_boost_panel.add_child(column)

	var title := Label.new()
	title.text = "Биомасса в атаку"
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", COLOR_ACCENT)
	column.add_child(title)

	var boost_damage := _boost_button(column, "−1 биомасса: атака +1")
	boost_damage.pressed.connect(func(): grid.set_attack_boost(true, false))
	_btn_damage_two = _boost_button(column, "−2 биомассы: урон +2")
	_btn_damage_two.name = "BiomassDamageTwo"
	_btn_damage_two.pressed.connect(func(): grid.set_attack_boost(2, false))
	var boost_range := _boost_button(column, "−2 биомассы: +1 дальность")
	boost_range.pressed.connect(func(): grid.set_attack_boost(false, true))
	var plain := _boost_button(column, "обычная атака")
	plain.pressed.connect(func(): grid.set_attack_boost(false, false))
	_boost_panel.visible = false


func _boost_button(parent: Container, text: String) -> Button:
	var button := Button.new()
	button.text = text
	button.add_theme_font_size_override("font_size", 15)
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	parent.add_child(button)
	return button


## Панель усиления передвижения биомассой — всплывает под плашкой после «Передвижение».
func _build_move_boost() -> void:
	_move_panel = PanelContainer.new()
	_move_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_move_panel.add_theme_stylebox_override("panel", _panel_style(Color(0.07, 0.10, 0.09, 0.94)))
	add_child(_move_panel)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	_move_panel.add_child(column)

	var title := Label.new()
	title.text = "Биомасса в движение"
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", COLOR_ACCENT)
	column.add_child(title)

	var plus_one := _boost_button(column, "−1 биомасса: +1 клетка")
	plus_one.pressed.connect(func(): grid.set_move_boost(1))
	var plus_two := _boost_button(column, "−2 биомассы: +2 клетки")
	plus_two.pressed.connect(func(): grid.set_move_boost(2))
	_btn_move_three = _boost_button(column, "−3 биомассы: +3 клетки")
	_btn_move_three.name = "BiomassMoveThree"
	_btn_move_three.pressed.connect(func(): grid.set_move_boost(3))
	var plain := _boost_button(column, "обычное движение")
	plain.pressed.connect(func(): grid.set_move_boost(0))
	_move_panel.visible = false


## Панель ответа защитника на объявленную атаку (ADR-015): «Броня +1» или пропустить.
func _build_defend() -> void:
	_defend_panel = PanelContainer.new()
	_defend_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_defend_panel.add_theme_stylebox_override("panel", _panel_style(Color(0.12, 0.05, 0.07, 0.96)))
	add_child(_defend_panel)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	_defend_panel.add_child(column)

	_defend_title = Label.new()
	_defend_title.text = "Защитник: ответ биомассой"
	_defend_title.add_theme_font_size_override("font_size", 16)
	_defend_title.add_theme_color_override("font_color", COLOR_ACCENT)
	column.add_child(_defend_title)

	_btn_armor = _boost_button(column, "−1 биомасса: броня +1")
	_btn_armor.pressed.connect(func(): grid.choose_defense(true))
	_btn_armor_two = _boost_button(column, "−2 биомассы: броня +2")
	_btn_armor_two.name = "BiomassArmorTwo"
	_btn_armor_two.pressed.connect(func(): grid.choose_defense(2))
	_btn_skip_defense = _boost_button(column, "пропустить")
	_btn_skip_defense.pressed.connect(func(): grid.choose_defense(false))
	_defend_panel.visible = false


func _build_tooltip() -> void:
	_tooltip = PanelContainer.new()
	_tooltip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tooltip.add_theme_stylebox_override("panel", _panel_style(Color(0.09, 0.10, 0.13, 0.96)))
	_tooltip.custom_minimum_size = Vector2(260.0, 0.0)
	add_child(_tooltip)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 8)
	_tooltip.add_child(margin)

	_lbl_tooltip = Label.new()
	_lbl_tooltip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_lbl_tooltip.custom_minimum_size = Vector2(240.0, 0.0)
	_lbl_tooltip.add_theme_font_size_override("font_size", 16)
	_lbl_tooltip.add_theme_color_override("font_color", COLOR_TEXT)
	margin.add_child(_lbl_tooltip)
	_tooltip.visible = false


## Кнопка «Конец хода» — правый верхний угол: на мобильных пробела нет.
func _build_end_turn() -> void:
	_btn_end = Button.new()
	_btn_end.name = "EndTurn"
	_btn_end.text = "Конец хода"
	_btn_end.add_theme_font_size_override("font_size", 18)
	_btn_end.add_theme_color_override("font_color", COLOR_TEXT)
	_btn_end.add_theme_stylebox_override("normal", _panel_style(Color("#1b2230")))
	_btn_end.add_theme_stylebox_override("hover", _panel_style(Color("#26344a")))
	_btn_end.add_theme_stylebox_override("pressed", _panel_style(Color("#2f4258")))
	_btn_end.mouse_filter = Control.MOUSE_FILTER_STOP
	_btn_end.anchor_left = 1.0
	_btn_end.anchor_right = 1.0
	_btn_end.anchor_top = 0.0
	_btn_end.anchor_bottom = 0.0
	_btn_end.offset_left = -150.0
	_btn_end.offset_right = -12.0
	_btn_end.offset_top = 12.0
	_btn_end.offset_bottom = 52.0
	_btn_end.pressed.connect(_on_end_turn)
	add_child(_btn_end)


func _on_end_turn() -> void:
	if grid == null:
		return
	if grid.starting_fusion_player() != 0:
		grid.skip_starting_fusion()
	else:
		grid.end_turn()
	_refresh_starting_fusion()


func _refresh_starting_fusion() -> void:
	if grid == null:
		return
	var starting := grid.starting_fusion_player() != 0
	_btn_end.offset_left = -300.0 if starting else -150.0
	_btn_end.disabled = (starting and not grid.can_choose_starting_fusion()) 		or (grid.client != null and not grid.network_defense().is_empty())
	if not starting:
		_btn_end.text = "Конец хода"
		return
	_btn_end.text = "Начать без слияния" if grid.can_choose_starting_fusion() else "Эфиральд выбирает слияние"
	var seconds := grid.starting_fusion_seconds_remaining()
	if seconds >= 0:
		_btn_end.text += " · %d с" % seconds
	_btn_nature.hide()
	_btn_urn.hide()
	_btn_cocoon.hide()
	_btn_barricade.hide()
	_btn_magic_shield.hide()


func _build_nature_energy() -> void:
	_btn_nature = Button.new()
	_btn_nature.name = "NatureEnergy"
	_btn_nature.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_btn_nature.offset_left = -250.0
	_btn_nature.offset_right = -12.0
	_btn_nature.offset_top = 58.0
	_btn_nature.offset_bottom = 96.0
	_btn_nature.add_theme_stylebox_override("normal", _panel_style(Color("#1b2230")))
	_btn_nature.add_theme_stylebox_override("hover", _panel_style(Color("#26344a")))
	_btn_nature.pressed.connect(_on_nature_energy)
	_btn_nature.hide()
	add_child(_btn_nature)


func _on_nature_energy() -> void:
	if _btn_nature.disabled or not _btn_nature.visible:
		return
	if grid.client != null:
		grid.client.intent("nature_energy")
	else:
		var verdict := grid.game.use_nature_energy(grid.game.current_player)
		grid.status.emit(verdict["reason"])
		_refresh_nature_energy()


func _refresh_nature_energy() -> void:
	if grid == null:
		return
	var availability := {}
	if grid.client != null:
		var state := grid.client.state
		if int(state.get("current_player", 0)) == grid.client.seat:
			availability = state.get("nature_energy", {})
	else:
		var player := grid.game.current_player
		if grid.game.factions.get(player) == "elves" and grid.game.winner == 0:
			availability = grid.game.can_use_nature_energy(player)
			availability["remaining"] = grid.game.energy_of(player)
	_btn_nature.visible = not availability.is_empty()
	if _btn_nature.visible:
		_btn_nature.text = "Энергия природы · %d" % int(availability["remaining"])
		_btn_nature.disabled = not availability["ok"]
		_btn_nature.tooltip_text = str(availability["reason"]) if _btn_nature.disabled else "+1 активация в этот ход"


func _build_urn() -> void:
	_btn_urn = Button.new()
	_btn_urn.add_theme_font_size_override("font_size", 16)
	_btn_urn.tooltip_text = "Один раз за партию. Пополняет эссенцию до максимума. В конце хода вернётся запас с начала хода."
	_btn_urn.anchor_left = 1.0
	_btn_urn.anchor_right = 1.0
	_btn_urn.offset_left = -344.0
	_btn_urn.offset_right = -158.0
	_btn_urn.offset_top = 12.0
	_btn_urn.offset_bottom = 52.0
	_btn_urn.pressed.connect(func(): grid.use_urn_of_souls())
	_btn_urn.hide()
	add_child(_btn_urn)


func _refresh_urn() -> void:
	var urn := grid.urn_state() if grid != null else {}
	_btn_urn.visible = not urn.is_empty()
	if _btn_urn.visible:
		_btn_urn.disabled = not urn["available"]
		_btn_urn.text = "%s · %d" % ["Урна потрачена" if urn["used"] else "Урна душ", urn["essence"]]


func _build_barricade() -> void:
	_btn_barricade = Button.new()
	_btn_barricade.name = "Barricade"
	_btn_barricade.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_btn_barricade.offset_left = -250.0
	_btn_barricade.offset_right = -12.0
	_btn_barricade.offset_top = 58.0
	_btn_barricade.offset_bottom = 96.0
	_btn_barricade.pressed.connect(func(): grid.choose_barricade_placement())
	_btn_barricade.hide()
	add_child(_btn_barricade)


func _refresh_barricade() -> void:
	var control := grid.barricade_control() if grid != null else {}
	_btn_barricade.visible = not control.is_empty()
	if _btn_barricade.visible:
		_btn_barricade.disabled = not control["ok"]
		_btn_barricade.text = "Поставить баррикаду · %d" % int(control["remaining"])
		_btn_barricade.tooltip_text = str(control["reason"]) if _btn_barricade.disabled else "Поставить рядом со своей фигурой"


func _build_cocoon() -> void:
	_btn_cocoon = Button.new()
	_btn_cocoon.name = "Cocoon"
	_btn_cocoon.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_btn_cocoon.offset_left = -250.0
	_btn_cocoon.offset_right = -12.0
	_btn_cocoon.offset_top = 58.0
	_btn_cocoon.offset_bottom = 96.0
	_btn_cocoon.pressed.connect(func(): grid.choose_cocoon_placement())
	_btn_cocoon.hide()
	add_child(_btn_cocoon)


func _refresh_cocoon() -> void:
	var control := grid.cocoon_control() if grid != null else {}
	_btn_cocoon.visible = not control.is_empty()
	if _btn_cocoon.visible:
		_btn_cocoon.disabled = not control["ok"]
		_btn_cocoon.text = "Кокон · 0" if control["used"] else "Поставить кокон · 1"
		_btn_cocoon.tooltip_text = str(control["reason"]) if _btn_cocoon.disabled else "Одна фишка за партию"


func _build_magic_shield() -> void:
	_btn_magic_shield = Button.new()
	_btn_magic_shield.name = "MagicShield"
	_btn_magic_shield.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_btn_magic_shield.offset_left = -250.0
	_btn_magic_shield.offset_right = -12.0
	_btn_magic_shield.offset_top = 58.0
	_btn_magic_shield.offset_bottom = 96.0
	_btn_magic_shield.pressed.connect(func(): grid.choose_magic_shield())
	_btn_magic_shield.hide()
	add_child(_btn_magic_shield)


func _refresh_magic_shield() -> void:
	var control := grid.shield_control() if grid != null else {}
	_btn_magic_shield.visible = not control.is_empty()
	if _btn_magic_shield.visible:
		_btn_magic_shield.text = "Магический щит · %d" % int(control["remaining"])
		_btn_magic_shield.disabled = not control["ok"]
		_btn_magic_shield.tooltip_text = str(control["reason"]) if _btn_magic_shield.disabled else "+2 к броне при следующей защите"


func _panel_style(color: Color = Color(0.06, 0.07, 0.09, 0.88)) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.corner_radius_top_left = 10
	style.corner_radius_top_right = 10
	style.corner_radius_bottom_left = 10
	style.corner_radius_bottom_right = 10
	style.content_margin_left = 10.0
	style.content_margin_right = 10.0
	style.content_margin_top = 10.0
	style.content_margin_bottom = 10.0
	return style


func _make_button(texture: Texture2D, hint: String) -> TextureButton:
	var button := TextureButton.new()
	button.texture_normal = texture
	button.ignore_texture_size = true
	button.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
	button.custom_minimum_size = ICON_SIZE
	button.tooltip_text = hint
	return button


## Пара «иконка + значение (и строка источника)» для строки характеристик.
func _stat_box(texture: Texture2D) -> Array:
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", 6)

	var icon := TextureRect.new()
	icon.texture = texture
	icon.custom_minimum_size = STAT_ICON_SIZE
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	box.add_child(icon)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", -2)
	box.add_child(column)

	var main := Label.new()
	main.add_theme_font_size_override("font_size", 24)
	main.add_theme_color_override("font_color", COLOR_TEXT)
	column.add_child(main)

	var source := Label.new()
	source.add_theme_font_size_override("font_size", 13)
	source.add_theme_color_override("font_color", COLOR_DIM)
	column.add_child(source)

	return [box, main, source]


# --- Реакция на события поля ------------------------------------------------

func _on_selected_changed(unit: Unit) -> void:
	selected = unit
	_boost_panel.visible = false
	_move_panel.visible = false
	if grid.client == null:
		_defend_panel.visible = false
	_refresh_plaque(unit)
	_refresh_stats_display()


func _on_hovered_changed(unit: Unit) -> void:
	hovered = unit
	_follow_mouse = true
	_refresh_tooltip()
	_refresh_stats_display()


func _on_tile_hovered_changed(coord: Vector2i, has_hover: bool) -> void:
	hovered_coord = coord
	has_tile_hover = has_hover
	_refresh_tooltip()


func _on_action_changed(mode: String) -> void:
	if mode in ["castle", "fusion", "teleport", "resurrect_elemental", "ice_lance", "magnetism_ally"]:
		_actions.hide()
	if grid.client != null:
		_update_boost_visibility(mode)
		return
	_defend_panel.visible = false
	if selected != null:
		_update_buttons(selected)
	_update_boost_visibility(mode)


func _on_defense_requested(unit: Unit) -> void:
	_actions.hide()
	_defend_panel.visible = true
	var is_castle := not grid.defensive_castle_cells().is_empty()
	_btn_armor.visible = not is_castle
	_btn_armor_two.visible = grid.max_armor_boost() >= 2
	_defend_title.text = "Рокировка: выберите союзника" if is_castle else "Защитник: ответ биомассой"
	_position_defend_panel(grid.figure_screen_pos(unit), is_castle)


func _refresh_network_defense() -> void:
	var defense := grid.network_defense()
	_btn_end.disabled = not defense.is_empty()
	_defend_panel.visible = int(defense.get("player", 0)) == grid.client.seat and not defense.is_empty()
	if not _defend_panel.visible:
		return
	_refresh_defense_countdown()
	var target: Array = defense["target"]
	var pos := grid.to_global(grid.hex_to_pixel(Vector2i(int(target[0]), int(target[1]))))
	_position_defend_panel(pos, defense.get("kind") == "castle")


func _refresh_defense_countdown() -> void:
	var remaining := grid.network_defense_remaining_ms()
	var can_reply := not grid.is_defense_reply_pending() and remaining != 0
	var kind := str(grid.network_defense().get("kind", ""))
	_btn_armor.visible = kind != "castle"
	_btn_armor_two.visible = grid.max_armor_boost() >= 2
	_btn_armor_two.disabled = not can_reply
	_btn_armor.disabled = not can_reply
	_btn_skip_defense.disabled = not can_reply
	if remaining >= 0:
		var title := "Ответ биомассой"
		if kind == "explosion":
			title = "Защита от Взрыва"
		elif kind == "castle":
			title = "Рокировка: выберите союзника"
		_defend_title.text = "%s — %d с" % [title, ceili(float(remaining) / 1000.0)]


func _position_defend_panel(pos: Vector2, is_castle: bool = false) -> void:
	var view := get_viewport_rect().size
	_defend_panel.reset_size()
	var size: Vector2 = _defend_panel.size
	if is_castle:
		_defend_panel.position = Vector2(maxf(8.0, view.x - size.x - 12.0), 58.0)
		return
	_defend_panel.position = Vector2(
		clampf(pos.x + grid.hex_size + 12.0, 8.0, maxf(8.0, view.x - size.x - 8.0)),
		clampf(pos.y - size.y * 0.5, 8.0, maxf(8.0, view.y - size.y - 8.0)))


func _is_infected() -> bool:
	if grid == null:
		return false
	if grid.client != null:
		return grid.can_select_network_biomass()
	return str(grid.faction_ids.get(grid.game.current_player, "")) == "infected"


func _update_boost_visibility(mode: String) -> void:
	var biomass := grid.biomass_balance()
	var enough := biomass > 0
	var enhanced := grid.biomass_artifact_bonus() > 0
	_btn_damage_two.visible = enhanced
	_btn_damage_two.disabled = biomass < 2
	_btn_move_three.visible = enhanced
	_btn_move_three.disabled = biomass < 3
	_boost_panel.visible = mode == "attack" and _is_infected() and enough
	_move_panel.visible = mode == "move" and _is_infected() and enough
	if _boost_panel.visible or _move_panel.visible:
		_position_boost_panels()


# --- Плашка действий ---------------------------------------------------------

func _refresh_plaque(unit: Unit) -> void:
	if unit == null:
		_elemental_menu.hide()
		_actions.visible = false
		return
	_update_buttons(unit)
	_btn_castle.visible = not grid.active_castle_cells().is_empty()
	_btn_fusion.visible = not grid.fusion_cells().is_empty()
	_btn_teleport.visible = not grid.teleport_cells().is_empty()
	_btn_ice_lance.visible = not grid.ice_lance_cells().is_empty()
	_btn_magnetism.visible = not grid.magnetism_options().is_empty()
	_btn_restore_elemental.visible = not grid.current_elemental_resurrection().is_empty()
	_refresh_surge_button()
	_actions.visible = true
	_actions.reset_size()
	_position_plaque(unit)


func _position_plaque(unit: Unit) -> void:
	_position_plaque_at(grid.figure_screen_pos(unit))


func _position_plaque_at(pos: Vector2) -> void:
	var view := get_viewport_rect().size
	var size := _actions.size
	var target := pos + Vector2(grid.hex_size + 12.0, -size.y * 0.5)
	target.x = clampf(target.x, 8.0, maxf(8.0, view.x - size.x - 8.0))
	target.y = clampf(target.y, 8.0, maxf(8.0, view.y - size.y - 8.0))
	_actions.position = target


func _refresh_network_actions() -> void:
	_btn_action.visible = grid.can_open_network_spells()
	_btn_castle.visible = not grid.active_castle_cells().is_empty()
	_btn_fusion.visible = not grid.fusion_cells().is_empty()
	_btn_teleport.visible = not grid.teleport_cells().is_empty()
	_btn_ice_lance.visible = not grid.ice_lance_cells().is_empty()
	_btn_magnetism.visible = not grid.magnetism_options().is_empty()
	_btn_restore_elemental.visible = not grid.current_elemental_resurrection().is_empty()
	if not _btn_restore_elemental.visible:
		_elemental_menu.hide()
	var biomass := grid.can_select_network_biomass()
	_btn_move.visible = biomass
	_btn_attack.visible = biomass
	_refresh_surge_button()
	_actions.visible = _btn_action.visible or _btn_castle.visible or _btn_fusion.visible \
		or _btn_teleport.visible or _btn_restore_elemental.visible or _btn_ice_lance.visible \
		or _btn_magnetism.visible or _btn_surge.visible or biomass
	if not _actions.visible:
		_spell_menu.hide()
		return
	_btn_action.disabled = grid.is_spell_activation_pending()
	_actions.reset_size()
	_position_plaque_at(grid.network_selection_position())


func _refresh_surge_button() -> void:
	var choice := grid.essence_surge_choice()
	_btn_surge.visible = not choice.is_empty()
	if _btn_surge.visible:
		_btn_surge.text = "Всплеск · %d эсс." % int(choice["cost"])
		_btn_surge.tooltip_text = "+1 к движению и урону. Кубик атаки 2–4." if choice["prepare"] else "Кубик атаки 3–4."


## Панели биомассы всплывают под плашкой кнопок.
func _position_boost_panels() -> void:
	var base := _actions.position + Vector2(0.0, _actions.size.y + 8.0)
	var view := get_viewport_rect().size
	for panel: PanelContainer in [_boost_panel, _move_panel]:
		if not panel.visible:
			continue
		panel.reset_size()
		var size: Vector2 = panel.size
		panel.position = Vector2(
			clampf(base.x, 8.0, maxf(8.0, view.x - size.x - 8.0)),
			clampf(base.y, 8.0, maxf(8.0, view.y - size.y - 8.0)))


func _update_buttons(unit: Unit) -> void:
	_btn_move.disabled = unit.turn_finished or unit.moved
	var is_archmage := unit.abilities.has("heart_of_elements")
	_btn_attack.disabled = unit.turn_finished or unit.attacked or (unit.acted and not is_archmage) or not unit.can_attack
	var has_action := grid.game.has_action(unit) and not is_archmage and not unit.abilities.has("ice_lance")
	_btn_action.visible = has_action
	_btn_action.disabled = unit.turn_finished or unit.attacked or unit.acted or unit.essence_surged


# --- Строка характеристик ----------------------------------------------------

func _refresh_stats_display() -> void:
	_refresh_stats(hovered if hovered != null else selected)


func _refresh_stats(unit: Unit) -> void:
	if unit == null or grid.starting_fusion_player() != 0:
		_stats.visible = false
		return
	_stats.visible = true
	var game: Game = grid.game
	var terrain := game.terrain_defense_bonus(unit, 1)
	var aura := game.aura_defense_bonus(unit)
	var lianor_defense := game.lianor_terrain_bonus(unit, Board.TERRAIN_FOREST)
	var lianor_attack := game.lianor_terrain_bonus(unit, Board.TERRAIN_FORT)
	var grove_attack := game.grove_forest_attack_bonus(unit)
	var armor_total := unit.armor + terrain + aura + unit.armor_boost + lianor_defense + (2 if unit.shield else 0)
	var surge_bonus := int(unit.essence_surged)
	var damage_total := unit.damage + lianor_attack + unit.castle_damage_bonus + grove_attack + surge_bonus

	_lbl_damage.text = "%d-%d" % [damage_total + 1 + surge_bonus, damage_total + 4]
	_lbl_damage_src.text = "(бонус %d)" % unit.damage
	if lianor_attack > 0:
		_lbl_damage_src.text = "(база %d + укреп. %d)" % [unit.damage, lianor_attack]
	if unit.castle_damage_bonus > 0:
		_lbl_damage_src.text = "(база %d + рокировка %d)" % [unit.damage, unit.castle_damage_bonus]
	if grove_attack > 0:
		_lbl_damage_src.text = "(база %d + Артефакт в лесу %d)" % [unit.damage, grove_attack]
	if surge_bonus > 0:
		_lbl_damage_src.text = "(база %d + Всплеск %d)" % [unit.damage, surge_bonus]
	_lbl_move.text = "%d" % (unit.move + game.lianor_terrain_bonus(unit, Board.TERRAIN_GRASS)
		+ int(unit.essence_surged and not unit.moved))

	_lbl_armor.text = "%d-%d" % [armor_total + 1, armor_total + 4]
	var parts: Array[String] = [str(unit.armor)]
	if terrain > 0:
		parts.append("%s %d" % [grid.terrain_name(game.board.terrain_at(unit.coord)), terrain])
	if lianor_defense > 0:
		parts.append("Лианор %d" % lianor_defense)
	if aura > 0:
		parts.append("аура %d" % aura)
	if unit.armor_boost > 0:
		parts.append("усиление %d" % unit.armor_boost)
	if unit.shield:
		parts.append("щит 2")
	_lbl_armor_src.text = "(%s)" % " + ".join(parts)


# --- Подсказка (тайл + фигура) -----------------------------------------------

func _refresh_tooltip() -> void:
	var lines: Array[String] = []
	if hovered != null:
		lines.append_array(_figure_lines(hovered))
		lines.append("")
	if has_tile_hover and grid.board.has_cell(hovered_coord):
		lines.append_array(_tile_lines(hovered_coord))
	if lines.is_empty():
		_tooltip.visible = false
		return
	_lbl_tooltip.text = "\n".join(lines)
	_tooltip.visible = true
	_tooltip.reset_size()


func _figure_lines(unit: Unit) -> Array[String]:
	var kind_name := {"king": "Король", "commander": "Командир", "pawn": "Пешка"}
	var title := unit.name_ru if unit.name_ru != "" else "Фигура"
	var lines: Array[String] = ["%s · %s игрока %d" % [title, kind_name.get(unit.kind, ""), unit.owner]]
	if unit.wounded:
		lines.append("Ранена.")
	if unit.range > 1:
		lines.append("Дальность атаки: %d кл." % unit.range)
	if unit.ability_text != "":
		lines.append(unit.ability_text)
	else:
		lines.append("Особой способности нет.")
	return lines


func _tile_lines(coord: Vector2i) -> Array[String]:
	if grid.board.has_artifact(coord):
		return ["Артефакт", "Атакуется с первой ночи. Для захвата нужна 4, королю достаточно 3.",
			"Если Артефакт останется на поле к пятому раунду, эффект получат все."]
	if grid.has_cocoon_at(coord):
		return ["Кокон Заражённых", "Занимает клетку. Уничтожается атакой с соседней клетки."]
	var terrain := grid.board.terrain_at(coord)
	var lines: Array[String] = ["Клетка: %s" % grid.terrain_name(terrain)]
	if grid.board.has_barricade(coord):
		lines.append("Баррикада · %d ОЗ" % Board.BARRICADE_HP)
		lines.append("Блокирует движение. Разрушается от любого положительного урона.")
	var effect := grid.terrain_effect(terrain)
	if effect != "":
		lines.append(effect)
	return lines


func _choose(mode: String) -> void:
	if grid == null:
		return
	if grid.client != null:
		if mode == "action":
			grid.request_network_spell_menu()
		else:
			grid.choose_action(mode)
		return
	if mode == "action" and selected != null:
		if selected.abilities.has("cast_spell"):
			_show_spell_menu()
		else:
			grid.status.emit(selected.ability_text)
		return
	grid.choose_action(mode)


func _show_spell_menu() -> void:
	var spells := grid.necromancer_spells()
	if spells.is_empty():
		return
	_spell_menu.clear()
	for spell in spells:
		var index := _spell_menu.item_count
		_spell_menu.add_item("%s (%d эсс.)" % [spell["label"], spell["cost"]])
		_spell_menu.set_item_metadata(index, spell)
		_spell_menu.set_item_disabled(index, not spell["available"])
	var position_below := _actions.get_screen_position() + Vector2(0.0, _actions.size.y + 4.0)
	_spell_menu.popup(Rect2i(Vector2i(position_below), Vector2i(280, 0)))


func _show_elemental_menu() -> void:
	var options: Array = grid.current_elemental_resurrection().get("options", [])
	if options.is_empty():
		return
	_elemental_menu.clear()
	for option in options:
		var index := _elemental_menu.item_count
		_elemental_menu.add_item(str(option["name"]), index)
		_elemental_menu.set_item_metadata(index, option["id"])
	var position_below := _actions.get_screen_position() + Vector2(0.0, _actions.size.y + 4.0)
	_elemental_menu.popup(Rect2i(Vector2i(position_below), Vector2i(190, 0)))


func _refresh_resource() -> void:
	if grid != null and grid.client != null:
		var biomass: Dictionary = grid.client.state.get("biomass", {})
		_lbl_resource.visible = biomass.has(str(grid.client.seat))
		if _lbl_resource.visible:
			_lbl_resource.text = "Биомасса %d" % grid.biomass_balance()
		return
	if grid == null or grid.game == null:
		_lbl_resource.visible = false
		return
	var player := grid.game.current_player
	var faction := str(grid.faction_ids.get(player, ""))
	if faction == "infected":
		_lbl_resource.text = "Биомасса %d" % grid.game.biomass_of(player)
		_lbl_resource.visible = true
	elif faction == "undead":
		_lbl_resource.text = "Эссенция %d" % grid.game.essence_of(player)
		_lbl_resource.visible = true
	else:
		_lbl_resource.visible = false


## Только для отладочного снимка: подсказка в заданной точке, без курсора.
func show_tooltip_at(unit: Unit, at: Vector2) -> void:
	_follow_mouse = false
	_lbl_tooltip.text = "\n".join(_figure_lines(unit))
	_tooltip.reset_size()
	_tooltip.position = at
	_tooltip.visible = true


func _process(_delta: float) -> void:
	if grid != null and grid.client != null and _defend_panel.visible:
		_refresh_defense_countdown()
	_refresh_resource()
	_refresh_nature_energy()
	_refresh_urn()
	_refresh_cocoon()
	_refresh_barricade()
	_refresh_magic_shield()
	_refresh_starting_fusion()
	if _tooltip.visible and _follow_mouse:
		var mouse := get_global_mouse_position()
		var view := get_viewport_rect().size
		var size := _tooltip.size
		var pos := mouse + Vector2(18.0, 18.0)
		pos.x = minf(pos.x, view.x - size.x - 12.0)
		pos.y = minf(pos.y, view.y - size.y - 12.0)
		_tooltip.position = pos.max(Vector2(12.0, 12.0))

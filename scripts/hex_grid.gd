extends Node2D
class_name HexGrid

## Поле, фигуры и ввод. Правила не здесь: что можно — решают Board и Game.

signal status(text: String)
signal unit_selected_changed(unit: Unit)
signal unit_hovered_changed(unit: Unit)
signal action_changed(mode: String)
signal tile_hovered_changed(coord: Vector2i, has_hover: bool)
## Объявлена атака, и защитник может ответить биомассой (+1 броня) — пауза.
signal defense_requested(unit: Unit)
signal crystal_attack_requested(coord: Vector2i)
signal network_selection_changed()
signal network_spell_menu_requested()
signal network_defense_changed()

const SQRT3 := 1.7320508075688772
const MAP_PATH := MatchSetup.MAP_PATH
const ACTION_DOCK_HEIGHT := 144.0

const TERRAIN_FILL := {
	0: Color("#7d8f4a"),  # трава
	1: Color("#4f8fb5"),  # вода
	2: Color("#2f4a2a"),  # лес
	3: Color("#c9822f"),  # укрепление
	4: Color("#9b6fc4"),  # ключевая точка
	5: Color("#d8c34a"),  # флаг
	6: Color("#b3543a"),  # лагерь
	7: Color("#8a5a2a"),  # баррикада
}
## Тайлы из набора артов (assets/tiles). Пропорция flat-top: 2 : sqrt(3).
const TERRAIN_TEXTURE := {
	0: preload("res://assets/tiles/grass.png"),
	1: preload("res://assets/tiles/water.png"),
	2: preload("res://assets/tiles/forest.png"),
	3: preload("res://assets/tiles/fort.png"),
	4: preload("res://assets/tiles/key.png"),
	5: preload("res://assets/tiles/flag.png"),
	6: preload("res://assets/tiles/camp.png"),
}
const OWNER_COLOR := {1: Color("#4a7fd4"), 2: Color("#d4574a"), 3: Color("#4a9e57"), 4: Color("#b26fd4")}
const COLOR_BORDER := Color(0.0, 0.0, 0.0, 0.45)
const COLOR_HOVER := Color("#f0f0f0")
const COLOR_SELECTED := Color("#ffd447")
const COLOR_MOVE_HINT := Color("#ffffff")
const COLOR_ATTACK := Color("#ff6b5a")
const NO_NETWORK_SELECTION := Vector2i(-999999, -999999)

@export var hex_size: float = 42.0
@export var map_radius: int = 3

var board: Board
var game: Game
var hovered: Vector2i = Vector2i.ZERO
var has_hover: bool = false
var selected_unit: Unit = null
var hovered_unit: Unit = null
var legal_cells: Array[Vector2i] = []
var attack_targets: Array[Unit] = []
## Что выбрано в панели действий: "", "move", "attack", "action".
var action_mode: String = ""
var selected_spell: Dictionary = {}
## Усиление атаки биомассой: {"damage": bool, "range": bool}.
var attack_boost: Dictionary = {"damage": false, "range": false}
## Усиление передвижения биомассой: 0..2 клетки.
var move_boost: int = 0
## Кто за какую фракцию играет: player -> id фракции.
var faction_ids: Dictionary = {}
## Открыта пауза «защитник может ответить биомассой» после объявления атаки.
var pending_defense: bool = false
## Сетевой режим (NET-001): клиент и выбранная клетка (без локального Unit).
var client: GameClient = null
var _net_selected: Vector2i = NO_NETWORK_SELECTION
var _spell_activation_pending := false
var _attack_surge := false
var _resurrection_element := ""
var _magnetism_ally := NO_NETWORK_SELECTION
var _defense_reply_id := 0
var _seen_defense_id := 0
var _defense_deadline_ms := -1
var _starting_fusion_deadline_ms := -1
var _map_flag_cells: Array[Vector2i] = []


func _ready() -> void:
	board = Board.new()
	if GameConfig.online and GameConfig.client != null:
		_setup_network()
	else:
		_setup_local()
	get_viewport().size_changed.connect(_fit_to_view)
	_fit_to_view()


## Локальная партия: карта + локальный Game + отряды из меню.
func _setup_local() -> void:
	var map_path := MAP_PATH
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--map="):
			map_path = "res://assets/maps/data/%s.json" % arg.substr(6)
	if not board.load_map(map_path):
		push_warning("карта не загрузилась, показываю тестовый круг")
		board.build_disk(map_radius)

	game = Game.new()
	game.setup(board, null, GameConfig.player_count())
	_place_demo_units()
	game.resolve_ethereald_artifact_at_start()
	game.prepare_starting_fusion()


## Онлайн-партия (NET-001): исходная карта локальная, объекты и ход — с сервера.
func _setup_network() -> void:
	board.load_map(MatchSetup.MAP_PATH)
	_map_flag_cells = MatchSetup.flags(board)
	client = GameConfig.client
	_sync_network_flags()
	_sync_network_artifact()
	_sync_network_barricades()
	_seen_defense_id = int(network_defense().get("id", 0))
	_sync_network_defense_clock(network_defense())
	_sync_starting_fusion_clock()
	client.message_received.connect(_on_network_message)
	client.auto_reconnect = true
	client.recovery_message.connect(_on_connection_recovery)
	set_process(true)


func _on_connection_recovery(text: String) -> void:
	_defense_reply_id = 0
	_spell_activation_pending = false
	network_defense_changed.emit()
	network_selection_changed.emit()
	status.emit(text)


func _process(_delta: float) -> void:
	if client != null:
		client.poll()
		queue_redraw()


## Отряды всех игроков из фракционных листов: по шесть фигур к своим флагам.
## Флаги берутся из карты (клетки TERRAIN_FLAG) и раздаются игрокам 1..N по
## детерминированному порядку (сортировка по q). Заражённые начинают с
## максимумом биомассы, нежить — со стартовой эссенцией и списком призываемых.
func _place_demo_units() -> void:
	var players := range(1, GameConfig.player_count() + 1)
	var rosters := {}
	var factions_data := {}
	for player in players:
		var faction := FactionData.load_file(GameConfig.path_for(player))
		faction_ids[player] = str(faction.get("id", ""))
		factions_data[player] = faction
		rosters[player] = FactionData.roster(faction, 6)

	var flags: Array[Vector2i] = []
	for coord in board.cells.keys():
		if board.terrain_at(coord) == Board.TERRAIN_FLAG:
			flags.append(coord)
	flags.sort_custom(func(a, b): return a.x < b.x)

	if flags.size() < players.size():
		push_warning("на карте флагов %d меньше, чем игроков %d — ставлю заглушки" % [flags.size(), players.size()])
		for player in players:
			game.add_unit(player, Vector2i((player - 1) * 2 - 2, 0), false)
		game.factions = faction_ids.duplicate()
		return

	for player in players:
		if rosters.get(player, []).is_empty():
			push_warning("фракция игрока %d не загрузилась — заглушка" % player)
			game.add_unit(player, flags[player - 1], false)
			continue
		game.add_flag(player, flags[player - 1])
		_place_team(player, flags[player - 1], rosters[player])

	game.factions = faction_ids.duplicate()
	for player in faction_ids.keys():
		if faction_ids[player] == "infected":
			game.start_biomass(player)
		elif faction_ids[player] == "undead":
			game.start_essence(player)
			game.register_summonables(player, FactionData.summonables(factions_data[player]))
		elif faction_ids[player] == "elves":
			game.start_energy(player)
		elif faction_ids[player] == "people":
			game.start_barricades(player)
		elif faction_ids[player] == "elemental":
			game.start_shield(player)
			game.register_fusions(player, FactionData.fusions(FactionData.load_file("res://data/factions/elemental.json")))


func _place_team(player: int, anchor: Vector2i, roster: Array) -> void:
	game.place_roster(player, anchor, roster)


func _fit_to_view() -> void:
	if board.cells.is_empty():
		return
	var view := get_viewport_rect().size
	var board_top := 100.0
	var board_height := maxf(1.0, view.y - board_top - ACTION_DOCK_HEIGHT)
	for _i in 4:
		var b := _pixel_bounds()
		var span: Vector2 = b[1] - b[0]
		if span.x <= 0.0 or span.y <= 0.0:
			break
		var k: float = minf(view.x * 0.88 / span.x, board_height / span.y)
		if absf(k - 1.0) < 0.005:
			break
		hex_size *= k
	var b := _pixel_bounds()
	var center: Vector2 = (b[0] + b[1]) * 0.5
	position = Vector2(view.x * 0.5, board_top + board_height * 0.5) - center
	queue_redraw()


func _pixel_bounds() -> Array:
	var mn := Vector2(INF, INF)
	var mx := Vector2(-INF, -INF)
	for coord in board.cells.keys():
		var p := hex_to_pixel(coord)
		mn = mn.min(p)
		mx = mx.max(p)
	return [mn - Vector2(hex_size, hex_size), mx + Vector2(hex_size, hex_size)]


func hex_to_pixel(coord: Vector2i) -> Vector2:
	return Vector2(
		hex_size * 1.5 * coord.x,
		hex_size * SQRT3 * (coord.y + coord.x * 0.5)
	)


func pixel_to_hex(point: Vector2) -> Vector2i:
	var fq: float = (2.0 / 3.0 * point.x) / hex_size
	var fr: float = (-1.0 / 3.0 * point.x + SQRT3 / 3.0 * point.y) / hex_size
	return _cube_round(fq, fr)


func _cube_round(fq: float, fr: float) -> Vector2i:
	var fs: float = -fq - fr
	var q: int = roundi(fq)
	var r: int = roundi(fr)
	var s: int = roundi(fs)
	var dq: float = absf(q - fq)
	var dr: float = absf(r - fr)
	var ds: float = absf(s - fs)
	if dq > dr and dq > ds:
		q = -r - s
	elif dr > ds:
		r = -q - s
	return Vector2i(q, r)


func _hex_corners(center: Vector2) -> PackedVector2Array:
	var points := PackedVector2Array()
	for i in 6:
		var angle: float = deg_to_rad(60.0 * i)
		points.append(center + Vector2(cos(angle), sin(angle)) * hex_size)
	return points


func _fill_color(coord: Vector2i) -> Color:
	var terrain: int = board.terrain_at(coord)
	var base: Color = TERRAIN_FILL.get(terrain, Color("#666666"))
	if legal_cells.has(coord):
		return base.lerp(COLOR_MOVE_HINT, 0.4)
	return base


func _draw() -> void:
	for coord in board.cells.keys():
		var center := hex_to_pixel(coord)
		var texture: Texture2D = TERRAIN_TEXTURE.get(board.terrain_at(coord))
		if texture != null:
			draw_texture_rect(texture, _hex_rect(center), false)
		else:
			draw_colored_polygon(_hex_corners(center), _fill_color(coord))
		if legal_cells.has(coord):
			draw_colored_polygon(_hex_corners(center), Color(1.0, 1.0, 1.0, 0.28))
		if board.has_barricade(coord):
			_draw_barricade(center)
			if client == null and selected_unit != null and action_mode == "attack":
				if game.can_attack_barricade(selected_unit, coord)["ok"]:
					_draw_outline(coord, COLOR_ATTACK, 3.0)
		if board.has_artifact(coord):
			_draw_artifact(center)
			if client == null and selected_unit != null and action_mode == "attack":
				if game.can_attack_artifact(selected_unit, coord)["ok"]:
					_draw_outline(coord, COLOR_ATTACK, 3.0)

	if selected_unit != null and board.has_cell(selected_unit.coord):
		_draw_outline(selected_unit.coord, COLOR_SELECTED, 3.0)
	if client != null and board.has_cell(_net_selected):
		_draw_outline(_net_selected, COLOR_SELECTED, 3.0)
	if has_hover and board.has_cell(hovered):
		_draw_outline(hovered, COLOR_HOVER, 2.0)
	for target in attack_targets:
		if board.has_cell(target.coord):
			_draw_outline(target.coord, COLOR_ATTACK, 3.0)
	for cell in defensive_castle_cells():
		_draw_outline(cell, COLOR_SELECTED, 4.0)

	if client != null:
		for cocoon in client.state.get("cocoons", []):
			_draw_cocoon(Vector2i(int(cocoon["q"]), int(cocoon["r"])), int(cocoon["owner"]))
		for u in client.state.get("units", []):
			_draw_network_unit(u)
	else:
		for player in game.cocoon:
			var coord: Vector2i = game.cocoon[player]
			_draw_cocoon(coord, int(player))
			if action_mode == "attack" and selected_unit != null and game.can_attack_cocoon(selected_unit, coord)["ok"]:
				_draw_outline(coord, COLOR_ATTACK, 3.0)
		for unit in game.units:
			_draw_unit(unit)


func _draw_barricade(center: Vector2) -> void:
	for offset in [-0.2, 0.0, 0.2]:
		draw_line(center + hex_size * Vector2(-0.46, offset - 0.1),
			center + hex_size * Vector2(0.46, offset + 0.1), Color("#d9a475"), 3.0, true)


func _draw_artifact(center: Vector2) -> void:
	var points := PackedVector2Array([
		center + Vector2(0.0, -0.52) * hex_size,
		center + Vector2(0.34, 0.0) * hex_size,
		center + Vector2(0.0, 0.52) * hex_size,
		center + Vector2(-0.34, 0.0) * hex_size,
	])
	draw_colored_polygon(points, Color("#6545a7"))
	points.append(points[0])
	draw_polyline(points, Color("#f2cf75"), 3.0, true)
	draw_circle(center, hex_size * 0.12, Color("#f2cf75"))


func _draw_cocoon(coord: Vector2i, owner: int) -> void:
	var center := hex_to_pixel(coord)
	var outline := PackedVector2Array()
	for i in 24:
		var angle := TAU * float(i) / 24.0
		outline.append(center + hex_size * Vector2(0.31 * cos(angle), 0.49 * sin(angle)))
	var color: Color = OWNER_COLOR.get(owner, Color.WHITE)
	draw_colored_polygon(outline, color.darkened(0.42))
	outline.append(outline[0])
	draw_polyline(outline, color.lightened(0.4), 2.0, true)
	draw_line(center + hex_size * Vector2(-0.21, 0.08),
		center + hex_size * Vector2(0.21, -0.08), color.lightened(0.4), 2.0, true)


func _hex_rect(center: Vector2) -> Rect2:
	var half_width: float = hex_size
	var half_height: float = hex_size * SQRT3 * 0.5
	return Rect2(center - Vector2(half_width, half_height),
		Vector2(half_width * 2.0, half_height * 2.0))


func _draw_unit(unit: Unit) -> void:
	var center := hex_to_pixel(unit.coord)
	var color: Color = OWNER_COLOR.get(unit.owner, Color.WHITE)
	if unit.wounded:
		color = color.darkened(0.35)
	draw_circle(center, hex_size * 0.52, Color(0, 0, 0, 0.55))
	draw_circle(center, hex_size * 0.46, color)
	var ring := Color(1, 1, 1, 0.85)
	if unit.wounded:
		ring = Color("#ff8a4a")
	draw_arc(center, hex_size * 0.46, 0.0, TAU, 24, ring, 2.0, true)
	if unit.shield:
		draw_arc(center, hex_size * 0.54, 0.0, TAU, 32, Color("#79dfff"), 3.0, true)
	if unit.wounded:
		# отметка раны — косой крест
		var d: float = hex_size * 0.2
		draw_line(center - Vector2(d, d), center + Vector2(d, d), Color(1, 1, 1, 0.9), 2.0)
		draw_line(center + Vector2(d, -d), center - Vector2(d, -d), Color(1, 1, 1, 0.9), 2.0)


## Рисует фигуру из серверного state (словарь), а не из локального Unit.
func _draw_network_unit(u: Dictionary) -> void:
	var center := hex_to_pixel(Vector2i(int(u["q"]), int(u["r"])))
	var color: Color = OWNER_COLOR.get(int(u["owner"]), Color.WHITE)
	if bool(u.get("wounded", false)):
		color = color.darkened(0.35)
	draw_circle(center, hex_size * 0.52, Color(0, 0, 0, 0.55))
	draw_circle(center, hex_size * 0.46, color)
	var ring := Color("#ff8a4a") if bool(u.get("wounded", false)) else Color(1, 1, 1, 0.85)
	draw_arc(center, hex_size * 0.46, 0.0, TAU, 24, ring, 2.0, true)
	if u.get("shield", false):
		draw_arc(center, hex_size * 0.54, 0.0, TAU, 32, Color("#79dfff"), 3.0, true)
	if bool(u.get("wounded", false)):
		var d: float = hex_size * 0.2
		draw_line(center - Vector2(d, d), center + Vector2(d, d), Color(1, 1, 1, 0.9), 2.0)
		draw_line(center + Vector2(d, -d), center - Vector2(d, -d), Color(1, 1, 1, 0.9), 2.0)


func _draw_outline(coord: Vector2i, color: Color, width: float) -> void:
	var points := _hex_corners(hex_to_pixel(coord))
	var outline := points.duplicate()
	outline.append(points[0])
	draw_polyline(outline, color, width, true)


## Выбрать фигуру: подсветки нет, пока игрок не выберет действие справа.
func select_unit(unit: Unit) -> void:
	selected_unit = unit
	_attack_surge = false
	action_mode = ""
	selected_spell.clear()
	attack_boost = {"damage": false, "range": false}
	move_boost = 0
	legal_cells = []
	attack_targets = []
	queue_redraw()
	unit_selected_changed.emit(unit)
	unit_hovered_changed.emit(unit)
	status.emit("«%s» игрока %d — выберите действие под полем" % [_unit_name(unit), unit.owner])


## Действие из панели: передвижение / атака / особое действие.
func choose_action(mode: String) -> void:
	_attack_surge = false
	if client != null:
		if can_select_network_biomass() and mode in ["move", "attack"]:
			action_mode = mode
			attack_boost = {"damage": 0, "range": false}
			move_boost = 0
			action_changed.emit(mode)
		return
	if selected_unit == null or pending_defense:
		return
	if selected_unit.turn_finished:
		status.emit("Фигура уже закончила свой ход.")
		return
	selected_spell.clear()
	match mode:
		"move":
			action_mode = "move"
			move_boost = 0
			legal_cells = game.reachable(selected_unit)
			attack_targets = []
			status.emit("Передвижение: клеток %d. Клик по клетке" % legal_cells.size())
		"attack":
			if not selected_unit.activated and not game.activate(selected_unit):
				status.emit(game.can_activate(selected_unit)["reason"])
				return
			action_mode = "attack"
			attack_targets = game.attackable_targets(selected_unit, _extra_range())
			legal_cells = []
			status.emit("Атака: целей %d. Клик по противнику" % attack_targets.size())
		_:
			action_mode = ""
			legal_cells = []
			attack_targets = []
	action_changed.emit(action_mode)
	queue_redraw()


func active_castle_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	if client != null:
		if int(client.state.get("current_player", 0)) != client.seat or int(client.state.get("winner", 0)) != 0:
			return cells
		if not network_defense().is_empty() or not _network_unit_at(_net_selected).get("can_castle", false):
			return cells
		for cell in board.within_radius(_net_selected, int(client.state.get("castle_range", 1))):
			if cell != _net_selected and int(_network_unit_at(cell).get("owner", 0)) == client.seat:
				cells.append(cell)
	elif selected_unit != null and not pending_defense:
		for cell in board.within_radius(selected_unit.coord, game.castle_range(selected_unit.owner)):
			if game.can_castle(selected_unit, game.unit_at(cell))["ok"]:
				cells.append(cell)
	return cells


func choose_castling() -> void:
	var targets := active_castle_cells()
	if targets.is_empty():
		return
	action_mode = "castle"
	legal_cells = targets
	attack_targets.clear()
	action_changed.emit(action_mode)
	status.emit("Рокировка. Выберите подсвеченного союзника.")
	queue_redraw()


func starting_fusion_player() -> int:
	if client != null:
		return int(client.state.get("starting_fusion", {}).get("player", 0))
	return game.starting_fusion_player if game != null else 0


func can_choose_starting_fusion() -> bool:
	var player := starting_fusion_player()
	return player != 0 and (client == null or client.seat == player)


func starting_fusion_seconds_remaining() -> int:
	if _starting_fusion_deadline_ms < 0:
		return -1
	return ceili(maxi(0, _starting_fusion_deadline_ms - Time.get_ticks_msec()) / 1000.0)


func _sync_starting_fusion_clock() -> void:
	var remaining := int(client.state.get("starting_fusion", {}).get("remaining_ms", -1))
	_starting_fusion_deadline_ms = Time.get_ticks_msec() + remaining if remaining >= 0 else -1


func skip_starting_fusion() -> void:
	if not can_choose_starting_fusion():
		return
	if client != null:
		client.intent("skip_starting_fusion")
	else:
		game.skip_starting_fusion(starting_fusion_player())
		status.emit("Матч начался без предстартового слияния.")
	_clear_selection()


func _starting_fusion_click(coord: Vector2i) -> void:
	if not can_choose_starting_fusion():
		status.emit("Эфиральд выбирает предстартовое слияние.")
		return
	if action_mode == "starting_fusion" and legal_cells.has(coord):
		if client != null:
			client.intent("starting_fusion", {"from": [_net_selected.x, _net_selected.y], "target": [coord.x, coord.y]})
		else:
			var result := game.starting_fusion(selected_unit, game.unit_at(coord))
			status.emit(str(result["reason"]))
		_clear_selection()
		if client == null and has_hover:
			hovered_unit = game.unit_at(hovered)
			unit_hovered_changed.emit(hovered_unit)
		return

	var targets: Array = []
	if client != null:
		targets = _network_unit_at(coord).get("fusion_targets", [])
	else:
		targets = game.fusion_targets(game.unit_at(coord))
	if targets.is_empty():
		status.emit("Слияние до первого хода. Выберите своего базового элементаля.")
		return
	if client != null:
		_net_selected = coord
	else:
		selected_unit = game.unit_at(coord)
	action_mode = "starting_fusion"
	legal_cells.clear()
	for target in targets:
		legal_cells.append(Vector2i(int(target[0]), int(target[1])))
	status.emit("Выберите второго элементаля. Слияние появится на его клетке.")
	queue_redraw()


func fusion_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	var targets: Array
	if client != null:
		if client.seat != int(client.state.get("current_player", 0)) or not network_defense().is_empty():
			return cells
		targets = _network_unit_at(_net_selected).get("fusion_targets", [])
	else:
		targets = game.fusion_targets(selected_unit)
	for target in targets:
		cells.append(Vector2i(int(target[0]), int(target[1])))
	return cells


func choose_fusion() -> void:
	var targets := fusion_cells()
	if targets.is_empty():
		return
	action_mode = "fusion"
	legal_cells = targets
	attack_targets.clear()
	action_changed.emit(action_mode)
	status.emit("Выберите подсвеченную фигуру для слияния.")
	queue_redraw()


func _fuse_at(coord: Vector2i) -> void:
	if not legal_cells.has(coord):
		status.emit("Выберите подсвеченную фигуру для слияния.")
		return
	if client != null:
		client.intent("fuse", {"from": [_net_selected.x, _net_selected.y], "target": [coord.x, coord.y]})
		_clear_selection()
	else:
		var result := game.fuse(selected_unit, game.unit_at(coord), true)
		if result["ok"]:
			_clear_selection()
		status.emit(result["reason"])


func teleport_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	var targets: Array
	if client != null:
		if client.seat != int(client.state.get("current_player", 0)) or not network_defense().is_empty():
			return cells
		targets = _network_unit_at(_net_selected).get("teleport_targets", [])
	else:
		targets = game.teleport_targets(selected_unit)
	for target in targets:
		cells.append(Vector2i(int(target[0]), int(target[1])))
	return cells


func choose_teleport() -> void:
	var targets := teleport_cells()
	if targets.is_empty():
		return
	action_mode = "teleport"
	legal_cells = targets
	attack_targets.clear()
	action_changed.emit(action_mode)
	status.emit("Телепортация. Выберите подсвеченную клетку.")
	queue_redraw()


func _teleport_at(coord: Vector2i) -> void:
	if not legal_cells.has(coord):
		status.emit("Выберите подсвеченную клетку для телепортации.")
		return
	if client != null:
		client.intent("teleport", {"from": [_net_selected.x, _net_selected.y], "target": [coord.x, coord.y]})
		_clear_selection()
		return
	var result := game.teleport(selected_unit, coord, true)
	if result["ok"]:
		select_unit(selected_unit)
	status.emit(result["reason"])


func ice_lance_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	var targets: Array
	if client != null:
		if client.seat != int(client.state.get("current_player", 0)) or not network_defense().is_empty():
			return cells
		targets = _network_unit_at(_net_selected).get("ice_lance_targets", [])
	else:
		targets = game.ice_lance_targets(selected_unit)
	for target in targets:
		cells.append(Vector2i(int(target[0]), int(target[1])))
	return cells


func choose_ice_lance() -> void:
	var targets := ice_lance_cells()
	if targets.is_empty():
		return
	action_mode = "ice_lance"
	legal_cells = targets
	attack_targets.clear()
	action_changed.emit(action_mode)
	status.emit("Ледяной шип. Выберите подсвеченную цель.")
	queue_redraw()


func _ice_lance_at(coord: Vector2i) -> void:
	if not legal_cells.has(coord):
		status.emit("Выберите подсвеченную цель для шипа.")
		return
	if client != null:
		client.intent("ice_lance", {"from": [_net_selected.x, _net_selected.y], "target": [coord.x, coord.y]})
		_clear_selection()
		return
	_apply_attack_declaration(game.declare_ice_lance(selected_unit, coord, true))


func magnetism_options() -> Dictionary:
	if client != null:
		if client.seat != int(client.state.get("current_player", 0)) or not network_defense().is_empty():
			return {}
		return _network_unit_at(_net_selected).get("magnetism", {})
	return game.magnetism_options(selected_unit)


func choose_magnetism() -> void:
	var options := magnetism_options()
	if options.is_empty():
		return
	action_mode = "magnetism_ally"
	attack_targets.clear()
	_magnetism_highlight(options["allies"])
	action_changed.emit(action_mode)
	status.emit("Выберите союзника.")


func _magnetism_highlight(cells: Array) -> void:
	legal_cells.clear()
	for cell in cells:
		legal_cells.append(Vector2i(int(cell[0]), int(cell[1])))
	queue_redraw()


func _magnetism_at(coord: Vector2i) -> void:
	if not legal_cells.has(coord):
		status.emit("Выберите подсвеченную цель притяжения.")
		return
	if action_mode == "magnetism_ally":
		_magnetism_ally = coord
		action_mode = "magnetism_cell"
		_magnetism_highlight(magnetism_options().get("targets", []))
		status.emit("Выберите соседнюю клетку.")
		return
	if client != null:
		client.intent("magnetism", {"from": [_net_selected.x, _net_selected.y],
			"ally": [_magnetism_ally.x, _magnetism_ally.y], "to": [coord.x, coord.y]})
		_clear_selection()
		return
	var result := game.pull_ally(selected_unit, game.unit_at(_magnetism_ally), coord)
	if result["ok"]:
		select_unit(selected_unit)
		if has_hover:
			hovered_unit = game.unit_at(hovered)
			unit_hovered_changed.emit(hovered_unit)
		if _show_pending_combat():
			return
	status.emit(result["reason"])


func current_elemental_resurrection() -> Dictionary:
	if client != null:
		if client.seat != int(client.state.get("current_player", 0)) or not network_defense().is_empty():
			return {}
		return _network_unit_at(_net_selected).get("elemental_resurrection", {})
	if pending_defense:
		return {}
	return game.elemental_resurrection(selected_unit)


func choose_element_for_resurrection(element_id: String) -> void:
	var choice := current_elemental_resurrection()
	if not choice.get("options", []).any(func(option): return option["id"] == element_id):
		return
	_resurrection_element = element_id
	action_mode = "resurrect_elemental"
	legal_cells.clear()
	for cell in choice["targets"]:
		legal_cells.append(Vector2i(int(cell[0]), int(cell[1])))
	attack_targets.clear()
	action_changed.emit(action_mode)
	status.emit("Выберите соседнюю подсвеченную клетку для элементаля.")
	queue_redraw()


func _resurrect_elemental_at(coord: Vector2i) -> void:
	if not legal_cells.has(coord):
		status.emit("Выберите подсвеченную клетку для элементаля.")
		return
	if client != null:
		client.intent("resurrect_elemental", {"from": [_net_selected.x, _net_selected.y],
			"target": [coord.x, coord.y], "element": _resurrection_element})
		_clear_selection()
		return
	var result := game.resurrect_elemental(selected_unit, coord, _resurrection_element, true)
	if result["ok"]:
		select_unit(selected_unit)
	status.emit(str(result["reason"]))


func _active_castle_at(coord: Vector2i) -> void:
	if not legal_cells.has(coord):
		status.emit("Выберите подсвеченного союзника для рокировки.")
		return
	if client != null:
		client.intent("castle", {"from": [_net_selected.x, _net_selected.y], "target": [coord.x, coord.y]})
		_clear_selection()
		return
	var result := game.castle(selected_unit, game.unit_at(coord))
	if result["ok"]:
		select_unit(selected_unit)
		action_changed.emit("")
	status.emit(result["reason"])


func defensive_castle_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	if client != null:
		var defense := network_defense()
		if int(defense.get("player", 0)) == client.seat:
			for coord in defense.get("castle_targets", []):
				cells.append(Vector2i(int(coord[0]), int(coord[1])))
	elif pending_defense:
		for ally in game.castle_defense_targets(game.pending_defender()):
			cells.append(ally.coord)
	return cells


func _defensive_castle_at(coord: Vector2i) -> void:
	if not defensive_castle_cells().has(coord):
		return
	if client != null:
		if _defense_reply_id != 0 or network_defense_remaining_ms() == 0:
			return
		_defense_reply_id = int(network_defense()["id"])
		client.intent("defend_attack", {"defense_id": _defense_reply_id, "castle_target": [coord.x, coord.y]})
		network_defense_changed.emit()
		return
	var result := game.castle_defense(game.pending_defender(), game.unit_at(coord))
	if result["ok"]:
		pending_defense = false
		_finish_attack(result["reason"])


func necromancer_spells() -> Array[Dictionary]:
	if client != null:
		var spells: Array[Dictionary] = []
		var options: Dictionary = client.state.get("necromancy", {}).get("spells", {})
		spells.assign(options.get(str(_net_selected), []))
		return spells
	if pending_defense:
		status.emit("Сначала завершите атаку")
		return []
	if not selected_unit.activated and not game.activate(selected_unit):
		status.emit(game.can_activate(selected_unit)["reason"])
		return []
	var verdict := game.can_act(selected_unit)
	if not verdict["ok"]:
		status.emit(verdict["reason"])
		return []

	return game.necromancer_spells(selected_unit)


func choose_spell(spell: Dictionary) -> void:
	var targets: Array[Vector2i] = []
	if client != null:
		if not can_open_network_spells():
			return
		for coord in spell["targets"]:
			targets.append(Vector2i(int(coord[0]), int(coord[1])))
	else:
		if selected_unit == null or pending_defense:
			return
		targets = game.necromancer_targets(selected_unit, spell)
	if targets.is_empty():
		status.emit("Для этого заклинания сейчас нет доступной цели")
		return
	selected_spell = spell.duplicate()
	action_mode = "spell"
	legal_cells = targets
	attack_targets.clear()
	if client == null:
		action_changed.emit(action_mode)
	status.emit("%s. Выберите подсвеченную клетку" % spell["label"])
	queue_redraw()


func _cast_spell(coord: Vector2i) -> void:
	var result: Dictionary
	match selected_spell["type"]:
		"summon":
			result = game.summon(selected_unit, selected_spell["unit_id"], coord)
		"resurrect":
			result = game.resurrect(selected_unit, selected_spell["unit"], coord)
		"slay":
			result = game.slay(selected_unit, game.unit_at(coord))
	if result["ok"]:
		_clear_selection()
	status.emit(result["reason"])


func _unit_name(unit: Unit) -> String:
	return unit.name_ru if unit.name_ru != "" else "фигура"


## Дополнительная дальность от усиления биомассой.
func _extra_range() -> int:
	return 1 if bool(attack_boost.get("range", false)) else 0


## Усиление атаки биомассой — выбор игрока после нажатия «Атака»:
## 1 биомасса = +1 урон, 2 биомассы = +1 дальность.
func set_attack_boost(damage_up: Variant, range_up: bool) -> void:
	var damage := int(damage_up)
	attack_boost = {"damage": damage, "range": range_up}
	if client != null:
		status.emit("Выберите цель атаки.")
		return
	if action_mode != "attack" or selected_unit == null:
		return
	attack_targets = game.attackable_targets(selected_unit, _extra_range())
	var parts: Array[String] = []
	if damage > 0:
		parts.append("+%d урон" % damage)
	if range_up:
		parts.append("+1 дальность")
	var label := "без усиления" if parts.is_empty() else ", ".join(parts)
	status.emit("Атака %s. Целей %d, биомассы %d" % [
		label, attack_targets.size(), game.biomass_of(game.current_player)])
	queue_redraw()


## Усиление передвижения биомассой: 1 биомасса = +1 клетка (на 1 или 2).
func set_move_boost(extra: int) -> void:
	move_boost = clampi(extra, 0, 2 + biomass_artifact_bonus())
	if client != null:
		status.emit("Выберите клетку для передвижения.")
		return
	if action_mode != "move" or selected_unit == null:
		return
	legal_cells = game.reachable(selected_unit, move_boost)
	var label := "без усиления" if move_boost == 0 else "+%d клетка" % move_boost
	status.emit("Передвижение %s: клеток %d, биомассы %d" % [
		label, legal_cells.size(), game.biomass_of(game.current_player)])
	queue_redraw()


## Ответ защитника на отложенную атаку: усилить броню биомассой или пропустить,
## затем выполнить бросок.
func biomass_artifact_bonus() -> int:
	return int(client.state.get("biomass_bonus", 0)) if client != null else game.biomass_artifact_bonus(game.current_player)


func biomass_balance() -> int:
	if client != null:
		return int(client.state.get("biomass", {}).get(str(client.seat), 0))
	return game.biomass_of(game.current_player)


func can_select_network_biomass() -> bool:
	var unit := _network_unit_at(_net_selected)
	return (int(client.state.get("current_player", 0)) == client.seat
		and int(unit.get("owner", 0)) == client.seat and not unit.get("turn_finished", false)
		and network_defense().is_empty() and int(client.state.get("winner", 0)) == 0
		and biomass_balance() > 0)


func max_armor_boost() -> int:
	if client != null:
		return int(network_defense().get("biomass_armor_max", 0))
	return game.max_biomass_defense(game.pending_defender()) if pending_defense else 0


func can_choose_combat_parity() -> bool:
	if client != null:
		return bool(network_defense().get("crystal_guess", false))
	return pending_defense and (game.pending_crystal_attack() != null or game.can_guess_crystal_defense())


func is_crystal_reaction_attack() -> bool:
	if client != null:
		return bool(network_defense().get("crystal_attack", false))
	return game.pending_crystal_attack() != null


func pending_reaction() -> String:
	if client != null:
		return str(network_defense().get("reaction", ""))
	return str(game.pending_attack.get("reaction", ""))


func choose_defense(boost: Variant, crystal_guess: String = "") -> void:
	if not Game.accepts_crystal_guess(can_choose_combat_parity(), crystal_guess):
		return
	var amount := int(boost)
	if client != null:
		var defense := network_defense()
		if int(defense.get("player", 0)) != client.seat or _defense_reply_id != 0:
			return
		if network_defense_remaining_ms() == 0:
			return
		_defense_reply_id = int(defense["id"])
		client.intent("defend_attack", {"defense_id": _defense_reply_id, "armor_boost": amount,
			"crystal_guess": crystal_guess})
		network_defense_changed.emit()
		return
	if not pending_defense:
		return
	var defender := game.pending_defender()
	if amount > 0 and defender != null:
		var verdict := game.defend_with_biomass(defender, amount)
		if not verdict["ok"]:
			status.emit(verdict["reason"])
			return
	pending_defense = false
	_finish_attack("", crystal_guess)


func _apply_attack_declaration(declaration: Dictionary) -> void:
	if not declaration["ok"]:
		status.emit(declaration["reason"])
		return
	if not declaration["needs_defense"]:
		_finish_attack()
		return
	_show_pending_combat()


func _show_pending_combat() -> bool:
	var responder := game.pending_response_unit()
	if responder == null:
		return false
	pending_defense = true
	action_mode = ""
	attack_targets.clear()
	legal_cells.clear()
	action_changed.emit("")
	queue_redraw()
	defense_requested.emit(responder)
	if can_choose_combat_parity():
		status.emit("Кристалл: выберите чёт или нечёт до броска.")
	else:
		status.emit("Атака объявлена. Защитник может ответить или пропустить.")
	return true


## Выполнить отложенный бросок и показать итог.
func _finish_attack(defense_note: String = "", crystal_guess: String = "") -> void:
	var blow := game.resolve_attack(crystal_guess)
	var continued_move := selected_unit if pending_reaction() == "fort" else null
	_clear_selection()
	if _show_pending_combat():
		if is_instance_valid(continued_move) and game.units.has(continued_move):
			selected_unit = continued_move
		return
	if blow.is_empty():
		return
	if is_instance_valid(continued_move) and game.units.has(continued_move) and not game.winner:
		if not game.magnetism_options(continued_move).is_empty() or (continued_move.activated and not continued_move.attacked):
			select_unit(continued_move)
	var text := _combat_result_text(blow)
	status.emit(text if defense_note.is_empty() else defense_note + ". " + text)


func _combat_result_text(blow: Dictionary) -> String:
	var title := "Атака"
	match blow.get("kind"):
		"explosion", "barricade", "cocoon":
			return str(blow["reason"])
		"fort":
			title = "Удар укрепления"
		"counterattack":
			title = "Контрудар"
	return "%s: урон %d против защиты %d. %s" % [title, int(blow["damage"]), int(blow["defense"]), blow["reason"]]


## Сетевой клик: пустая клетка — движение, занятая цель — атака.
func _network_click(coord: Vector2i, crystal_guess: String = "") -> void:
	if not client.can_send_intent():
		return
	if not network_defense().is_empty():
		_defensive_castle_at(coord)
		return
	if int(client.state.get("current_player", 0)) != client.seat:
		status.emit("Сейчас ход другого игрока.")
		return
	if _spell_activation_pending:
		return
	if action_mode == "barricade":
		_place_selected_barricade(coord)
		return
	if action_mode == "cocoon":
		_place_selected_cocoon(coord)
		return
	if action_mode == "magic_shield":
		_raise_selected_shield(coord)
		return
	if action_mode == "castle":
		_active_castle_at(coord)
		return
	if action_mode == "spell":
		_cast_network_spell(coord)
		return
	if action_mode == "fusion":
		_fuse_at(coord)
		return
	if action_mode == "teleport":
		_teleport_at(coord)
		return
	if action_mode == "ice_lance":
		_ice_lance_at(coord)
		return
	if action_mode in ["magnetism_ally", "magnetism_cell"]:
		_magnetism_at(coord)
		return
	if action_mode == "resurrect_elemental":
		_resurrect_elemental_at(coord)
		return
	var clicked := _network_unit_at(coord)
	if int(clicked.get("owner", 0)) == client.seat:
		_attack_surge = false
		action_mode = ""
		attack_boost = {"damage": 0, "range": false}
		move_boost = 0
		action_changed.emit("")
		_net_selected = coord
		network_selection_changed.emit()
		if can_open_network_spells():
			status.emit("Выбран Некромант. Нажмите «Действие», чтобы выбрать заклинание.")
		else:
			status.emit("Выбрана фигура. Пустая клетка — движение, вражеская цель — атака.")
		queue_redraw()
		return
	if board.has_cell(_net_selected):
		var from := [_net_selected.x, _net_selected.y]
		if clicked.is_empty() and not has_cocoon_at(coord) and not board.has_artifact(coord) \
				and not board.has_barricade(coord) \
				and board.terrain_at(coord) != Board.TERRAIN_FLAG:
			client.intent("move", {"from": from, "to": [coord.x, coord.y], "move_boost": move_boost})
			status.emit("Передвижение отправлено серверу.")
		else:
			var rolled_attack := board.has_barricade(coord) or not clicked.is_empty()
			var attacker := _network_unit_at(_net_selected)
			if rolled_attack and bool(attacker.get("crystal_gamble", false)) and crystal_guess.is_empty():
				crystal_attack_requested.emit(coord)
				return
			client.intent("attack", {"from": from, "target": [coord.x, coord.y], "activate": true,
				"damage_boost": int(attack_boost.get("damage", 0)), "range_boost": bool(attack_boost.get("range", false)),
				"surge": _attack_surge, "crystal_guess": crystal_guess})
			status.emit("Атака отправлена серверу.")
		_clear_selection()
		return
	status.emit("Клетка (%d, %d) · %s" % [coord.x, coord.y, terrain_name(board.terrain_at(coord))])


func _sync_network_flags() -> void:
	if not client.state.has("flags"):
		return
	var active := {}
	for coord in client.state["flags"]:
		active[Vector2i(int(coord[0]), int(coord[1]))] = true
	for cell in _map_flag_cells:
		board.set_terrain(cell, Board.TERRAIN_FLAG if active.has(cell) else Board.TERRAIN_GRASS)


func _sync_network_barricades() -> void:
	if not client.state.has("barricades"):
		return
	board.barricade_objects.clear()
	for object in client.state.get("barricades", []):
		var coord := Vector2i(int(object["q"]), int(object["r"]))
		board.barricade_objects[coord] = int(object["owner"])


func _sync_network_artifact() -> void:
	if not client.state.has("artifact_effects"):
		return
	var position_on_board = client.state.get("artifact")
	board.artifact_position = null if position_on_board == null else Vector2i(
		int(position_on_board[0]), int(position_on_board[1]))


func _network_unit_at(coord: Vector2i) -> Dictionary:
	for unit in client.state.get("units", []):
		if int(unit["q"]) == coord.x and int(unit["r"]) == coord.y:
			return unit
	return {}


func has_cocoon_at(coord: Vector2i) -> bool:
	if client == null:
		return game.has_cocoon(coord)
	for cocoon in client.state.get("cocoons", []):
		if Vector2i(int(cocoon["q"]), int(cocoon["r"])) == coord:
			return true
	return false


func essence_surge_choice() -> Dictionary:
	if client != null:
		if client.seat != int(client.state.get("current_player", 0)) or not network_defense().is_empty():
			return {}
		return _network_unit_at(_net_selected).get("surge", {})
	return game.essence_surge_choice(selected_unit)


func choose_essence_surge() -> void:
	var choice := essence_surge_choice()
	if choice.is_empty():
		return
	if choice["prepare"]:
		if client != null:
			client.intent("prepare_surge", {"from": [_net_selected.x, _net_selected.y]})
		else:
			var result := game.prepare_essence_surge(selected_unit)
			select_unit(selected_unit)
			status.emit(result["reason"])
		return
	if client == null:
		choose_action("attack")
		if action_mode != "attack":
			return
	_attack_surge = true
	status.emit("Всплеск: выберите цель атаки. Кубик 3–4.")


func can_open_network_spells() -> bool:
	var unit := _network_unit_at(_net_selected)
	return (int(client.state.get("current_player", 0)) == client.seat
		and int(client.state.get("winner", 0)) == 0
		and int(unit.get("owner", 0)) == client.seat and bool(unit.get("can_cast_spell", false))
		and not bool(unit.get("turn_finished", false))
		and not bool(unit.get("attacked", false)) and not bool(unit.get("acted", false)))


func request_network_spell_menu() -> void:
	if not can_open_network_spells() or _spell_activation_pending:
		return
	if _network_unit_at(_net_selected).get("activated", false):
		network_spell_menu_requested.emit()
	else:
		_spell_activation_pending = true
		network_selection_changed.emit()
		client.intent("activate", {"from": [_net_selected.x, _net_selected.y]})


func is_spell_activation_pending() -> bool:
	return _spell_activation_pending


func _cast_network_spell(coord: Vector2i) -> void:
	if not legal_cells.has(coord):
		status.emit("Выберите подсвеченную цель заклинания.")
		return
	var fields := {"spell": selected_spell["type"],
		"from": [_net_selected.x, _net_selected.y], "target": [coord.x, coord.y]}
	for key in ["unit_id", "fallen_id"]:
		if selected_spell.has(key):
			fields[key] = selected_spell[key]
	client.intent("cast_spell", fields)
	_clear_selection()


func network_defense() -> Dictionary:
	return client.state.get("pending_defense", {})


func is_defense_reply_pending() -> bool:
	return _defense_reply_id != 0


func network_defense_remaining_ms() -> int:
	if _defense_deadline_ms < 0:
		return -1
	return maxi(0, _defense_deadline_ms - Time.get_ticks_msec())


func _sync_network_defense_clock(defense: Dictionary) -> void:
	_defense_deadline_ms = -1
	if defense.has("remaining_ms"):
		_defense_deadline_ms = Time.get_ticks_msec() + int(defense["remaining_ms"])


func _on_network_message(message: Dictionary) -> void:
	match message.get("type", ""):
		"event":
			var result: Dictionary = message.get("payload", {})
			if result.get("kind") in ["spell", "cocoon", "barricade", "explosion", "flag", "castle", "artifact", "surge", "magic_shield", "fusion", "teleport", "starting_fusion", "resurrect_elemental", "magnetism"]:
				var reason := str(result.get("reason", ""))
				if result.get("defense_timed_out", false):
					reason += " Время ответа истекло."
				status.emit(reason)
			elif result.has("damage") and result.has("defense"):
				var reason := str(result.get("reason", ""))
				if reason.is_empty():
					reason = "Цель защитилась."
				if result.get("defense_timed_out", false):
					reason += " Время ответа истекло."
				status.emit(_combat_result_text(result.merged({"reason": reason}, true)))
		"rejected":
			if _defense_reply_id != 0:
				_defense_reply_id = 0
				network_defense_changed.emit()
			if _spell_activation_pending:
				_spell_activation_pending = false
				network_selection_changed.emit()
			status.emit(str(message.get("reason", "Сервер отклонил действие.")))
		"state":
			var had_starting_fusion := _starting_fusion_deadline_ms >= 0
			_sync_starting_fusion_clock()
			if not had_starting_fusion and _starting_fusion_deadline_ms >= 0:
				if can_choose_starting_fusion():
					status.emit("Выберите двух своих базовых элементалей или начните без слияния.")
				else:
					status.emit("Эфиральд выбирает слияние перед первым ходом.")
			if action_mode == "starting_fusion" and starting_fusion_player() == 0:
				_clear_selection()
			_sync_network_flags()
			_sync_network_artifact()
			_sync_network_barricades()
			if has_hover:
				tile_hovered_changed.emit(hovered, true)
			if action_mode == "barricade" and not barricade_control().get("ok", false):
				_clear_selection()
			if action_mode == "cocoon" and not cocoon_control().get("ok", false):
				_clear_selection()
			if action_mode == "magic_shield" and not shield_control().get("ok", false):
				_clear_selection()
			var defense := network_defense()
			_sync_network_defense_clock(defense)
			var defense_id := int(defense.get("id", 0))
			if defense_id != _seen_defense_id:
				_seen_defense_id = defense_id
				_defense_reply_id = 0
				if defense_id != 0:
					_clear_selection()
					if bool(defense.get("crystal_guess", false)):
						var own_choice := int(defense["player"]) == client.seat
						status.emit("Кристалл: выберите чёт или нечёт до броска." if own_choice
							else "Ждём, пока владелец Кристалла выберет чётность.")
					elif int(defense["player"]) == client.seat:
						status.emit("Атака объявлена. Выберите ответ или пропустите.")
					else:
						status.emit("Атака объявлена. Ждём ответа защитника.")
				network_defense_changed.emit()
			if action_mode == "starting_fusion":
				return
			if _net_selected != NO_NETWORK_SELECTION and (int(client.state.get("current_player", 0)) != client.seat
					or int(client.state.get("winner", 0)) > 0
					or int(_network_unit_at(_net_selected).get("owner", 0)) != client.seat):
				_clear_selection()
			elif _spell_activation_pending and _network_unit_at(_net_selected).get("activated", false):
				_spell_activation_pending = false
				network_selection_changed.emit()
				network_spell_menu_requested.emit()
			elif _net_selected != NO_NETWORK_SELECTION:
				network_selection_changed.emit()


func choose_crystal_attack(coord: Vector2i, crystal_guess: String) -> void:
	if Game.is_crystal_guess(crystal_guess):
		_click(coord, crystal_guess)


func _click(coord: Vector2i, crystal_guess: String = "") -> void:
	if match_winner() != 0:
		return
	if not board.has_cell(coord):
		return
	if starting_fusion_player() != 0:
		_starting_fusion_click(coord)
		return
	if client != null:
		_network_click(coord, crystal_guess)
		return
	if pending_defense:
		_defensive_castle_at(coord)
		return
	if action_mode == "barricade":
		_place_selected_barricade(coord)
		return
	if action_mode == "cocoon":
		_place_selected_cocoon(coord)
		return
	if action_mode == "magic_shield":
		_raise_selected_shield(coord)
		return
	if action_mode == "castle":
		_active_castle_at(coord)
		return
	if action_mode == "spell":
		_cast_spell(coord)
		return
	if action_mode == "fusion":
		_fuse_at(coord)
		return
	if action_mode == "teleport":
		_teleport_at(coord)
		return
	if action_mode == "ice_lance":
		_ice_lance_at(coord)
		return
	if action_mode in ["magnetism_ally", "magnetism_cell"]:
		_magnetism_at(coord)
		return
	if action_mode == "resurrect_elemental":
		_resurrect_elemental_at(coord)
		return

	var clicked := game.unit_at(coord)
	if clicked != null and clicked.owner == game.current_player:
		select_unit(clicked)
		return

	if selected_unit != null and clicked != null and action_mode == "attack" and attack_targets.has(clicked):
		if selected_unit.abilities.has("crystal_gamble") and crystal_guess.is_empty():
			crystal_attack_requested.emit(coord)
			return
		var decl := game.declare_attack(selected_unit, clicked, int(attack_boost.get("damage", 0)),
			bool(attack_boost.get("range", false)), _attack_surge, crystal_guess)
		_apply_attack_declaration(decl)
		return

	if selected_unit != null and action_mode == "attack" and board.has_barricade(coord):
		if selected_unit.abilities.has("crystal_gamble") and crystal_guess.is_empty() \
				and game.can_attack_barricade(selected_unit, coord)["ok"]:
			crystal_attack_requested.emit(coord)
			return
		var result := game.attack_barricade(selected_unit, coord, crystal_guess)
		if result["destroyed"]:
			_clear_selection()
		status.emit(result["reason"])
		return

	if selected_unit != null and action_mode == "attack" and game.has_cocoon(coord):
		var result := game.attack_cocoon(selected_unit, coord)
		if result["destroyed"]:
			_clear_selection()
		status.emit(result["reason"])
		return

	if selected_unit != null and action_mode == "attack" and board.has_artifact(coord):
		var result := game.attack_artifact(selected_unit, coord)
		if result["roll"] > 0:
			_clear_selection()
		status.emit(result["reason"])
		return

	if selected_unit != null and game.has_flag(coord) and game.flag_owner(coord) != game.current_player:
		var flag_verdict := game.can_attack_flag(selected_unit, coord)
		if not flag_verdict["ok"]:
			status.emit(flag_verdict["reason"])
			return
		var blow_flag := game.attack_flag(selected_unit, coord)
		_clear_selection()
		status.emit(blow_flag["reason"])
		return

	if selected_unit != null and action_mode == "move":
		var mover := selected_unit
		var verdict := game.move_with_biomass(mover, coord, move_boost)
		if not verdict["ok"]:
			status.emit(verdict["reason"])
			return
		action_mode = ""
		move_boost = 0
		legal_cells.clear()
		attack_targets.clear()
		queue_redraw()
		if _show_pending_combat():
			return
		var note := _reaction_note()
		if not game.units.has(mover):
			_clear_selection()
			status.emit("Фигура погибла от реакции укрепления.%s" % note)
			return
		if not game.magnetism_options(mover).is_empty():
			select_unit(mover)
			status.emit("Магнетизм передвинулся. Можно притянуть союзника.%s" % note)
		elif mover.activated and not mover.attacked:
			status.emit("Фигура перешла. Можно атаковать соседнюю цель или нажать пробел%s" % note)
		else:
			_clear_selection()
			status.emit("Фигура перешла. Нажмите пробел, чтобы передать ход%s" % note)
		return

	if selected_unit != null and clicked != null:
		status.emit("Выберите действие справа: «атака», чтобы ударить по цели")
		return

	status.emit("Клетка (%d, %d) · %s" % [coord.x, coord.y, terrain_name(board.terrain_at(coord))])


func _clear_selection() -> void:
	_resurrection_element = ""
	_magnetism_ally = NO_NETWORK_SELECTION
	_attack_surge = false
	_net_selected = NO_NETWORK_SELECTION
	_spell_activation_pending = false
	selected_unit = null
	action_mode = ""
	selected_spell.clear()
	attack_boost = {"damage": false, "range": false}
	move_boost = 0
	pending_defense = false
	legal_cells.clear()
	attack_targets.clear()
	queue_redraw()
	unit_selected_changed.emit(null)
	if has_hover:
		tile_hovered_changed.emit(hovered, true)
	if client != null:
		network_selection_changed.emit()


## Подпись о реакции укрепления после перехода (ADR-002).
func _reaction_note() -> String:
	if game.last_fort_reactions.is_empty():
		return ""
	var parts: Array[String] = []
	for blow in game.last_fort_reactions:
		parts.append("урон %d против защиты %d (%s)" % [
			blow["damage"], blow["defense"], blow["reason"]])
	return " Реакция укрепления: " + "; ".join(parts) + "."


func terrain_name(terrain: int) -> String:
	match terrain:
		Board.TERRAIN_GRASS:
			return "трава"
		Board.TERRAIN_WATER:
			return "вода"
		Board.TERRAIN_FOREST:
			return "лес"
		Board.TERRAIN_FORT:
			return "укрепление"
		Board.TERRAIN_KEY:
			return "ключевая точка"
		Board.TERRAIN_FLAG:
			return "флаг"
		Board.TERRAIN_CAMP:
			return "лагерь"
		Board.TERRAIN_BARRICADE:
			return "баррикада"
		_:
			return "?"


## Человекочитаемый эффект террейна — для подсказки при наведении на клетку.
func terrain_effect(terrain: int) -> String:
	match terrain:
		Board.TERRAIN_FOREST:
			return "+1 к защите при атаке в упор."
		Board.TERRAIN_FORT:
			return "+1 к защите; стоящая здесь фигура бьёт каждого врага, остановившегося рядом."
		Board.TERRAIN_KEY:
			return "Ключевая точка: +1 очко за свою фигуру в начале хода."
		Board.TERRAIN_WATER:
			return "Непроходима (ADR-001)."
		Board.TERRAIN_FLAG:
			return "Препятствие; уничтожается броском 4 (король 3-4), +3 очка."
		Board.TERRAIN_CAMP:
			return "Лагерь: зона развёртывания."
		_:
			return ""


## Позиция гекса фигуры в экранных координатах — для панели ответа защитника.
func figure_screen_pos(unit: Unit) -> Vector2:
	return to_global(hex_to_pixel(unit.coord))


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var coord := pixel_to_hex(make_input_local(event).position)
		if board.has_cell(coord):
			if not has_hover or hovered != coord:
				hovered = coord
				has_hover = true
				queue_redraw()
				tile_hovered_changed.emit(hovered, true)
		elif has_hover:
			has_hover = false
			queue_redraw()
			tile_hovered_changed.emit(hovered, false)
		var under_cursor: Unit = null
		if board.has_cell(coord) and game != null:
			under_cursor = game.unit_at(coord)
		if under_cursor != hovered_unit:
			hovered_unit = under_cursor
			unit_hovered_changed.emit(under_cursor)
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_click(pixel_to_hex(make_input_local(event).position))
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			if client == null and pending_defense:
				return
			_clear_selection()
			status.emit("Выбор снят")
	elif event is InputEventKey and event.pressed and event.keycode == KEY_SPACE:
		end_turn()


func urn_state() -> Dictionary:
	if client != null:
		return client.state.get("urns", {}).get(str(client.seat), {})
	if game != null and game.factions.get(game.current_player) == "undead":
		return game.urn_state(game.current_player)
	return {}


func use_urn_of_souls() -> void:
	if client != null:
		client.intent("use_urn_of_souls")
	elif game != null:
		var result := game.use_urn_of_souls(game.current_player)
		status.emit(result["reason"])


func barricade_control() -> Dictionary:
	if client != null:
		if int(client.state.get("current_player", 0)) != client.seat:
			return {}
		return client.state.get("barricade_control", {})
	if game == null or game.winner != 0 or game.factions.get(game.current_player) != "people":
		return {}
	var control := game.can_use_barricade(game.current_player)
	control["remaining"] = game.barricades_of(game.current_player)
	return control


func choose_barricade_placement() -> void:
	var control := barricade_control()
	if not control.get("ok", false):
		return
	var targets: Array[Vector2i] = []
	if client != null:
		for coord in control.get("targets", []):
			targets.append(Vector2i(int(coord[0]), int(coord[1])))
	else:
		targets = game.barricade_placements(game.current_player)
	if targets.is_empty():
		status.emit("Рядом со своими фигурами нет свободной клетки для баррикады.")
		return
	_clear_selection()
	action_mode = "barricade"
	legal_cells = targets
	status.emit("Выберите подсвеченную клетку для баррикады.")
	queue_redraw()


func _place_selected_barricade(coord: Vector2i) -> void:
	if not legal_cells.has(coord):
		status.emit("Поставьте баррикаду на подсвеченную клетку.")
		return
	if client != null:
		client.intent("place_barricade", {"target": [coord.x, coord.y]})
		_clear_selection()
		status.emit("Постановка баррикады отправлена серверу.")
	else:
		var result := game.place_barricade(game.current_player, coord)
		if result["ok"]:
			_clear_selection()
		status.emit(result["reason"])


func cocoon_control() -> Dictionary:
	if client != null:
		if int(client.state.get("current_player", 0)) != client.seat:
			return {}
		return client.state.get("cocoon_control", {})
	if game == null or game.winner != 0 or game.factions.get(game.current_player) != "infected":
		return {}
	var control := game.can_use_cocoon(game.current_player)
	control["used"] = bool(game.cocoon_used.get(game.current_player, false))
	return control


func choose_cocoon_placement() -> void:
	var control := cocoon_control()
	if not control.get("ok", false):
		return
	var targets: Array[Vector2i] = []
	if client != null:
		for coord in control.get("targets", []):
			targets.append(Vector2i(int(coord[0]), int(coord[1])))
	else:
		targets = game.cocoon_placements(game.current_player)
	if targets.is_empty():
		status.emit("Рядом со своими фигурами нет свободной клетки для кокона.")
		return
	_clear_selection()
	action_mode = "cocoon"
	legal_cells = targets
	status.emit("Выберите подсвеченную клетку для кокона.")
	queue_redraw()


func _place_selected_cocoon(coord: Vector2i) -> void:
	if not legal_cells.has(coord):
		status.emit("Поставьте кокон на подсвеченную клетку.")
		return
	if client != null:
		client.intent("place_cocoon", {"target": [coord.x, coord.y]})
		_clear_selection()
	else:
		var result := game.place_cocoon(game.current_player, coord)
		if result["ok"]:
			_clear_selection()
		status.emit(result["reason"])


func shield_control() -> Dictionary:
	if client != null:
		if int(client.state.get("current_player", 0)) != client.seat:
			return {}
		return client.state.get("shield_control", {})
	return game.shield_control(game.current_player) if game != null else {}


func choose_magic_shield() -> void:
	var control := shield_control()
	if not control.get("ok", false):
		return
	_clear_selection()
	action_mode = "magic_shield"
	for coord in control["targets"]:
		legal_cells.append(Vector2i(int(coord[0]), int(coord[1])))
	status.emit("Выберите подсвеченную фигуру для Магического щита.")
	queue_redraw()


func _raise_selected_shield(coord: Vector2i) -> void:
	if not legal_cells.has(coord):
		status.emit("Выберите подсвеченного элементаля или слияние.")
		return
	if client != null:
		client.intent("use_magic_shield", {"target": [coord.x, coord.y]})
		_clear_selection()
	else:
		var result := game.use_shield(game.current_player, game.unit_at(coord))
		if result["ok"]:
			_clear_selection()
		status.emit(result["reason"])


## Текущая атака может требовать ответа защитника даже после набора победных очков.
func match_winner() -> int:
	if client != null:
		return int(client.state.get("winner", 0)) if network_defense().is_empty() else 0
	return game.winner if not pending_defense else 0


## Передать ход: пробел или кнопка «Конец хода» в HUD (на мобильных пробела нет).
func end_turn() -> void:
	if match_winner() != 0:
		return
	if starting_fusion_player() != 0:
		status.emit("Сначала завершите предстартовый выбор Эфиральда.")
		return
	if client != null:
		if not client.can_send_intent():
			return
		if not network_defense().is_empty():
			status.emit("Дождитесь ответа защитника.")
			return
		client.intent("end_turn")
		_clear_selection()
		status.emit("Ход передан (ждём сервер).")
		queue_redraw()
		return
	if pending_defense:
		status.emit("Дождитесь ответа защитника.")
		return
	var artifact_players := game.artifact_effects.size()
	game.end_turn()
	_clear_selection()
	var note := " Эффект Артефакта доступен всем." if artifact_players < game.artifact_effects.size() else ""
	status.emit("Ход передан игроку %d (раунд %d).%s" % [game.current_player, game.round_number, note])

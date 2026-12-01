extends SceneTree

const PORT := 8135

var failures := 0
var checks := 0
var server := GameServer.new()
var clients: Array[GameClient] = []


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	_check("сервер слушает", server.listen(PORT) == OK)
	for i in 4:
		var client := GameClient.new()
		client.connect_to_server("ws://127.0.0.1:%d/" % PORT)
		clients.append(client)
	_pump()
	clients[0].create_room()
	_pump()
	var token := clients[0].room_token
	for i in range(1, 4):
		clients[i].join_room(token)
	_pump()
	if not server.rooms.has(token) or not server.rooms[token].has("game"):
		_check("комната стартовала", false)
	else:
		_test_spells(server.rooms[token]["game"])
	server.stop()
	for client in clients:
		client.ws.close()
	print("РЕЗУЛЬТАТ: %d проверок, провалов %d" % [checks, failures])
	quit(0 if failures == 0 else 1)


func _test_spells(game: Game) -> void:
	var caster: Unit
	for unit in game.units_of(2):
		if unit.abilities.has("cast_spell"):
			caster = unit
			break
	if caster == null:
		_check("есть Некромант нежити", false)
		return

	# Стартовый отряд расставляется случайно. Для двух разных заклинаний
	# выбираем две свободные клетки, чтобы призыв не занял цель воскрешения.
	var caster_cell := Vector2i.ZERO
	var empty := Vector2i(1, 0)
	var resurrection_cell := Vector2i(-1, 0)
	for coord in [caster_cell, empty, resurrection_cell]:
		if not game.board.has_cell(coord) or game.unit_at(coord) != null:
			_check("клетки тестовой расстановки свободны", false)
			return
		game.board.set_terrain(coord, Board.TERRAIN_GRASS)
	caster.coord = caster_cell
	var from := _coords(caster.coord)
	_check("есть соседняя клетка для призыва", game.board.distance(caster.coord, empty) == 1)
	var summon := {"spell": "summon", "from": from, "target": _coords(empty), "unit_id": "miner"}
	game.essence[2] = 4
	var undead := clients[1]
	GameConfig.online = true
	GameConfig.client = undead
	var scene := preload("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	var grid: HexGrid = scene.get_node("HexGrid")
	var hud: Hud = scene.get_node("UI/Hud")
	grid._click(caster.coord)
	_check("в чужой ход кнопки заклинаний нет", not hud._btn_action.is_visible_in_tree())
	undead.intent("cast_spell", summon)
	_pump()
	_check("чужой ход отклонён", _rejection(undead).contains("другого"))
	clients[0].intent("end_turn")
	_pump()
	for unit in game.units_of(2):
		if not unit.abilities.has("cast_spell"):
			var wrong_caster := summon.duplicate()
			wrong_caster["from"] = _coords(unit.coord)
			undead.intent("cast_spell", wrong_caster)
			_pump()
			_check("другая фигура нежити не может читать заклинание", _rejection(undead).contains("Некроманта"))
			break
	undead.intent("cast_spell", summon)
	_pump()
	_check("неактивированный Некромант не колдует", _rejection(undead).contains("активирована"))
	var malformed := summon.duplicate()
	malformed["target"] = ["not a coordinate", {}]
	undead.intent("cast_spell", malformed)
	_pump()
	_check("сервер отклоняет неверные координаты", _rejection(undead).contains("координаты"))
	_check("отказы не потратили действие или эссенцию", not caster.acted and game.essence_of(2) == 4)

	_pick_spell(grid, hud, caster.coord, empty, "Призыв: Шахтёр")
	_pump()
	_check("сервер призвал шахтёра и списал 2 эссенции", game.unit_at(empty) != null and game.essence_of(2) == 2)
	for i in 4:
		var client := clients[i]
		_check("клиент %d получил одно событие и состояние призыва" % (i + 1),
			client.events.size() == 1 and client.events[0].get("spell") == "summon"
			and _has_unit(client.state, empty, "Шахтёр"))
	undead.intent("cast_spell", summon)
	_pump()
	_check("повторное заклинание в тот же ход отклонено", _rejection(undead).contains("уже действовала"))

	var victim: Unit
	for unit in game.units_of(1):
		if unit.kind != "king":
			victim = unit
			break
	if victim == null:
		_check("есть цель для уничтожения", false)
		return
	var victim_coord := victim.coord
	_next_turn_for_undead()
	game.essence[2] = 4
	_pick_spell(grid, hud, caster.coord, victim_coord, "Уничтожить фигуру")
	_pump()
	_check("сетевая команда уничтожения", not game.units.has(victim)
		and game.essence_of(2) == 0 and game.scores[2] >= 1)
	_check("все клиенты увидели уничтожение", clients.all(func(client: GameClient):
		return not _has_unit(client.state, victim_coord, victim.name_ru)))

	_next_turn_for_undead()
	game.essence[2] = 4
	var fallen := Unit.new(2, empty)
	fallen.name_ru = "Павший страж"
	game.graveyard.append(fallen)
	undead.intent("activate", {"from": from})
	_pump()
	var necromancy: Dictionary = undead.state.get("necromancy", {})
	var fallen_id := ""
	for entry in necromancy.get("fallen", []):
		if entry.get("name") == fallen.name_ru:
			fallen_id = str(entry["id"])
	_check("сервер передал идентификатор своей погибшей фигуры", not fallen_id.is_empty())
	_check("сервер не показал противнику список погибших",
		not clients[0].state.has("necromancy"))
	empty = resurrection_cell
	var resurrect := {"spell": "resurrect", "from": from, "target": _coords(empty), "fallen_id": fallen_id}
	var wrong_fallen := resurrect.duplicate()
	wrong_fallen["fallen_id"] = str(victim.get_instance_id())
	undead.intent("cast_spell", wrong_fallen)
	_pump()
	_check("нельзя воскресить чужую фигуру по её идентификатору",
		_rejection(undead).contains("погибшей фигуры") and game.essence_of(2) == 4)
	_pick_spell(grid, hud, caster.coord, empty, "Воскрешение: Павший страж")
	_pump()
	_check("сетевая команда воскрешает выбранную фигуру раненой",
		game.unit_at(empty) == fallen and fallen.wounded and game.essence_of(2) == 2)
	_check("все клиенты получили воскрешённую фигуру", clients.all(func(client: GameClient):
		return _has_unit(client.state, empty, fallen.name_ru)))
	scene.queue_free()
	GameConfig.online = false
	GameConfig.client = null


func _pick_spell(grid: HexGrid, hud: Hud, caster: Vector2i, target: Vector2i, label: String) -> void:
	grid._click(caster)
	_check("кнопка сетевого действия видна", hud._btn_action.is_visible_in_tree())
	hud._btn_action.pressed.emit()
	_pump()
	var menu := hud.get_node("SpellMenu") as PopupMenu
	_check("открылось сетевое меню", menu.visible)
	if not menu.visible:
		return
	for i in menu.item_count:
		if menu.get_item_text(i).begins_with(label) and not menu.is_item_disabled(i):
			menu.id_pressed.emit(menu.get_item_id(i))
			menu.hide()
			_check("цель подсвечена: %s" % label, grid.legal_cells.has(target))
			grid._click(caster)
			_check("ошибочный клик сохраняет выбор заклинания", grid.legal_cells.has(target))
			grid._click(target)
			return
	_check("в меню есть доступное заклинание: %s" % label, false)
	menu.hide()


func _next_turn_for_undead() -> void:
	for seat in [2, 3, 4, 1]:
		clients[seat - 1].intent("end_turn")
		_pump()


func _coords(coord: Vector2i) -> Array:
	return [coord.x, coord.y]


func _has_unit(state: Dictionary, coord: Vector2i, figure_name: String) -> bool:
	for unit in state.get("units", []):
		if Vector2i(int(unit["q"]), int(unit["r"])) == coord and unit["name"] == figure_name:
			return true
	return false


func _rejection(client: GameClient) -> String:
	return str(client.last("rejected").get("reason", ""))


func _pump() -> void:
	for i in 40:
		server.poll()
		for client in clients:
			client.poll()
		OS.delay_msec(2)


func _check(label: String, condition: bool) -> void:
	checks += 1
	if condition:
		print("  OK   %s" % label)
	else:
		failures += 1
		print("  FAIL %s" % label)

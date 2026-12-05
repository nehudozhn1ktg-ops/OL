extends SceneTree

## NET-001, сквозной тест: 4 независимых клиента подключаются, входят в комнату,
## сервер строит матч, каждый игрок ходит (move + end_turn) два раунда.
## Запуск: godot --headless --path . --script res://tests/e2e_game.gd

const PORT := 8130

var failures: int = 0
var checks: int = 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_e2e()
	print("")
	print("РЕЗУЛЬТАТ: %d проверок, провалов %d" % [checks, failures])
	quit(0 if failures == 0 else 1)


func _check(name: String, condition: bool, detail: String = "") -> void:
	checks += 1
	if condition:
		print("  OK   %s" % name)
	else:
		failures += 1
		print("  FAIL %s %s" % [name, detail])


func _pump(server: GameServer, clients: Array, ms: int) -> void:
	var t := 0
	while t < ms:
		server.poll()
		for c in clients:
			c.poll()
		OS.delay_msec(2)
		t += 2


## Свободная проходимая соседняя клетка для неходившей фигуры владельца.
func _find_move(state: Dictionary, owner: int) -> Array:
	var board := Board.new()
	board.load_map(MatchSetup.MAP_PATH)
	var occupied := {}
	for u in state.get("units", []):
		occupied[Vector2i(int(u["q"]), int(u["r"]))] = true
	for u in state.get("units", []):
		if int(u.get("owner", 0)) != owner:
			continue
		if bool(u.get("moved", false)):
			continue
		var from := Vector2i(int(u["q"]), int(u["r"]))
		for nb in board.neighbors(from):
			if board.is_passable(nb) and not occupied.has(nb):
				return [[from.x, from.y], [nb.x, nb.y]]
	return []


func _unit_at(state: Dictionary, q: int, r: int, owner: int) -> bool:
	for u in state.get("units", []):
		if int(u.get("owner", 0)) == owner and int(u["q"]) == q and int(u["r"]) == r:
			return true
	return false


func _test_e2e() -> void:
	print("Сквозной: 4 клиента, 2 раунда ходов")
	var server := GameServer.new()
	_check("сервер слушает", server.listen(PORT) == OK)

	var clients: Array[GameClient] = []
	for i in 4:
		var c := GameClient.new()
		c.connect_to_server("ws://127.0.0.1:%d/" % PORT)
		clients.append(c)
	_pump(server, clients, 1500)
	_check("4 клиента подключены", server.peer_count() == 4)

	clients[0].create_room()
	_pump(server, clients, 300)
	var token := clients[0].room_token
	_check("комната создана (токен 32)", token.length() == 32)
	for i in range(1, 4):
		clients[i].join_room(token)
	_pump(server, clients, 600)
	for i in 4:
		_check("клиент %d получил место %d" % [i + 1, i + 1],
			clients[i].seat == i + 1 and not clients[i].state.is_empty())

	var moved_total := 0
	for round_i in 2:
		for i in 4:
			var mv := _find_move(clients[i].state, i + 1)
			if not mv.is_empty():
				clients[i].intent("move", {"from": mv[0], "to": mv[1]})
				_pump(server, clients, 300)
				var st := clients[i].state
				var gone := not _unit_at(st, mv[0][0], mv[0][1], i + 1)
				var arrived := _unit_at(st, mv[1][0], mv[1][1], i + 1)
				_check("р%d игрок %d: фигура перешла" % [round_i + 1, i + 1], gone and arrived)
				moved_total += 1
			clients[i].intent("end_turn")
			_pump(server, clients, 300)

	_check("за 2 раунда сделано 8 ходов", moved_total == 8, "=%d" % moved_total)
	var st := clients[0].state
	_check("раунд 3 (2 полных цикла)", int(st.get("turn_number", 0)) == 3)
	_check("снова ходит игрок 1", int(st.get("current_player", 0)) == 1)
	_check("фигур по-прежнему 24", int(st.get("units", []).size()) == 24)

	_test_attack_from_game_scene(server, clients, token)

	server.stop()
	for c in clients:
		c.ws.close()


func _test_attack_from_game_scene(server: GameServer, clients: Array[GameClient], token: String) -> void:
	var game: Game = server.rooms[token]["game"]
	var attacker: Unit
	var defender: Unit
	for unit in game.units:
		if unit.owner == 1 and unit.can_attack and attacker == null:
			attacker = unit
		if unit.owner == 2 and defender == null:
			defender = unit
	_check("есть фигуры для сетевой атаки через сцену", attacker != null and defender != null)
	if attacker == null or defender == null:
		return

	var nearby: Array[Vector2i] = []
	for cell: Vector2i in game.board.cells:
		if not game.board.is_passable(cell) or game.unit_at(cell) != null:
			continue
		if game.board.distance(cell, defender.coord) <= game.attack_range(attacker):
			continue
		for neighbor in game.board.neighbors(cell):
			if game.board.is_passable(neighbor) and game.unit_at(neighbor) == null:
				nearby = [cell, neighbor]
				break
		if not nearby.is_empty():
			break
	_check("подготовлены клетки для проверки дальности", not nearby.is_empty())
	if nearby.is_empty():
		return
	attacker.coord = nearby[0]
	server._broadcast(token, {"type": "state", "payload": server._state(token)})
	_pump(server, clients, 100)

	var scenes: Array[Node] = []
	for client in clients:
		GameConfig.online = true
		GameConfig.client = client
		var scene := preload("res://scenes/main.tscn").instantiate()
		root.add_child(scene)
		scenes.append(scene)
	GameConfig.online = false
	GameConfig.client = null
	var grid: HexGrid = scenes[0].get_node("HexGrid")
	var hint: Label = scenes[0].get_node("UI/Hint")

	grid._click(attacker.coord)
	grid._click(defender.coord)
	_pump(server, clients, 200)
	_check("отказ по дальности виден в интерфейсе", hint.text.contains("дальности"))
	_check("отказ не расходует активацию и не создаёт событие боя",
		not attacker.activated and clients[0].events.is_empty())

	defender.coord = nearby[1]
	server._broadcast(token, {"type": "state", "payload": server._state(token)})
	_pump(server, clients, 100)
	grid._click(attacker.coord)
	grid._click(defender.coord)
	_pump(server, clients, 200)
	_check("клик по противнику активирует фигуру и проводит атаку", attacker.activated and attacker.attacked)
	var same_result := true
	for i in clients.size():
		var player_hint: Label = scenes[i].get_node("UI/Hint")
		same_result = same_result and clients[i].events.size() == 1 and clients[i].events == clients[0].events
		same_result = same_result and player_hint.text == hint.text
	_check("все четыре игровых экрана показывают один результат боя",
		same_result and hint.text.begins_with("Атака: урон"))
	_test_flag_from_game_scene(server, clients, token, scenes)
	_test_castling_from_game_scene(server, clients, token, scenes)
	_test_artifact_capture_and_release(server, clients, token, scenes)
	_test_castling_after_capture(server, clients, token, scenes)
	_test_artifact_biomass(server, clients, token, scenes)
	_test_artifact_surge(server, clients, token, scenes)
	_test_magic_shield(server, clients, token, scenes)
	for scene in scenes:
		scene.free()


func _test_flag_from_game_scene(server: GameServer, clients: Array[GameClient], token: String,
		scenes: Array[Node]) -> void:
	var game: Game = server.rooms[token]["game"]
	var grid: HexGrid = scenes[0].get_node("HexGrid")
	var flag := game.flag_of(2)
	var adjacent := Vector2i.ZERO
	for neighbor in game.board.neighbors(flag):
		if game.board.is_passable(neighbor):
			adjacent = neighbor
			break
	var pawn: Unit
	var king: Unit
	for unit in game.units:
		if unit.owner != 1 or not unit.can_attack:
			continue
		if unit.is_king():
			king = unit
		elif pawn == null:
			pawn = unit
	_check("подготовлены две фигуры и соседняя с флагом клетка",
		pawn != null and king != null and adjacent != Vector2i.ZERO)
	if pawn == null or king == null or adjacent == Vector2i.ZERO:
		return
	var occupied := game.unit_at(adjacent)
	if occupied != null and occupied != pawn:
		occupied.coord = pawn.coord
	pawn.coord = adjacent
	game.begin_turn()
	var initial_score := int(game.scores[1])
	game.dice.forced_rolls.clear()
	game.dice.force([3, 3])
	server._broadcast(token, {"type": "state", "payload": server._state(token)})
	_pump(server, clients, 120)

	var hint: Label = scenes[0].get_node("UI/Hint")
	grid._click(pawn.coord)
	grid._click(game.flag_of(1))
	_pump(server, clients, 160)
	_check("отказ по своему флагу не тратит активацию и бросок",
		hint.text.contains("свой флаг") and not pawn.activated and game.dice.forced_rolls == [3, 3])

	grid._click(pawn.coord)
	grid._click(flag)
	_pump(server, clients, 160)
	_check("обычная фигура на 3 тратит атаку, флаг и счёт сохраняются",
		pawn.attacked and game.has_flag(flag) and int(game.scores[1]) == initial_score
		and hint.text.contains("флаг устоял"))

	pawn.coord = king.coord
	king.coord = adjacent
	server._broadcast(token, {"type": "state", "payload": server._state(token)})
	_pump(server, clients, 120)
	grid._click(king.coord)
	grid._click(flag)
	_pump(server, clients, 160)
	_check("король на 3 уничтожает флаг и получает три очка",
		king.attacked and not game.has_flag(flag) and int(game.scores[1]) == initial_score + 3)
	var synced := true
	for i in clients.size():
		var player_grid: HexGrid = scenes[i].get_node("HexGrid")
		var player_hint: Label = scenes[i].get_node("UI/Hint")
		synced = synced and int(clients[i].state["scores"]["1"]) == initial_score + 3
		synced = synced and player_grid.board.is_passable(flag) and player_hint.text.contains("флаг уничтожен")
	_check("четыре клиента увидели результат, очки и свободную клетку", synced)

	GameConfig.online = true
	GameConfig.client = clients[1]
	var reopened := preload("res://scenes/main.tscn").instantiate()
	root.add_child(reopened)
	GameConfig.online = false
	GameConfig.client = null
	var reopened_grid: HexGrid = reopened.get_node("HexGrid")
	_check("заново открытое поле берёт состояние флага из снимка матча",
		reopened_grid.board.is_passable(flag) and not reopened_grid.board.is_passable(game.flag_of(1)))
	reopened.free()

	grid._click(king.coord)
	grid._click(flag)
	_pump(server, clients, 160)
	_check("следующий клик по освобождённой клетке перемещает короля",
		king.coord == flag and int(game.scores[1]) == initial_score + 3)


func _test_castling_from_game_scene(server: GameServer, clients: Array[GameClient], token: String,
		scenes: Array[Node]) -> void:
	var game: Game = server.rooms[token]["game"]
	var people: Array[Unit] = []
	var attacker: Unit
	for unit in game.units:
		if unit.owner == 3:
			people.append(unit)
		if unit.owner == 4 and unit.can_attack and attacker == null:
			attacker = unit
	var cells: Array[Vector2i] = []
	for cell: Vector2i in game.board.cells:
		if game.board.terrain_at(cell) != Board.TERRAIN_GRASS or game.unit_at(cell) != null:
			continue
		for neighbor in game.board.neighbors(cell):
			if game.board.terrain_at(neighbor) == Board.TERRAIN_GRASS and game.unit_at(neighbor) == null:
				cells.append(neighbor)
		if cells.size() >= 3:
			cells.push_front(cell)
			break
		cells.clear()
	_check("найдены фигуры и клетки для рокировок", people.size() >= 2 and attacker != null and cells.size() >= 4)
	if people.size() < 2 or attacker == null or cells.size() < 4:
		return
	var first := people[0]
	var ally := people[1]
	first.coord = cells[0]
	ally.coord = cells[1]
	attacker.coord = cells[2]
	game.current_player = 3
	game.begin_turn()
	server._broadcast(token, {"type": "state", "payload": server._state(token)})
	_pump(server, clients, 100)

	var grid: HexGrid = scenes[2].get_node("HexGrid")
	grid._click(first.coord)
	var button := scenes[2].find_child("Castle", true, false) as Button
	_check("на поле Ордена доступна кнопка активной рокировки", button != null and button.is_visible_in_tree())
	if button != null:
		button.pressed.emit()
		grid._click(ally.coord)
		_pump(server, clients, 150)
	_check("активная рокировка меняет фигуры местами и сохраняет атаку и движение",
		first.coord == cells[1] and ally.coord == cells[0] and first.activated
		and not first.attacked and not first.moved)

	grid._click(ally.coord)
	_check("один выбор другой фигуры не завершает ход первой", not first.turn_finished)
	var move_to := cells[3]
	grid._click(move_to)
	_pump(server, clients, 120)
	grid._click(first.coord)
	grid._click(attacker.coord)
	_pump(server, clients, 120)
	var hint: Label = scenes[2].get_node("UI/Hint")
	_check("движение другой фигуры закрывает атаку первой на сервере",
		ally.coord == move_to and not ally.activated and first.turn_finished and not first.attacked
		and hint.text.contains("уже закончила свой ход") and game.activated_count(3) == 1)
	ally.coord = cells[0]
	var defender := game.unit_at(cells[0])
	var replacement := game.unit_at(cells[1])
	game.current_player = 4
	game.begin_turn()
	game.dice.force([4, 1], ["white"])
	attacker.damage = 8
	server._broadcast(token, {"type": "state", "payload": server._state(token)})
	_pump(server, clients, 100)
	var attack_grid: HexGrid = scenes[3].get_node("HexGrid")
	attack_grid._click(attacker.coord)
	attack_grid._click(defender.coord)
	_pump(server, clients, 150)
	var defense: Dictionary = clients[2].state.get("pending_defense", {})
	_check("сетевой удар ждёт защитную рокировку до броска",
		defense.get("kind") == "castle" and game.dice.forced_rolls.size() == 2
		and int(defense.get("remaining_ms", 0)) in range(29000, 30001))
	if defense.has("id"):
		clients[3].intent("defend_attack", {"defense_id": int(defense["id"]), "boost": false})
		_pump(server, clients, 120)
	_check("атакующий не может пропустить ответ за защитника", game.pending_defender() == defender)
	grid._click(replacement.coord)
	_pump(server, clients, 150)
	_check("защитная рокировка перенаправила удар и ранила выбранного союзника",
		replacement.coord == cells[0] and replacement.wounded and not defender.wounded
		and game.pending_defender() == null)
	var synced := true
	for client in clients:
		synced = synced and client.events == clients[2].events and not client.state.has("pending_defense")
	_check("четыре клиента получили один результат защитной рокировки", synced)

	game.begin_turn()
	defender.coord = cells[0]
	replacement.coord = cells[1]
	game.dice.forced_rolls.clear()
	game.dice.forced_coins.clear()
	game.dice.force([4, 1], ["white"])
	server._broadcast(token, {"type": "state", "payload": server._state(token)})
	_pump(server, clients, 100)
	attack_grid._click(attacker.coord)
	attack_grid._click(defender.coord)
	_pump(server, clients, 150)
	var next_defense: Dictionary = clients[2].state.get("pending_defense", {})
	_check("повторное нападение открывает отдельное окно рокировки",
		next_defense.get("kind") == "castle" and next_defense.get("id") != defense.get("id"))
	server.rooms[token]["defense_deadline_ms"] = Time.get_ticks_msec()
	_pump(server, clients, 150)
	_check("истечение времени проводит удар по исходной цели без обмена",
		defender.wounded and defender.coord == cells[0] and replacement.coord == cells[1]
		and game.pending_defender() == null and clients[2].events.back().get("defense_timed_out", false))


func _test_artifact_capture_and_release(server: GameServer, clients: Array[GameClient], token: String,
		scenes: Array[Node]) -> void:
	var game: Game = server.rooms[token]["game"]
	var center := Vector2i(0, 6)
	var blocked := true
	for scene in scenes:
		var grid: HexGrid = scene.get_node("HexGrid")
		blocked = blocked and grid.board.has_artifact(center) and not grid.board.is_passable(center)
	_check("Артефакт перекрывает центральную клетку на четырёх экранах", blocked)

	var archer: Unit
	for unit in game.units:
		if unit.owner == 4 and unit.range >= 2 and unit.can_attack:
			archer = unit
			break
	var attack_cell: Variant = null
	for cell in game.board.within_radius(center, 2):
		if game.board.distance(center, cell) == 2 and game.board.is_passable(cell) and game.unit_at(cell) == null:
			attack_cell = cell
			break
	_check("для Артефакта подготовлен стрелок на дистанции двух клеток", archer != null and attack_cell != null)
	if archer == null or attack_cell == null:
		return
	archer.coord = attack_cell
	game.current_player = 4
	game.round_number = 1
	game.is_day = true
	game.begin_turn()
	game.dice.forced_rolls.clear()
	game.dice.force([4])
	server._broadcast(token, {"type": "state", "payload": server._state(token)})
	_pump(server, clients, 120)
	var attack_grid: HexGrid = scenes[3].get_node("HexGrid")
	var hint: Label = scenes[3].get_node("UI/Hint")
	attack_grid._click(archer.coord)
	attack_grid._click(center)
	_pump(server, clients, 150)
	_check("до первой ночи состояние, бросок и активация сохраняются",
		hint.text.contains("с первой ночи") and game.dice.forced_rolls == [4] and not archer.activated)

	game.round_number = 2
	game.is_day = false
	attack_grid._click(archer.coord)
	attack_grid._click(center)
	_pump(server, clients, 150)
	var claimed := true
	for i in clients.size():
		var grid: HexGrid = scenes[i].get_node("HexGrid")
		claimed = claimed and not grid.board.has_artifact(center) and grid.board.terrain_at(center) == Board.TERRAIN_FORT
		var recipients: Array = clients[i].state.get("artifact_effects", [])
		claimed = claimed and recipients.size() == 1 and int(recipients[0]) == 4
	_check("четыре клиента видят ранний захват с двух клеток и получателя эффекта", claimed, hint.text)
	_test_grove_after_capture(server, clients, token, scenes)

	game.current_player = 4
	game.round_number = 4
	game.is_day = false
	clients[3].intent("end_turn")
	_pump(server, clients, 150)
	var synced := true
	for i in clients.size():
		var grid: HexGrid = scenes[i].get_node("HexGrid")
		synced = synced and not grid.board.has_artifact(center) and grid.board.is_passable(center)
		synced = synced and grid.board.terrain_at(center) == Board.TERRAIN_FORT
		var recipients: Array = clients[i].state.get("artifact_effects", [])
		synced = synced and recipients.map(func(value): return int(value)) == [4]
	_check("после раннего захвата эффект к пятому раунду остался у захватившего", synced, hint.text)

	# Независимый исход: никто не захватил Артефакт к началу пятого раунда.
	game.board.artifact_position = center
	game.artifact_effects.clear()
	game.current_player = 4
	game.round_number = 4
	game.is_day = false
	server._broadcast(token, {"type": "state", "payload": server._state(token)})
	_pump(server, clients, 120)
	clients[3].intent("end_turn")
	_pump(server, clients, 150)
	synced = true
	for i in clients.size():
		var grid: HexGrid = scenes[i].get_node("HexGrid")
		var recipients: Array = clients[i].state.get("artifact_effects", [])
		synced = synced and not grid.board.has_artifact(center) and grid.board.terrain_at(center) == Board.TERRAIN_FORT
		synced = synced and recipients.map(func(value): return int(value)) == [1, 2, 3, 4]
	_check("нетронутый Артефакт уходит на рассвете и усиливает всех", synced)


func _test_grove_after_capture(server: GameServer, clients: Array[GameClient], token: String,
		scenes: Array[Node]) -> void:
	var game: Game = server.rooms[token]["game"]
	var start := Vector2i(0, 2)
	var forest := Vector2i(0, 9)
	var enemy_cell := Vector2i(1, 9)
	var free := game.unit_at(start) == null and game.unit_at(forest) == null and game.unit_at(enemy_cell) == null
	_check("подготовлены клетки для сетевого лесного перехода", free)
	if not free:
		return
	var elf := game.add_unit(4, start).configure("pawn", 2, 0, 0)
	game.add_unit(2, enemy_cell).configure("pawn", 2, 0, 0)
	server._broadcast(token, {"type": "state", "payload": server._state(token)})
	_pump(server, clients, 120)
	var grid: HexGrid = scenes[3].get_node("HexGrid")
	grid._click(start)
	grid._click(forest)
	_pump(server, clients, 150)
	_check("после захвата в том же ходу фигура вошла в лес и перешла в дальний лес",
		elf.coord == forest and elf.moved and not elf.activated and game.activated_count(4) == 1
		and clients.all(func(client): return _unit_at(client.state, forest.x, forest.y, 4)))
	game.dice.force([2, 4])
	grid._click(forest)
	grid._click(enemy_cell)
	_pump(server, clients, 150)
	_check("четыре клиента видят дополнительный урон атаки из леса",
		elf.attacked and clients.all(func(client): return int(client.events.back().get("damage", 0)) == 3))


func _test_castling_after_capture(server: GameServer, clients: Array[GameClient], token: String,
		scenes: Array[Node]) -> void:
	var game: Game = server.rooms[token]["game"]
	var cells: Array[Vector2i] = []
	for center: Vector2i in game.board.cells:
		var candidates: Array[Vector2i] = [center, center + Vector2i(0, 1), center + Vector2i(1, 0),
			center + Vector2i(3, 0), center + Vector2i(3, -1)]
		var free := true
		for cell in candidates:
			free = free and game.board.terrain_at(cell) == Board.TERRAIN_GRASS and game.unit_at(cell) == null
		if free:
			cells = candidates
			break
	_check("подготовлены клетки для раннего усиления Ордена", not cells.is_empty())
	if cells.is_empty():
		return
	var king := game.add_unit(3, cells[1]).configure("king", 2, 0, 0)
	var first := game.add_unit(3, cells[2]).configure("pawn", 2, 0, 0)
	var ally := game.add_unit(3, cells[3]).configure("pawn", 2, 0, 0)
	var enemy := game.add_unit(4, cells[4]).configure("pawn", 2, 0, 0)
	game.current_player = 3
	game.round_number = 2
	game.is_day = false
	game.board.artifact_position = cells[0]
	game.artifact_effects.clear()
	game.begin_turn()
	game.dice.forced_rolls.clear()
	game.dice.force([3])
	server._broadcast(token, {"type": "state", "payload": server._state(token)})
	_pump(server, clients, 120)
	var grid: HexGrid = scenes[2].get_node("HexGrid")
	grid._click(first.coord)
	_check("до захвата интерфейс не предлагает союзника на двух клетках",
		not grid.active_castle_cells().has(ally.coord))
	grid._click(king.coord)
	grid._click(cells[0])
	_pump(server, clients, 150)
	grid._click(first.coord)
	var button := scenes[2].find_child("Castle", true, false) as Button
	_check("после захвата в том же ходу интерфейс предлагает рокировку на две клетки",
		button != null and button.is_visible_in_tree() and grid.active_castle_cells().has(ally.coord))
	if button != null:
		button.pressed.emit()
		grid._click(ally.coord)
		_pump(server, clients, 150)
	_check("сервер применил дальнюю активную рокировку после первой активации",
		first.coord == cells[3] and ally.coord == cells[2] and game.activated_count(3) == 2)
	game.dice.force([2, 4])
	grid._click(first.coord)
	grid._click(enemy.coord)
	_pump(server, clients, 150)
	_check("атака после активной рокировки получает +1 к урону на четырёх клиентах",
		clients.all(func(client): return int(client.events.back().get("damage", 0)) == 3))
	game.dice.forced_rolls.clear()
	game.dice.forced_coins.clear()
	game.dice.force([2, 1], ["white"])
	clients[2].intent("end_turn")
	_pump(server, clients, 120)
	var enemy_grid: HexGrid = scenes[3].get_node("HexGrid")
	enemy_grid._click(enemy.coord)
	enemy_grid._click(first.coord)
	_pump(server, clients, 150)
	_check("при защите подсвечивается союзник на расстоянии двух клеток",
		grid.defensive_castle_cells().has(ally.coord))
	grid._click(ally.coord)
	_pump(server, clients, 150)
	_check("сервер применил дальнюю защитную рокировку", ally.coord == cells[3] and game.pending_defender() == null)
	var same_defense := true
	for client in clients:
		var result: Dictionary = client.events.back()
		same_defense = same_defense and int(result.get("defense", 0)) == 2 and not result.get("hit", true)
	_check("после защитной рокировки +1 к броне подменившего союзника удерживает удар", same_defense)


func _test_artifact_biomass(server: GameServer, clients: Array[GameClient], token: String,
		scenes: Array[Node]) -> void:
	var game: Game = server.rooms[token]["game"]
	var lane: Array[Vector2i] = []
	for start: Vector2i in game.board.cells:
		for direction in Board.DIRECTIONS:
			lane.clear()
			for step in 6:
				var cell := start + direction * step
				if game.board.terrain_at(cell) != Board.TERRAIN_GRASS or game.unit_at(cell) != null:
					break
				lane.append(cell)
			if lane.size() == 6:
				break
		if lane.size() == 6:
			break
	_check("подготовлены клетки для усиленной биомассы", lane.size() == 6)
	if lane.size() != 6:
		return
	var infected := game.add_unit(1, lane[0]).configure("pawn", 1, 0, 0)
	var enemy := game.add_unit(2, lane[5]).configure("pawn", 2, 0, 0)
	game.current_player = 1
	game.begin_turn()
	game.artifact_effects.assign([1])
	game.biomass[1] = 6
	game.dice.forced_rolls.clear()
	game.dice.forced_coins.clear()
	server._broadcast(token, {"type": "state", "payload": server._state(token)})
	_pump(server, clients, 120)
	var grid: HexGrid = scenes[0].get_node("HexGrid")
	grid._click(infected.coord)
	grid.choose_action("move")
	var movement := scenes[0].find_child("BiomassMoveThree", true, false) as Button
	_check("доступно сетевое усиление движения на три клетки", movement != null and movement.is_visible_in_tree())
	if movement == null:
		return
	movement.pressed.emit()
	grid._click(lane[4])
	_pump(server, clients, 150)
	_check("сервер списал три биомассы и передвинул фигуру", infected.coord == lane[4] and game.biomass_of(1) == 3)

	grid._click(infected.coord)
	grid.choose_action("attack")
	var damage := scenes[0].find_child("BiomassDamageTwo", true, false) as Button
	_check("доступно сетевое усиление атаки на два урона", damage != null and damage.is_visible_in_tree())
	if damage == null:
		return
	game.dice.force([2, 4])
	damage.pressed.emit()
	grid._click(enemy.coord)
	_pump(server, clients, 150)
	_check("четыре клиента получили усиленный урон, списано две биомассы",
		game.biomass_of(1) == 1 and clients.all(func(client): return int(client.events.back().get("damage", 0)) == 4))

	game.add_biomass(1, 1)
	game.dice.force([3, 1])
	clients[0].intent("end_turn")
	_pump(server, clients, 120)
	var enemy_grid: HexGrid = scenes[1].get_node("HexGrid")
	enemy_grid._click(enemy.coord)
	enemy_grid._click(infected.coord)
	_pump(server, clients, 150)
	var armor := scenes[0].find_child("BiomassArmorTwo", true, false) as Button
	_check("в сетевой паузе доступно усиление брони на два", armor != null and armor.is_visible_in_tree())
	if armor == null:
		return
	armor.pressed.emit()
	_pump(server, clients, 150)
	_check("четыре клиента видят усиленную защиту, списано две биомассы",
		game.biomass_of(1) == 1 and not infected.wounded
		and clients.all(func(client): return int(client.events.back().get("defense", 0)) == 3))


func _test_artifact_surge(server: GameServer, clients: Array[GameClient], token: String,
		scenes: Array[Node]) -> void:
	var game: Game = server.rooms[token]["game"]
	var lane: Array[Vector2i] = []
	for start: Vector2i in game.board.cells:
		for direction in Board.DIRECTIONS:
			lane.clear()
			for step in 4:
				var cell := start + direction * step
				if game.board.terrain_at(cell) != Board.TERRAIN_GRASS or game.unit_at(cell) != null:
					break
				lane.append(cell)
			if lane.size() == 4:
				break
		if lane.size() == 4:
			break
	_check("подготовлены клетки для сетевого Всплеска", lane.size() == 4)
	if lane.size() != 4:
		return
	var undead := game.add_unit(2, lane[0]).configure("pawn", 1, 0, 0)
	var target := game.add_unit(4, lane[2]).configure("pawn", 2, 0, 0)
	game.current_player = 2
	game.begin_turn()
	game.artifact_effects.assign([2])
	game.essence[2] = 2
	game.dice.forced_rolls.clear()
	server._broadcast(token, {"type": "state", "payload": server._state(token)})
	_pump(server, clients, 120)
	var grid: HexGrid = scenes[1].get_node("HexGrid")
	grid._click(undead.coord)
	grid._click(lane[1])
	_pump(server, clients, 150)
	grid._click(undead.coord)
	var surge := scenes[1].find_child("EssenceSurge", true, false) as Button
	_check("кнопка Всплеска доступна после движения", undead.moved and surge != null and surge.is_visible_in_tree())
	if surge == null:
		return
	surge.pressed.emit()
	_pump(server, clients, 150)
	_check("сетевой Всплеск списывает эссенцию и активирует фигуру без новых шагов",
		game.essence_of(2) == 1 and undead.activated and game.activated_count(2) == 1 and game.move_value(undead) == 0)
	game.dice.force([2, 4])
	grid._click(target.coord)
	_pump(server, clients, 150)
	_check("четыре клиента видят +1 к урону после Всплеска, эссенция списана один раз",
		undead.attacked and game.essence_of(2) == 1
		and clients.all(func(client): return int(client.events.back().get("damage", 0)) == 3))

	game.artifact_effects.clear()
	game.begin_turn()
	server._broadcast(token, {"type": "state", "payload": server._state(token)})
	_pump(server, clients, 120)
	grid._click(undead.coord)
	surge.pressed.emit()
	_pump(server, clients, 100)
	_check("базовый Всплеск не тратит эссенцию до выбора цели", game.essence_of(2) == 1)
	game.dice.force([3, 4])
	grid._click(target.coord)
	_pump(server, clients, 150)
	_check("базовый сетевой Всплеск применяется при атаке и тратит одну эссенцию",
		undead.attacked and game.essence_of(2) == 0)


func _test_magic_shield(server: GameServer, clients: Array[GameClient], token: String,
		scenes: Array[Node]) -> void:
	var game: Game = server.rooms[token]["game"]
	var cells: Array[Vector2i] = []
	for cell: Vector2i in game.board.cells:
		if game.board.terrain_at(cell) != Board.TERRAIN_GRASS or game.unit_at(cell) != null:
			continue
		for neighbor in game.board.neighbors(cell):
			if game.board.terrain_at(neighbor) == Board.TERRAIN_GRASS and game.unit_at(neighbor) == null:
				cells.append(neighbor)
		if cells.size() >= 2:
			cells.push_front(cell)
			break
		cells.clear()
	_check("подготовлены тестовые клетки для сетевого щита", cells.size() >= 3)
	if cells.size() < 3:
		return
	# В тестовой комнате Эфиральд занимает место четвёртого игрока.
	game.factions[4] = "elemental"
	game.current_player = 4
	game.begin_turn()
	game.start_shield(4)
	var defender := game.add_unit(4, cells[0]).configure("pawn", 2, 0, 0)
	defender.elemental = true
	var attacker := game.add_unit(1, cells[1]).configure("pawn", 2, 0, 0)
	var fusion := game.add_unit(4, cells[2]).configure("pawn", 2, 0, 0)
	fusion.fusion = true
	server._broadcast(token, {"type": "state", "payload": server._state(token)})
	_pump(server, clients, 120)
	var grid: HexGrid = scenes[3].get_node("HexGrid")
	var hud: Hud = scenes[3].get_node("UI/Hud")
	hud._refresh_magic_shield()
	var button := scenes[3].find_child("MagicShield", true, false) as Button
	_check("кнопка щита доступна в сетевой сцене Эфиральда", button != null and button.is_visible_in_tree())
	if button == null:
		return
	button.pressed.emit()
	grid._click(defender.coord)
	_pump(server, clients, 150)
	_check("четыре клиента видят щит на той же фигуре",
		game.shield_of(4) == 2 and scenes.all(func(scene): return _grid_has_shield(scene, defender.coord)))
	clients[3].intent("use_magic_shield", {"target": [fusion.coord.x, fusion.coord.y]})
	_pump(server, clients, 120)
	_check("сервер отвергает второй щит в тот же ход", not fusion.shield and game.shield_of(4) == 2)

	game.dice.forced_rolls.clear()
	game.dice.force([3, 1])
	clients[3].intent("end_turn")
	_pump(server, clients, 120)
	var attack_grid: HexGrid = scenes[0].get_node("HexGrid")
	attack_grid._click(attacker.coord)
	attack_grid._click(defender.coord)
	_pump(server, clients, 150)
	_check("щит отражает следующий удар и исчезает у всех клиентов",
		game.shield_of(4) == 2 and not defender.wounded and not defender.shield
		and clients.all(func(client): return int(client.events.back().get("defense", 0)) == 3)
		and not scenes.any(func(scene): return _grid_has_shield(scene, defender.coord)))


func _grid_has_shield(scene: Node, coord: Vector2i) -> bool:
	var grid: HexGrid = scene.get_node("HexGrid")
	return bool(grid._network_unit_at(coord).get("shield", false))

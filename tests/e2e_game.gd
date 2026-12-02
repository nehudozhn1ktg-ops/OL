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
		if unit.owner != 1 or not unit.can_attack or unit.attacked:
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

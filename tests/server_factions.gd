extends SceneTree

const PORT := 8138
var checks := 0
var failures := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_room_factions()
	_test_starting_fusion_flow(true)
	_test_starting_fusion_flow(false)
	print("РЕЗУЛЬТАТ: %d проверок, провалов %d" % [checks, failures])
	quit(0 if failures == 0 else 1)


func _check(label: String, passed: bool) -> void:
	checks += 1
	if passed:
		print("  OK   %s" % label)
	else:
		failures += 1
		print("  FAIL %s" % label)


func _pump(server: GameServer, clients: Array[GameClient], menu: Node = null) -> void:
	for tick in 120:
		server.poll()
		for client in clients:
			client.poll()
		if menu != null:
			menu._process(0.0)
		OS.delay_msec(2)


func _test_room_factions() -> void:
	var server := GameServer.new()
	_check("сервер стартовал", server.listen(PORT) == OK)
	var menu := preload("res://scenes/menu.tscn").instantiate()
	root.add_child(menu)
	var picker := menu.find_child("OnlineFaction", true, false) as OptionButton
	var ethereald_index := -1
	if picker != null:
		for index in picker.item_count:
			if picker.get_item_metadata(index) == "elemental":
				ethereald_index = index
	_check("в меню онлайн есть выбор Эфиральда", ethereald_index >= 0)
	if ethereald_index >= 0:
		picker.select(ethereald_index)
	var url := "ws://127.0.0.1:%d/" % PORT
	menu._connect_host(url)
	var host: GameClient = GameConfig.client
	var clients: Array[GameClient] = [host]
	for index in 3:
		var guest := GameClient.new()
		guest.connect_to_server(url)
		clients.append(guest)
	_pump(server, clients, menu)
	var token := host.room_token
	_check("комната создана из меню", token.length() == 32)
	clients[1].join_room(token, "invalid")
	_pump(server, clients)
	_check("неизвестная фракция не занимает место", clients[1].seat == 0)
	clients[1].join_room(token, "elemental")
	_pump(server, clients)
	_check("второй Эфиральд отклонён, свободное место осталось",
		clients[1].seat == 0 and server.rooms[token]["seats"].size() == 1)
	if clients[1].seat == 0:
		clients[1].join_room(token, "people")
	clients[2].join_room(token)
	clients[3].join_room(token, "infected")
	_pump(server, clients)
	var factions: Dictionary = host.state.get("factions", {})
	_check("явный выбор сохранён, свободная фракция назначена автоматически",
		factions.get("1") == "elemental" and factions.get("2") == "people" and factions.get("4") == "infected"
		and factions.size() == 4 and factions.values().count(factions.get("3")) == 1)
	var same := true
	for client in clients:
		var effects: Array = client.state.get("artifact_effects", [])
		same = same and client.state.get("factions", {}) == factions and not client.state.has("artifact")
		same = same and effects.map(func(value): return int(value)) == [2, 3, 4]
	_check("четыре клиента с первого снимка видят фракции и получателей Артефакта", same)
	_check("все четыре клиента видят предстартовый выбор",
		clients.all(func(client): return int(client.state.get("starting_fusion", {}).get("player", 0)) == 1))
	var game: Game = server.rooms[token]["game"]
	host.intent("end_turn")
	clients[1].intent("skip_starting_fusion")
	_pump(server, clients)
	_check("ход и чужой пропуск отклонены до решения Эфиральда",
		game.current_player == 1 and game.starting_fusion_player == 1)
	var start_scene := preload("res://scenes/main.tscn").instantiate()
	root.add_child(start_scene)
	var skip := start_scene.find_child("EndTurn", true, false) as Button
	_check("сетевая сцена предлагает пропустить слияние", skip != null and skip.is_visible_in_tree() and skip.text.begins_with("Начать без слияния"))
	if skip != null:
		skip.pressed.emit()
	_pump(server, clients)
	_check("после пропуска у всех начался первый ход",
		game.current_player == 1 and game.starting_fusion_player == 0
		and clients.all(func(client): return not client.state.has("starting_fusion")))
	start_scene.free()
	_check("у выбранного Эфиральда доступен Магический щит",
		int(host.state.get("shield_control", {}).get("remaining", 0)) == 3)
	var targets: Array = host.state.get("shield_control", {}).get("targets", [])
	if not targets.is_empty():
		host.intent("use_magic_shield", {"target": targets[0]})
		_pump(server, clients)
	_check("выбранный из меню Эфиральд применяет щит в обычной комнате",
		int(host.state.get("shield_control", {}).get("remaining", 0)) == 2)
	_test_fusion_on_board(server, clients, token)
	_test_teleport_on_board(server, clients, token)
	_test_restore_archmage_on_board(server, clients, token)
	_test_restore_elemental_on_board(server, clients, token)
	_test_ice_lance_on_board(server, clients, token)
	_test_magnetism_on_board(server, clients, token)
	menu.free()
	GameConfig.online = false
	GameConfig.client = null
	for client in clients:
		client.ws.close()
	server.stop()


func _test_fusion_on_board(server: GameServer, clients: Array[GameClient], token: String) -> void:
	var host := clients[0]
	var game: Game = server.rooms[token]["game"]
	var from: Array = []
	var target: Array = []
	for unit in host.state.get("units", []):
		var candidates: Array = unit.get("fusion_targets", [])
		if int(unit["owner"]) == 1 and not candidates.is_empty():
			from = [int(unit["q"]), int(unit["r"])]
			target = candidates[0]
			break
	_check("в обычном сетевом матче есть пара элементалей для слияния", not from.is_empty())
	if from.is_empty():
		return
	var origin := Vector2i(int(from[0]), int(from[1]))
	var destination := Vector2i(int(target[0]), int(target[1]))
	host.intent("fuse", {"from": from, "target": from})
	_pump(server, clients)
	_check("ошибочная цель не тратит активацию", game.activated_count(1) == 0)
	var scene := preload("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	var grid: HexGrid = scene.get_node("HexGrid")
	grid._click(origin)
	var button := scene.find_child("Fusion", true, false) as Button
	_check("кнопка слияния доступна через сетевое поле", button != null and button.is_visible_in_tree())
	if button != null:
		button.pressed.emit()
		grid._click(destination)
		_pump(server, clients)
	var fused := game.unit_at(destination)
	_check("сервер заменяет пару слиянием и тратит одну активацию", fused != null and fused.fusion
		and game.unit_at(origin) == null and game.activated_count(1) == 1)
	var same := true
	for client in clients:
		same = same and client.state["units"] == host.state["units"] and client.events.back().get("kind") == "fusion"
	_check("все четыре клиента видят одинаковое поле и событие слияния", same)
	scene.free()

func _test_teleport_on_board(server: GameServer, clients: Array[GameClient], token: String) -> void:
	var host := clients[0]
	var game: Game = server.rooms[token]["game"]
	var from := Vector2i(0, 0)
	var target := Vector2i(1, 0)
	var lava := game.add_unit(1, from).with_ability("lava_teleport")
	game.board.set_terrain(from, Board.TERRAIN_GRASS)
	game.board.set_terrain(target, Board.TERRAIN_GRASS)
	clients[1].intent("teleport", {"from": [0, 0], "target": [1, 0]})
	host.intent("teleport", {"from": [0, 0], "target": [99, 99]})
	_pump(server, clients)
	_check("чужой игрок и недопустимая цель не активируют Лаву",
		lava.coord == from and not lava.activated)
	host.intent("teleport", {"from": [0, 0], "target": [1, 0]})
	_pump(server, clients)
	_check("Лава телепортируется за оставшуюся активацию и сохраняет движение",
		lava.coord == target and lava.acted and not lava.moved and game.activated_count(1) == 2)
	var same := true
	for client in clients:
		same = same and client.state["units"] == host.state["units"]
		same = same and client.events.back().get("kind") == "teleport"
	_check("четыре клиента получили новое положение Лавы", same)

func _test_restore_archmage_on_board(server: GameServer, clients: Array[GameClient], token: String) -> void:
	var host := clients[0]
	var game: Game = server.rooms[token]["game"]
	var archmage: Unit
	for unit in game.units_of(1):
		if unit.abilities.has("heart_of_elements"):
			archmage = unit
			break
	_check("в отряде Эфиральда есть Архимаг", archmage != null)
	if archmage == null:
		return
	game._remove(archmage)
	game.begin_turn()
	var from := Vector2i(-1, 0)
	var to := Vector2i.ZERO
	var first := game.add_unit(1, from)
	var second := game.add_unit(1, to)
	first.fusion = true
	second.fusion = true
	server._broadcast(token, {"type": "state", "payload": server._state(token)})
	_pump(server, clients)

	var scene := preload("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	var grid: HexGrid = scene.get_node("HexGrid")
	grid._click(from)
	var button := scene.find_child("Fusion", true, false) as Button
	_check("кнопка слияния предлагает восстановление в сетевой сцене",
		button != null and button.is_visible_in_tree())
	if button != null:
		button.pressed.emit()
		grid._click(to)
		_pump(server, clients)
	_check("сервер вернул Архимага за одну активацию",
		game.unit_at(to) == archmage and game.unit_at(from) == null and game.activated_count(1) == 1)
	var same := true
	for client in clients:
		same = same and client.state["units"] == host.state["units"]
		same = same and client.events.back().get("reason") == "Архимаг восстановлен."
	_check("все четыре клиента видят возвращение Архимага", same)
	scene.free()

func _test_starting_fusion_flow(wait_for_timeout: bool) -> void:
	var server := GameServer.new()
	var port := PORT + (1 if wait_for_timeout else 2)
	_check("сервер предстартового выбора запущен", server.listen(port) == OK)
	var url := "ws://127.0.0.1:%d/" % port
	var clients: Array[GameClient] = []
	for index in 4:
		var client := GameClient.new()
		client.connect_to_server(url)
		clients.append(client)
	_pump(server, clients)
	for index in clients.size():
		clients[index].hello("игрок %d" % index)
	_pump(server, clients)
	var host := clients[0]
	host.create_room("people")
	_pump(server, clients)
	var token := host.room_token
	clients[1].join_room(token, "elemental")
	clients[2].join_room(token, "infected")
	clients[3].join_room(token, "elves")
	_pump(server, clients)
	var timer: Dictionary = host.state.get("starting_fusion", {})
	_check("механика ждёт Эфиральд на втором месте до 30 секунд",
		int(timer.get("player", 0)) == 2 and GameServer.STARTING_FUSION_TIMEOUT_MS == 30000
		and int(timer.get("remaining_ms", 0)) in range(25000, 30001))
	var room: Dictionary = server.rooms[token]
	var game: Game = room["game"]
	if wait_for_timeout:
		_check_starting_fusion_timeout(server, clients, room, game)
	else:
		_check_starting_fusion_reconnect(server, clients, host, room, game, url)
	for client in clients:
		client.ws.close()
	server.stop()

func _check_starting_fusion_timeout(server: GameServer, clients: Array[GameClient], room: Dictionary, game: Game) -> void:
	var before := game.units.size()
	if "--real-starting-fusion-timeout" in OS.get_cmdline_user_args():
		var deadline := int(room["starting_fusion_deadline_ms"])
		while game.starting_fusion_player != 0 and Time.get_ticks_msec() < deadline + 1500:
			_pump(server, clients)
		print("  Таймер автопропуска: %d мс." % (Time.get_ticks_msec() - deadline + GameServer.STARTING_FUSION_TIMEOUT_MS))
	else:
		room["starting_fusion_deadline_ms"] = Time.get_ticks_msec() - 1
	_pump(server, clients)
	_check("автопропуск оставляет отряд целым и запускает первый ход",
		game.units.size() == before and game.current_player == 1 and game.starting_fusion_player == 0)
	_check("все клиенты получили автопропуск", clients.all(func(client):
		return not client.state.has("starting_fusion") and client.events.back().get("timed_out", false)))


func _check_starting_fusion_reconnect(server: GameServer, clients: Array[GameClient], host: GameClient,
		room: Dictionary, game: Game, url: String) -> void:
	var original_id := clients[1].guest_id
	var resume_token := clients[1].resume_token
	var deadline := int(room["starting_fusion_deadline_ms"])
	clients[1].ws.close()
	_pump(server, clients)
	var player := GameClient.new()
	player.connect_to_server(url)
	clients[1] = player
	_pump(server, clients)
	player.resume("игрок 1", original_id, resume_token)
	_pump(server, clients)
	_check("переподключение вернуло игрока к тому же предстартовому таймеру",
		player.seat == 2 and int(player.state.get("starting_fusion", {}).get("player", 0)) == 2
		and int(room["starting_fusion_deadline_ms"]) == deadline)
	var pair: Array[Unit] = []
	for unit in game.units_of(2):
		if unit.elemental:
			pair.append(unit)
	var from := pair[0].coord
	var target := pair[1].coord
	host.intent("starting_fusion", {"from": [from.x, from.y], "target": [target.x, target.y]})
	_pump(server, clients)
	_check("игрок первого хода не может выбрать за Эфиральд", game.starting_fusion_player == 2)
	GameConfig.online = true
	GameConfig.client = player
	var scene := preload("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	var grid: HexGrid = scene.get_node("HexGrid")
	grid._click(from)
	_check("переподключившийся Эфиральд может выбрать слияние на поле", grid.legal_cells.has(target))
	grid._click(target)
	_pump(server, clients)
	var created := game.unit_at(target)
	_check("сетевая пара слита без активации, первый ход остался у первого места",
		created != null and created.fusion and created.owner == 2 and game.unit_at(from) == null
		and game.current_player == 1 and game.activated_count(2) == 0)
	_check("четыре клиента получили итог предстартового слияния", clients.all(func(client):
		return not client.state.has("starting_fusion") and client.state.get("units") == host.state.get("units")))
	scene.free()
	GameConfig.online = false
	GameConfig.client = null

func _test_restore_elemental_on_board(server: GameServer, clients: Array[GameClient], token: String) -> void:
	var host := clients[0]
	var game: Game = server.rooms[token]["game"]
	var from := Vector2i.ZERO
	var target := Vector2i(-1, 0)
	var archmage := game.unit_at(from)
	var fallen: Unit
	for unit in game.units_of(1):
		if unit.elemental:
			fallen = unit
			break
	_check("для сетевого возрождения есть Архимаг и базовый элементаль",
		archmage != null and archmage.abilities.has("heart_of_elements") and fallen != null)
	if archmage == null or fallen == null:
		return
	var active_before := game.activated_count(1)
	game._remove(fallen)
	game.board.set_terrain(target, Board.TERRAIN_GRASS)
	server._broadcast(token, {"type": "state", "payload": server._state(token)})
	_pump(server, clients)
	host.intent("resurrect_elemental", {"from": [0, 0], "target": [-1, 0], "element": "unknown"})
	clients[1].intent("resurrect_elemental", {"from": [0, 0], "target": [-1, 0], "element": fallen.unit_id})
	_pump(server, clients)
	_check("неизвестный элемент и чужая заявка не расходуют активацию",
		game.activated_count(1) == active_before and not archmage.acted and game.graveyard.has(fallen))

	var scene := preload("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	var grid: HexGrid = scene.get_node("HexGrid")
	grid._click(from)
	var button := scene.find_child("RestoreElemental", true, false) as Button
	var menu := scene.find_child("RestoreElementalMenu", true, false) as PopupMenu
	_check("сетевая сцена предлагает готовое действие Архимага",
		button != null and menu != null and button.is_visible_in_tree())
	if button != null and menu != null:
		button.pressed.emit()
		for index in menu.item_count:
			if menu.get_item_metadata(index) == fallen.unit_id:
				menu.id_pressed.emit(index)
				break
		grid._click(target)
		_pump(server, clients)
		menu.hide()
	_check("сервер возродил выбранного элементаля, Архимаг потратил действие",
		game.unit_at(target) == fallen and archmage.acted and game.activated_count(1) == active_before + 1)
	_check("на всех клиентах обновлено поле и показано событие", clients.all(func(client):
		return client.state["units"] == host.state["units"] and client.events.back().get("kind") == "resurrect_elemental"))
	scene.free()

func _test_ice_lance_on_board(server: GameServer, clients: Array[GameClient], token: String) -> void:
	var host := clients[0]
	var defender := clients[3]
	var game: Game = server.rooms[token]["game"]
	game.begin_turn()
	var origin := Vector2i(0, -1)
	var target := Vector2i(1, -1)
	game.board.set_terrain(origin, Board.TERRAIN_GRASS)
	game.board.set_terrain(target, Board.TERRAIN_GRASS)
	var ice := game.add_unit(1, origin).configure("commander", 3, 9, 2)
	ice.with_ability("ice_lance").with_ability("bolt_range_bonus")
	var infected := game.add_unit(4, target).configure("pawn", 2, 0, 2)
	var before := game.biomass_of(4)
	game.dice.force([2, 3])
	server._broadcast(token, {"type": "state", "payload": server._state(token)})
	_pump(server, clients)

	var scene := preload("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	var grid: HexGrid = scene.get_node("HexGrid")
	grid._click(origin)
	var button := scene.find_child("IceLance", true, false) as Button
	_check("в сетевой сцене есть кнопка Ледяного шипа", button != null and button.is_visible_in_tree())
	if button == null:
		scene.free()
		return
	button.pressed.emit()
	grid._click(target)
	_pump(server, clients)
	var defense: Dictionary = defender.state.get("pending_defense", {})
	_check("шип в сети ждёт ответа цели и тратит активацию",
		game.pending_defender() == infected and ice.acted and game.activated_count(1) == 1
		and int(defense.get("player", 0)) == 4 and int(defense.get("remaining_ms", 0)) > 0)
	host.intent("defend_attack", {"defense_id": defense.get("id", 0), "armor_boost": 1})
	_pump(server, clients)
	_check("атакующий с действующим номером защиты не может ответить за цель",
		game.pending_defender() == infected and game.biomass_of(4) == before)
	defender.intent("defend_attack", {"defense_id": defense.get("id", 0), "armor_boost": 1})
	_pump(server, clients)
	_check("общий ответ тратит одну биомассу и оставляет фигуру здоровой",
		game.pending_defender() == null and not infected.wounded and game.biomass_of(4) == before - 1)
	_check("сетевой результат у всех одинаков: урон 4, защита 5", clients.all(func(client):
		var blow: Dictionary = client.events.back()
		return int(blow.get("damage", -1)) == 4 and int(blow.get("defense", -1)) == 5))
	_check("сервер пропустил бросок атаки", game.dice.d4() == 3)
	_test_ice_lance_obstacles_on_board(server, clients, token, grid, ice)
	_test_ice_lance_castling_on_board(server, clients, token, ice)
	scene.free()

func _test_ice_lance_obstacles_on_board(server: GameServer, clients: Array[GameClient], token: String,
		grid: HexGrid, ice: Unit) -> void:
	var host := clients[0]
	var game: Game = server.rooms[token]["game"]
	var target := Vector2i(-1, 1)
	for kind in ["barricade", "cocoon"]:
		game.begin_turn()
		if kind == "barricade":
			game.board.barricade_objects[target] = 2
		else:
			game.cocoon[4] = target
		game.dice.force([3])
		server._broadcast(token, {"type": "state", "payload": server._state(token)})
		_pump(server, clients)

		grid._click(ice.coord)
		var button := grid.get_parent().find_child("IceLance", true, false) as Button
		_check("препятствие видно как цель шипа: %s" % kind,
			button != null and button.is_visible_in_tree() and grid.ice_lance_cells().has(target))
		host.intent("ice_lance", {"from": [ice.coord.x, ice.coord.y], "target": [99, 0]})
		_pump(server, clients)
		_check("неверная сетевая цель не расходует активацию: %s" % kind, not ice.activated)
		if button != null:
			button.pressed.emit()
			grid._click(target)
		_pump(server, clients)

		_check("шип разрушил препятствие без окна защиты и кубиков: %s" % kind,
			ice.acted and not game.board.has_barricade(target) and not game.has_cocoon(target)
			and game.pending_defender() == null and game.dice.d4() == 3)
		_check("четыре игрока видят снос и прежний лес: %s" % kind,
			grid.board.terrain_at(target) == Board.TERRAIN_FOREST and clients.all(func(client):
				var event: Dictionary = client.events.back()
				return event.get("kind") == kind and event.get("destroyed", false)))

func _test_ice_lance_castling_on_board(server: GameServer, clients: Array[GameClient],
		token: String, ice: Unit) -> void:
	var game: Game = server.rooms[token]["game"]
	var attacker := clients[0]
	var defender := clients[1]
	game.begin_turn()
	var target_cell := Vector2i(-1, -1)
	var ally_cell := Vector2i(-2, 0)
	var target := game.add_unit(2, target_cell)
	var ally := game.add_unit(2, ally_cell).configure("pawn", 2, 0, 4)
	game.dice.force([1, 3])
	attacker.intent("ice_lance", {"from": [ice.coord.x, ice.coord.y], "target": [-1, -1]})
	_pump(server, clients)
	var window: Dictionary = defender.state.get("pending_defense", {})
	var offered: Array = window.get("castle_targets", [])
	_check("сетевая защита от шипа предлагает рокировку",
		game.pending_defender() == target and offered.any(func(cell):
			return Vector2i(int(cell[0]), int(cell[1])) == ally_cell))
	defender.intent("defend_attack", {"defense_id": window.get("id", 0), "castle_target": [-2, 0]})
	_pump(server, clients)
	var expected := 1 + game.defense_bonus(ally, 1) + int(game.has_artifact_effect(2))
	_check("сетевая рокировка перенаправила шип и сохранила фиксированный урон",
		game.pending_defender() == null and ally.coord == target_cell and target.coord == ally_cell
		and clients.all(func(client):
			var blow: Dictionary = client.events.back()
			return int(blow.get("damage", -1)) == 4 and int(blow.get("defense", -1)) == expected)
		and game.dice.d4() == 3)

func _test_magnetism_on_board(server: GameServer, clients: Array[GameClient], token: String) -> void:
	var host := clients[0]
	var game: Game = server.rooms[token]["game"]
	game.begin_turn()
	var origin := Vector2i(2, 0)
	var moved := Vector2i(2, 1)
	var target := Vector2i(3, 0)
	var destination := Vector2i(1, 2)
	var magnet := game.add_unit(1, origin).with_ability("magnet_pull")
	var ally := game.add_unit(1, target)
	var scene := preload("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	var grid: HexGrid = scene.get_node("HexGrid")
	server._broadcast(token, {"type": "state", "payload": server._state(token)})
	_pump(server, clients)
	grid._click(origin)
	grid._click(moved)
	_pump(server, clients)
	_check("сетевое движение Магнетизма без активации принято", magnet.coord == moved and not magnet.activated)
	grid._click(moved)
	var button := scene.find_child("Magnetism", true, false) as Button
	_check("в сетевой сцене после движения доступно притяжение", button != null and button.is_visible_in_tree())
	clients[1].intent("magnetism", {"from": [2, 1], "ally": [3, 0], "to": [1, 2]})
	_pump(server, clients)
	_check("чужой игрок не может притянуть союзника", ally.coord == target and not magnet.magnet_pull_used)
	host.intent("magnetism", {"from": [2, 1], "ally": [3, 0], "to": [3, 0]})
	_pump(server, clients)
	_check("занятая клетка отклонена без расхода притяжения",
		ally.coord == target and magnet.coord == moved and not magnet.magnet_pull_used)
	if button != null:
		button.pressed.emit()
		grid._click(target)
		_check("сеть предлагает свободную клетку рядом с Магнетизмом", grid.legal_cells.has(destination))
		grid._click(destination)
	_pump(server, clients)
	_check("сервер притянул фигуру, её движение сохранено", ally.coord == destination and not ally.moved
		and game.activated_count(1) == 0 and magnet.magnet_pull_used)
	_check("четыре клиента видят притяжение", clients.all(func(client):
		return client.state["units"] == host.state["units"] and client.events.back().get("kind") == "magnetism"))
	scene.free()

extends SceneTree

const PORT := 8138
var checks := 0
var failures := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_room_factions()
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

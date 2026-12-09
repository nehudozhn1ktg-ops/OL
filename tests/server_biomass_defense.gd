extends SceneTree

const PORT := 8136
var server := GameServer.new()
var clients: Array[GameClient] = []
var failures := 0
var checks := 0


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	_check("сервер слушает", server.listen(PORT) == OK)
	for i in 4:
		var client := GameClient.new()
		client.connect_to_server("ws://127.0.0.1:%d/" % PORT)
		clients.append(client)
	_pump()
	for i in 4:
		clients[i].hello("Игрок %d" % (i + 1))
	_pump()
	clients[0].create_room()
	_pump()
	var token := clients[0].room_token
	for i in range(1, 4):
		clients[i].join_room(token)
	_pump()
	if server.rooms.has(token) and server.rooms[token].has("game"):
		_test_defense(token, server.rooms[token]["game"])
	else:
		_check("матч стартовал", false)
	server.stop()
	for client in clients:
		client.ws.close()
	print("РЕЗУЛЬТАТ: %d проверок, провалов %d" % [checks, failures])
	quit(0 if failures == 0 else 1)


func _test_defense(token: String, game: Game) -> void:
	var from := Vector2i.ZERO
	var to := Vector2i(1, 0)
	_check("тестовые клетки есть на карте", game.board.has_cell(from) and game.board.has_cell(to))
	game.units.clear()
	game.board.set_terrain(from, Board.TERRAIN_GRASS)
	game.board.set_terrain(to, Board.TERRAIN_GRASS)
	var attacker := game.add_unit(2, from).configure("pawn", 3, 0, 0)
	var defender := game.add_unit(1, to).configure("pawn", 3, 0, 2)
	game.biomass[1] = 2
	clients[0].intent("end_turn")
	_pump()
	clients[0].intent("defend_attack", {"defense_id": 1, "boost": true})
	_pump()
	_check("ответ до объявления отклонён", _rejected(0).contains("нет атаки"))
	var attack := {"from": [0, 0], "target": [1, 0], "activate": true}
	game.dice.force([4, 1])
	clients[1].intent("attack", attack)
	_pump()
	var pending: Dictionary = clients[0].state.get("pending_defense", {})
	var id := int(pending.get("id", -1))
	var first_remaining := int(pending.get("remaining_ms", 0))
	_check("у защитника до 30 секунд на ответ", first_remaining > 29000 and first_remaining <= 30000)
	_check("атака ждёт именно заражённого защитника", int(pending.get("player", 0)) == 1)
	_check("до ответа кубики не брошены", game.dice.forced_rolls.size() == 2)
	_check("до ответа у всех нет результата", clients.all(func(client: GameClient): return client.events.is_empty()))
	clients[2].intent("defend_attack", {"defense_id": id, "boost": true})
	clients[1].intent("end_turn")
	_pump()
	_check("третий игрок не отвечает за защитника", _rejected(2).contains("защитник"))
	_check("атакующий не может сбросить ожидание передачей хода",
		game.current_player == 2 and _rejected(1).contains("ответа"))

	var guest := clients[0].guest_id
	var resume_token := clients[0].resume_token
	clients[0].ws.close()
	_pump()
	clients[0] = GameClient.new()
	clients[0].connect_to_server("ws://127.0.0.1:%d/" % PORT)
	_pump()
	clients[0].resume("Игрок 1", guest, resume_token)
	_pump()
	_check("после переподключения вернулась та же пауза",
		int(clients[0].state.get("pending_defense", {}).get("id", -2)) == id and id > 0)
	var resumed_remaining := int(clients[0].state.get("pending_defense", {}).get("remaining_ms", 0))
	_check("переподключение не сбросило время", resumed_remaining > 0 and resumed_remaining < first_remaining)
	GameConfig.online = true
	GameConfig.client = clients[0]
	var scene := preload("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	var hud: Hud = scene.get_node("UI/Hud")
	_check("панель ответа открылась из снимка матча", hud._defend_panel.visible)
	_check("на панели показано оставшееся время", hud._defend_title.text.begins_with("Ответ биомассой — "))
	_press_defense(hud, "броня")
	_pump()
	_check("биомасса списалась ровно один раз", game.biomass_of(1) == 1)
	_check("щит предотвратил ранение и исчез после броска", defender.armor_boost == 0 and not defender.wounded)
	_check("четыре клиента получили одинаковый результат", clients.all(func(client: GameClient):
		return (client.events.size() == 1 and int(client.events[0].get("defense", 0)) == 4
			and not client.state.has("pending_defense"))))
	_check("панель скрылась после результата", not hud._defend_panel.visible)
	clients[0].intent("defend_attack", {"defense_id": id, "boost": true})
	_pump()
	_check("повторный ответ не списывает биомассу и не запускает бросок",
		_rejected(0).contains("нет атаки") and game.biomass_of(1) == 1 and clients[0].events.size() == 1)

	_next_active_turn()
	game.dice.force([4, 1], ["white"])
	clients[1].intent("attack", attack)
	_pump()
	var next_id := int(clients[0].state.get("pending_defense", {}).get("id", -1))
	_check("новая атака имеет другой идентификатор", next_id > id)
	clients[0].intent("defend_attack", {"defense_id": id, "boost": true})
	_pump()
	_check("ответ на прошлую атаку не применился", _rejected(0).contains("устарел") and game.biomass_of(1) == 1)
	_press_defense(hud, "пропустить")
	_pump()
	_check("пропуск сохранил биомассу и выполнил бросок", defender.wounded and game.biomass_of(1) == 1)

	_next_active_turn()
	game.biomass[1] = 0
	game.dice.force([1, 4])
	var event_count := clients[0].events.size()
	clients[1].intent("attack", attack)
	_pump()
	_check("без биомассы атака сразу разрешается",
		not clients[0].state.has("pending_defense") and clients[0].events.size() == event_count + 1)
	_check("активация атакующего сохранилась", attacker.activated)
	_test_vergil_counterattack(game, attacker)
	_test_blast_defense(game, hud)
	_test_timeout(token, game, defender, attack)
	scene.queue_free()
	GameConfig.online = false
	GameConfig.client = null


func _test_vergil_counterattack(game: Game, attacker: Unit) -> void:
	_next_active_turn()
	var coord := Vector2i(-1, 0)
	game.board.set_terrain(coord, Board.TERRAIN_GRASS)
	var elves := FactionData.load_file("res://data/factions/elves.json")
	var vergil: Unit
	for definition in FactionData.unit_defs(elves):
		if definition["id"] == "vergil":
			vergil = game.add_unit_from_data(4, coord, definition)
			break
	if vergil == null:
		_check("Вергилий доступен в сетевом бою", false)
		return
	var event_count := clients[0].events.size()
	game.dice.force([1, 4, 4, 1], ["white"])
	clients[1].intent("attack", {"from": [attacker.coord.x, attacker.coord.y],
		"target": [coord.x, coord.y], "activate": true})
	_pump()
	_check("сетевой бой выполнил ответный удар Вергилия", attacker.wounded and not vergil.wounded)
	_check("четыре клиента получили контратаку без паузы биомассы", clients.all(func(client: GameClient):
		return (client.events.size() == event_count + 1 and client.events.back().has("counterattack")
			and not client.state.has("pending_defense"))))
	attacker.wounded = false
	game.units.erase(vergil)


func _test_blast_defense(game: Game, hud: Hud) -> void:
	_next_active_turn()
	var from := Vector2i(-1, 0)
	var target := Vector2i(-1, 1)
	var cell := Vector2i(-2, 1)
	for coord in [from, target, cell]:
		game.board.set_terrain(coord, Board.TERRAIN_GRASS)
	var bomber := game.add_unit(2, from).configure("commander", 3, 2, 2)
	bomber.with_ability("explosion")
	var victim := game.add_unit(1, target).configure("pawn", 2, 0, 1)
	victim.wounded = true
	game.current_player = 1
	game.place_cocoon(1, cell)
	game.current_player = 2
	game.biomass[1] = 1
	game.dice.force([4, 1, 4])
	clients[1].intent("attack", {"from": [from.x, from.y], "target": [target.x, target.y], "activate": true})
	_pump()
	var primary: Dictionary = clients[0].state.get("pending_defense", {})
	_press_defense(hud, "пропустить")
	_pump()
	var wave: Dictionary = clients[0].state.get("pending_defense", {})
	_check("у копии отдельное окно защиты от Взрыва", wave.get("kind") == "explosion"
		and int(wave.get("id", 0)) > int(primary.get("id", 0))
		and hud._defend_title.text.begins_with("Защита от Взрыва"))
	_press_defense(hud, "броня")
	_pump()
	var replica := game.unit_at(cell)
	var gained := Game.BIOMASS_PER_LOSS + game.biomass_artifact_bonus(1)
	_check("после защиты копия уцелела, потрачена одна биомасса",
		replica != null and not replica.wounded and game.biomass_of(1) == gained)
	_check("четыре клиента получили одинаковый итог Взрыва", clients.all(func(client: GameClient):
		return (client.events.back().get("kind") == "explosion"
			and int(client.events.back()["damage"]) == 6
			and int(client.events.back()["defense"]) == 6
			and not client.state.has("pending_defense"))))


func _test_timeout(token: String, game: Game, defender: Unit, attack: Dictionary) -> void:
	_next_active_turn()
	game.biomass[1] = 1
	defender.wounded = false
	game.dice.force([4, 1], ["white"])
	var event_count := clients[0].events.size()
	clients[1].intent("attack", attack)
	_pump()
	var id := int(clients[0].state.get("pending_defense", {}).get("id", -1))
	var essence_before := game.essence_of(2)
	clients[1].intent("use_urn_of_souls")
	_pump()
	_check("во время ожидания нельзя потратить урну",
		_rejected(1).contains("ответа") and not game.urn_used.get(2, false) and game.essence_of(2) == essence_before)
	# Сдвигаем дедлайн уже объявленной атаки, чтобы тест не ждал 30 секунд.
	server.rooms[token]["defense_deadline_ms"] = Time.get_ticks_msec()
	clients[0].intent("defend_attack", {"defense_id": id, "boost": true})
	_pump()
	_check("по таймеру бросок выполнен без усиления", defender.wounded and game.biomass_of(1) == 1)
	_check("поздний ответ не запускает второй бросок",
		clients[0].events.size() == event_count + 1 and _rejected(0).contains("нет атаки"))
	_check("четыре клиента получили признак истечения времени", clients.all(func(client: GameClient):
		return bool(client.events.back().get("defense_timed_out", false)) and not client.state.has("pending_defense")))
	clients[1].intent("use_urn_of_souls")
	_pump()
	_check("в своём ходе после броска Нежить впервые использовала урну",
		game.urn_used.get(2, false) and game.essence_of(2) == Game.ESSENCE_MAX)
	clients[1].intent("use_urn_of_souls")
	_pump()
	_check("второе использование урны отклонено", _rejected(1).contains("уже использована"))

	_next_active_turn()
	game.dice.force([1, 4])
	clients[1].intent("attack", attack)
	_pump()
	clients[0].ws.close()
	_pump()
	server.rooms[token]["defense_deadline_ms"] = Time.get_ticks_msec()
	_pump()
	_check("отключение защитника не останавливает таймер",
		game.pending_defender() == null and bool(clients[1].events.back().get("defense_timed_out", false)))


func _press_defense(hud: Hud, text: String) -> void:
	for child in hud._defend_panel.get_child(0).get_children():
		if child is Button and child.text.contains(text):
			child.pressed.emit()
			return


func _next_active_turn() -> void:
	for seat in [2, 3, 4, 1]:
		clients[seat - 1].intent("end_turn")
		_pump()


func _rejected(index: int) -> String:
	return str(clients[index].last("rejected").get("reason", ""))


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

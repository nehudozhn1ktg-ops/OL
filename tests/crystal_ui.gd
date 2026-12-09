extends SceneTree

const MAIN := preload("res://scenes/main.tscn")
const PORT := 18461
const CRYSTAL_CELL := Vector2i(0, 1)
const OPPONENT_CELL := Vector2i(0, 2)

var failures := 0
var checks := 0


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, label: String) -> void:
	print(("OK " if ok else "FAIL ") + label)
	checks += 1
	failures += int(not ok)


func _click(pos: Vector2) -> void:
	var event := InputEventMouseButton.new()
	event.position = pos
	event.global_position = pos
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	root.push_input(event, true)
	event = event.duplicate()
	event.pressed = false
	root.push_input(event, true)


func _press(code: Key) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.keycode = code
	event.pressed = true
	root.push_input(event, true)


func _click_cell(grid: HexGrid, cell: Vector2i) -> void:
	_click(grid.to_global(grid.hex_to_pixel(cell)))


func _pick(menu: PopupMenu, id: int) -> void:
	menu.set_focused_item(menu.get_item_index(id))
	_press(KEY_ENTER)


func _assign_units(game: Game) -> void:
	game.units.clear()
	for coord in [CRYSTAL_CELL, OPPONENT_CELL]:
		game.board.set_terrain(coord, Board.TERRAIN_GRASS)
	game.add_unit(1, CRYSTAL_CELL).configure("commander", 3, 2, 2).with_ability("crystal_gamble")
	game.add_unit(2, OPPONENT_CELL).configure("pawn", 2, 2, 0)


func _local() -> void:
	var scene := MAIN.instantiate()
	root.add_child(scene)
	var grid: HexGrid = scene.get_node("HexGrid")
	var hud: Hud = scene.get_node("UI/Hud")
	var board := Board.new()
	board.build_disk(3)
	grid.game = Game.new()
	grid.game.setup(board, Dice.new(7))
	grid.board = board
	_assign_units(grid.game)
	grid._fit_to_view()
	await process_frame
	await process_frame

	grid.game.dice.force([3, 1], ["white"])
	_click_cell(grid, CRYSTAL_CELL)
	_press(KEY_S)
	_click_cell(grid, OPPONENT_CELL)
	var menu := hud.get_node("CrystalAttack") as PopupMenu
	_check(menu.visible and grid.game.dice.forced_rolls.size() == 2, "local: target opens guess without rolling")
	await process_frame
	_press(KEY_ESCAPE)
	await process_frame
	_check(not menu.visible and not grid.game.unit_at(CRYSTAL_CELL).attacked, "local: cancel leaves attack unused")
	_click_cell(grid, OPPONENT_CELL)
	await process_frame
	_pick(menu, 2)
	_check(str(scene.get_node("UI/Hint").text).contains("урон 7 против защиты 1"),
		"local: odd attack grants +2")

	grid.end_turn()
	grid.game.dice.force([4, 2], ["white"])
	_click_cell(grid, OPPONENT_CELL)
	_press(KEY_S)
	_click_cell(grid, CRYSTAL_CELL)
	await process_frame
	_check(hud._btn_crystal_even.is_visible_in_tree() and grid.game.dice.forced_rolls.size() == 2,
		"local: defense controls open before either roll")
	_click(hud._btn_crystal_even.get_global_rect().get_center())
	_check(str(scene.get_node("UI/Hint").text).contains("урон 6 против защиты 6")
		and not grid.pending_defense and not hud._defend_panel.visible,
		"local: even defense grants +2 and closes panel")
	scene.free()


func _local_reactions() -> void:
	var cases := [[true, true], [true, false], [false, true], [false, false]]
	for pair in cases:
		var fort := bool(pair[0])
		var crystal_attacks := bool(pair[1])
		var scene := MAIN.instantiate()
		root.add_child(scene)
		var grid: HexGrid = scene.get_node("HexGrid")
		var hud: Hud = scene.get_node("UI/Hud")
		var board := Board.new()
		board.build_disk(3)
		grid.game = Game.new()
		var game := grid.game
		game.setup(board, Dice.new(7))
		grid.board = board
		grid._fit_to_view()
		await process_frame
		await process_frame
		var mover := game.add_unit(1, Vector2i(0, 1)).configure("pawn", 3, 2, 2)
		var guard := game.add_unit(2, Vector2i(1, 0)).configure("commander", 3, 2, 5)
		if fort:
			board.set_terrain(guard.coord, Board.TERRAIN_FORT)
		else:
			guard.with_ability("counterattack_if_defended_in_melee")
		var crystal: Unit = guard if crystal_attacks else mover
		crystal.with_ability("crystal_gamble")
		if fort:
			game.dice.force([4, 2], ["white"])
		else:
			game.dice.force([1, 4, 4, 2], ["white"])

		_click_cell(grid, mover.coord)
		_press(KEY_A if fort else KEY_S)
		_click_cell(grid, Vector2i.ZERO if fort else guard.coord)
		if not fort:
			if crystal_attacks:
				await process_frame
				_click(hud._btn_crystal_even.get_global_rect().get_center())
			else:
				await process_frame
				_pick(hud._crystal_attack_menu, 2)
		await process_frame
		var role := "attack" if crystal_attacks else "defense"
		var kind := "fort" if fort else "counterattack"
		_check(grid.pending_reaction() == kind and grid.is_crystal_reaction_attack() == crystal_attacks
			and hud._btn_crystal_odd.is_visible_in_tree() and game.dice.forced_rolls.size() == 2,
			"local %s %s: choose before both rolls" % [kind, role])
		hud._on_tile_hovered_changed(guard.coord, true)
		_check(not hud._tooltip.visible, "local %s %s: tooltip leaves both choices visible" % [kind, role])
		_click(hud._btn_crystal_even.get_global_rect().get_center())
		_check(not hud._defend_panel.visible and game.pending_response_unit() == null
			and game.dice.forced_rolls.is_empty(), "local %s %s: one click resolves the reaction" % [kind, role])
		scene.free()


func _pump(server: GameServer, clients: Array[GameClient]) -> void:
	for tick in 35:
		server.poll()
		for client in clients:
			client.poll()
		OS.delay_msec(3)


func _network() -> void:
	var server := GameServer.new()
	server.tcp = TCPServer.new()
	_check(server.tcp.listen(PORT, "127.0.0.1") == OK, "network: loopback server starts")
	var clients: Array[GameClient] = []
	for seat in 4:
		var client := GameClient.new()
		client.connect_to_server("ws://127.0.0.1:%d/" % PORT)
		clients.append(client)
	_pump(server, clients)
	var host := clients[0]
	var opponent := clients[1]
	host.create_room()
	_pump(server, clients)
	for i in range(1, 4):
		clients[i].join_room(host.room_token)
	_pump(server, clients)
	_check(not host.state.is_empty(), "network: room starts with four seats")
	if host.state.is_empty():
		server.stop()
		return

	var room: Dictionary = server.rooms[host.room_token]
	var game: Game = room["game"]
	_assign_units(game)
	game.factions[1] = "elemental"
	game.dice.force([3, 2], ["white"])
	server._broadcast(host.room_token, {"type": "state", "payload": server._state(host.room_token)})
	_pump(server, clients)
	GameConfig.online = true
	GameConfig.client = host
	var scene := MAIN.instantiate()
	root.add_child(scene)
	var grid: HexGrid = scene.get_node("HexGrid")
	var hud: Hud = scene.get_node("UI/Hud")
	await process_frame
	await process_frame

	var fields := {"from": [0, 1], "target": [0, 2], "activate": true, "crystal_guess": "invalid"}
	host.intent("attack", fields)
	_pump(server, clients)
	_check(host.last("rejected").get("reason", "").contains("чётности")
		and not game.unit_at(CRYSTAL_CELL).activated and game.dice.forced_rolls.size() == 2,
		"network: server rejects invalid guess before spending activation or rolling")
	_click_cell(grid, CRYSTAL_CELL)
	_click_cell(grid, OPPONENT_CELL)
	var menu := hud.get_node("CrystalAttack") as PopupMenu
	_check(menu.visible and game.dice.forced_rolls.size() == 2, "network: Crystal click prompts before sending attack")
	await process_frame
	_pick(menu, 2)
	_pump(server, clients)
	var event: Dictionary = opponent.last("event").get("payload", {})
	_check(int(event.get("damage", 0)) == 7 and int(event.get("defense", 0)) == 2,
		"network: server rolls odd and broadcasts +2 attack")

	host.intent("end_turn")
	_pump(server, clients)
	game.dice.force([4, 2], ["white"])
	opponent.intent("attack", {"from": [0, 2], "target": [0, 1], "activate": true})
	_pump(server, clients)
	await process_frame
	var defense_id := int(host.state.get("pending_defense", {}).get("id", 0))
	_check(defense_id > 0 and hud._btn_crystal_even.is_visible_in_tree() and game.dice.forced_rolls.size() == 2,
		"network: Crystal owner gets defense controls before server rolls")
	opponent.intent("defend_attack", {"defense_id": defense_id, "armor_boost": 0, "crystal_guess": "odd"})
	_pump(server, clients)
	_check(game.dice.forced_rolls.size() == 2 and opponent.last("rejected").get("reason", "").contains("защитник"),
		"network: another seat cannot answer for Crystal")
	_click(hud._btn_crystal_even.get_global_rect().get_center())
	_pump(server, clients)
	event = opponent.last("event").get("payload", {})
	_check(int(event.get("damage", 0)) == 6 and int(event.get("defense", 0)) == 6
		and host.state.get("pending_defense", {}).is_empty(),
		"network: defense UI sends even before server resolves")

	game.begin_turn()
	game.dice.force([3, 2], ["white"])
	opponent.intent("attack", {"from": [0, 2], "target": [0, 1], "activate": true})
	_pump(server, clients)
	var next_id := int(host.state.get("pending_defense", {}).get("id", 0))
	host.intent("defend_attack", {"defense_id": defense_id, "armor_boost": 0, "crystal_guess": "even"})
	_pump(server, clients)
	_check(next_id > defense_id and game.dice.forced_rolls.size() == 2
		and host.last("rejected").get("reason", "").contains("устарел"),
		"network: stale guess cannot answer a new attack")
	room["defense_deadline_ms"] = Time.get_ticks_msec() - 1
	_pump(server, clients)
	event = opponent.last("event").get("payload", {})
	_check(bool(event.get("defense_timed_out", false)) and int(event.get("defense", 0)) == 4
		and game.pending_defender() == null, "network: existing defense timeout resolves without parity bonus")

	game.unit_at(OPPONENT_CELL).coord = Vector2i(0, 3)
	game.board.set_terrain(CRYSTAL_CELL, Board.TERRAIN_FORT)
	game.begin_turn()
	game.dice.force([3, 1, 4], ["white"])
	opponent.intent("move", {"from": [0, 3], "to": [0, 2]})
	_pump(server, clients)
	await process_frame
	var reaction: Dictionary = host.state.get("pending_defense", {})
	var reaction_id := int(reaction.get("id", 0))
	_check(reaction.get("player") == host.seat and reaction.get("crystal_attack", false)
		and hud._btn_crystal_odd.is_visible_in_tree() and game.dice.forced_rolls.size() == 3,
		"network: fort attack waits for off-turn Crystal owner before rolling")
	var reply := {"defense_id": reaction_id, "armor_boost": 0, "crystal_guess": "odd"}
	opponent.intent("defend_attack", reply)
	opponent.intent("end_turn")
	_pump(server, clients)
	_check(game.dice.forced_rolls.size() == 3 and game.current_player == opponent.seat
		and int(host.state.get("pending_defense", {}).get("id", 0)) == reaction_id,
		"network: movement owner cannot answer for the fort or end the turn during the choice")
	_click(hud._btn_crystal_odd.get_global_rect().get_center())
	_pump(server, clients)
	event = opponent.last("event").get("payload", {})
	_check(event.get("kind") == "fort" and int(event.get("damage", 0)) == 7
		and host.state.get("pending_defense", {}).is_empty() and game.dice.forced_rolls == [4],
		"network: attack choice from UI applies bonus and clears the fort window")
	var event_count := opponent.events.size()
	host.intent("defend_attack", reply)
	_pump(server, clients)
	_check(opponent.events.size() == event_count and game.dice.forced_rolls == [4],
		"network: duplicated fort reply neither rolls again nor emits another blow")

	scene.free()
	GameConfig.online = false
	GameConfig.client = null
	for client in clients:
		client.ws.close()
	server.stop()


func _run() -> void:
	root.content_scale_size = Vector2i.ZERO
	root.size = Vector2i(620, 620)
	await process_frame
	await _local()
	await _local_reactions()
	await _network()
	print("Crystal UI: %d checks, %d failed" % [checks, failures])
	quit(int(failures > 0))

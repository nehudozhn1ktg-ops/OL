extends SceneTree

## NET-001, авторитетный матч: сервер сам строит партию на 4, применяет
## end_turn только от текущего игрока и рассылает state всем.
## Запуск: godot --headless --path . --script res://tests/server_match.gd

const PORT := 8128

var failures: int = 0
var checks: int = 0


class Client:
	extends RefCounted

	var ws: WebSocketPeer
	var inbox: Array = []

	func _init():
		ws = WebSocketPeer.new()

	func send(obj: Dictionary) -> void:
		ws.send_text(JSON.stringify(obj))

	func poll() -> void:
		ws.poll()
		while ws.get_available_packet_count() > 0:
			var m = JSON.parse_string(ws.get_packet().get_string_from_utf8())
			if m is Dictionary:
				inbox.append(m)

	func received(type: String) -> Dictionary:
		for m in inbox:
			if m.get("type", "") == type:
				return m
		return {}

	func last(type: String) -> Dictionary:
		var result := {}
		for m in inbox:
			if m.get("type", "") == type:
				result = m
		return result


func _init() -> void:
	_test_match()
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


func _test_match() -> void:
	print("Авторитетный матч: старт на 4 и очередь ходов")
	var server := GameServer.new()
	_check("сервер слушает", server.listen(PORT) == OK)

	var clients: Array[Client] = []
	for i in 4:
		var c := Client.new()
		c.ws.connect_to_url("ws://127.0.0.1:%d/" % PORT)
		clients.append(c)
	_pump(server, clients, 1500)

	clients[0].send({"type": "create_room"})
	_pump(server, clients, 300)
	var created := clients[0].received("room_created")
	var token: String = str(created.get("payload", {}).get("invite_token", ""))

	for i in range(1, 4):
		clients[i].send({"type": "join_room", "payload": {"invite_token": token}})
	_pump(server, clients, 600)

	for i in 4:
		_check("игрок %d: матч стартовал" % (i + 1), clients[i].received("match_started").has("payload"))
	var state0 := clients[0].received("state")
	_check("state: 24 фигуры", int(state0.get("payload", {}).get("units", []).size()) == 24)
	_check("state: первым ходит игрок 1", int(state0.get("payload", {}).get("current_player", -1)) == 1)

	# Чужой ход до очереди отклоняется сервером.
	clients[1].send({"type": "intent", "payload": {"action": "end_turn"}})
	_pump(server, clients, 300)
	_check("ход игрока 2 до очереди отклонён",
		str(clients[1].received("rejected").get("reason", "")).contains("другого"))

	# Очередь 1→2→3→4→1 через сервер.
	for i in 4:
		clients[i].send({"type": "intent", "payload": {"action": "end_turn"}})
		_pump(server, clients, 300)
	var state_last := clients[0].last("state")
	_check("после 4 ходов снова игрок 1", int(state_last.get("payload", {}).get("current_player", -1)) == 1)
	_check("раунд 2", int(state_last.get("payload", {}).get("turn_number", -1)) == 2)

	for i in 3:
		clients[i].send({"type": "intent", "payload": {"action": "end_turn"}})
		_pump(server, clients, 150)
	var elf_state: Dictionary = clients[3].last("state").get("payload", {})
	var energy: Dictionary = elf_state.get("nature_energy", {})
	_check("начало хода эльфов: два жетона доступны", energy.get("ok") and int(energy.get("remaining", 0)) == 2)
	clients[3].send({"type": "intent", "payload": {"action": "nature_energy"}})
	_pump(server, clients, 200)
	energy = clients[3].last("state").get("payload", {}).get("nature_energy", {})
	_check("сервер тратит жетон и отмечает применение в этом ходу",
		int(energy.get("remaining", 0)) == 1 and not energy.get("ok", true))
	_check("другие клиенты получили ту же энергию", clients[0].last("state").get("payload", {}).get("nature_energy", {}) == energy)
	clients[3].send({"type": "intent", "payload": {"action": "nature_energy"}})
	_pump(server, clients, 150)
	_check("повторное использование в тот же ход отклонено", str(clients[3].last("rejected").get("reason", "")).contains("уже использована"))
	var activated := 0
	for unit in elf_state.get("units", []):
		if int(unit["owner"]) == 4 and activated < 3:
			clients[3].send({"type": "intent", "payload": {"action": "activate", "from": [unit["q"], unit["r"]]}})
			activated += 1
	_pump(server, clients, 200)
	var active_elves := 0
	for unit in clients[3].last("state").get("payload", {}).get("units", []):
		if int(unit["owner"]) == 4 and unit["activated"]:
			active_elves += 1
	_check("сервер разрешил третью активацию", active_elves == 3)
	clients[3].send({"type": "intent", "payload": {"action": "end_turn"}})
	_pump(server, clients, 120)

	clients[0].send({"type": "intent", "payload": {"action": "use_urn_of_souls"}})
	_pump(server, clients, 120)
	_check("сервер отклоняет применение урны людьми или заражёнными",
		str(clients[0].last("rejected").get("reason", "")).contains("нежит"))
	clients[0].send({"type": "intent", "payload": {"action": "end_turn"}})
	_pump(server, clients, 120)
	clients[1].send({"type": "intent", "payload": {"action": "use_urn_of_souls"}})
	_pump(server, clients, 120)
	for i in 4:
		var urn: Dictionary = clients[i].last("state").get("payload", {}).get("urns", {}).get("2", {})
		_check("клиент %d: урна потрачена, эссенция 4" % (i + 1),
			int(urn.get("essence", -1)) == 4 and not urn.get("available", true))
	clients[1].send({"type": "intent", "payload": {"action": "end_turn"}})
	_pump(server, clients, 120)
	var urn: Dictionary = clients[1].last("state").get("payload", {}).get("urns", {}).get("2", {})
	_check("сервер вернул стартовую эссенцию", int(urn.get("essence", -1)) == 1)

	for i in [2, 3]:
		clients[i].send({"type": "intent", "payload": {"action": "end_turn"}})
		_pump(server, clients, 120)
	var game: Game = server.rooms[token]["game"]
	for coord in [Vector2i.ZERO, Vector2i(1, 0), Vector2i(0, 1)]:
		game.board.set_terrain(coord, Board.TERRAIN_GRASS)
	game.add_unit(1, Vector2i.ZERO)
	var cocoon_attacker := game.add_unit(2, Vector2i(0, 1))
	clients[0].send({"type": "intent", "payload": {"action": "place_cocoon", "target": [1, 0]}})
	_pump(server, clients, 120)
	_check("сетевой кокон появился у четырёх клиентов", clients.all(func(client: Client):
		var cocoons: Array = client.last("state").get("payload", {}).get("cocoons", [])
		return cocoons.size() == 1 and int(cocoons[0].get("owner", 0)) == 1))
	clients[0].send({"type": "intent", "payload": {"action": "move", "from": [0, 0], "to": [1, 0]}})
	_pump(server, clients, 120)
	_check("сервер не разрешает шаг на кокон", str(clients[0].last("rejected").get("reason", "")).contains("кокон"))
	clients[0].send({"type": "intent", "payload": {"action": "end_turn"}})
	_pump(server, clients, 120)
	clients[1].send({"type": "intent", "payload": {
		"action": "attack", "from": [0, 1], "target": [1, 0], "activate": true}})
	_pump(server, clients, 120)
	_check("атака разрушила кокон и потратила действие", game.cocoon.is_empty() and cocoon_attacker.attacked)
	_check("после разрушения кокон исчез у четырёх клиентов", clients.all(func(client: Client):
		return client.last("state").get("payload", {}).get("cocoons", []).is_empty()))

	server.stop()
	for c in clients:
		c.ws.close()

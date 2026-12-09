extends SceneTree

## NET-001, переподключение (аудит P3): гость обрывает связь и возвращается
## в ту же партию с ключом сессии.
## Запуск: godot --headless --path . --script res://tests/server_reconnect.gd

const PORT := 8132

var failures: int = 0
var checks: int = 0


func _init() -> void:
	_test_reconnect()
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


func _test_reconnect() -> void:
	print("Переподключение: обрыв → возврат в ту же партию")
	var server := GameServer.new()
	server.listen(PORT)

	var clients: Array[GameClient] = []
	for i in 4:
		var c := GameClient.new()
		c.connect_to_server("ws://127.0.0.1:%d/" % PORT)
		clients.append(c)
	_pump(server, clients, 1500)

	clients[0].hello("Аня")
	clients[0].create_room()
	_pump(server, clients, 400)
	var token := clients[0].room_token
	for i in range(1, 4):
		clients[i].join_room(token)
	_pump(server, clients, 800)
	_check("матч стартовал", not clients[0].state.is_empty())

	var guest2 := clients[1].guest_id
	var resume_token := clients[1].resume_token
	_check("при обычном входе выданы идентификатор и ключ сессии",
		guest2 != 0 and not resume_token.is_empty() and resume_token != token)
	_check("у разных мест разные ключи сессии", resume_token != clients[2].resume_token)

	# Игрок 2 обрывает связь.
	clients[1].ws.close()
	_pump(server, clients, 400)
	_check("соединение игрока 2 закрыто", clients[1].connected == false or clients[1].ws.get_ready_state() != WebSocketPeer.STATE_OPEN)

	# Идентификатор гостя сам по себе не подтверждает право на место.
	var c2b := GameClient.new()
	c2b.connect_to_server("ws://127.0.0.1:%d/" % PORT)
	clients[1] = c2b
	_pump(server, clients, 400)
	c2b.resume("Игрок2", guest2)
	_pump(server, clients, 600)
	_check("восстановление без ключа отклонено", c2b.last("rejected").get("code") == "resume_unavailable"
		and c2b.seat == 0 and c2b.state.is_empty())
	c2b.resume("Игрок2", guest2, resume_token)
	_pump(server, clients, 400)

	_check("вернулся прежний guest_id", c2b.guest_id == guest2)
	_check("вернулось место 2", c2b.seat == 2)
	_check("вернулся state (та же партия)", not c2b.state.is_empty())
	_check("state содержит 24 фигуры", int(c2b.state.get("units", []).size()) == 24)

	var recovery_messages: Array[String] = []
	c2b.recovery_message.connect(func(message: String): recovery_messages.append(message))
	c2b.auto_reconnect = true
	c2b.ws.close()
	c2b.poll()
	_check("во время восстановления игровые команды приостановлены", not c2b.can_send_intent())
	clients[0].intent("end_turn")
	_pump(server, clients, 1400)
	_check("тот же клиент автоматически вернулся на своё место",
		c2b.connected and c2b.can_send_intent() and c2b.seat == 2
		and c2b.guest_id == guest2 and recovery_messages.size() == 2)
	_check("клиент получил ход, сделанный во время обрыва", int(c2b.state.get("current_player", 0)) == 2)
	c2b.intent("end_turn")
	_pump(server, clients, 150)
	_check("после восстановления первая команда принята",
		int(clients[0].state.get("current_player", 0)) == 3)

	var replacement := GameClient.new()
	replacement.connect_to_server("ws://127.0.0.1:%d/" % PORT)
	clients.append(replacement)
	_pump(server, clients, 200)
	replacement.resume("Игрок2", guest2, resume_token)
	_pump(server, clients, 500)
	_check("после переноса места старое соединение закрыто без повторного захвата",
		replacement.seat == 2 and replacement.can_send_intent()
		and not c2b.connected and recovery_messages.back().contains("другом подключении"))

	server.stop()
	for c in clients:
		c.ws.close()

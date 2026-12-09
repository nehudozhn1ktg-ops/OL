class_name GameClient
extends RefCounted

## Сетевой клиент OneLife (NET-001): подключение к серверу, комнаты, намерения.
## GUI-клиент рисует серверный state и шлёт intent через этот класс. Чистая логика,
## без сцен — проверяется тестом tests/e2e_game.gd.

signal message_received(message: Dictionary)
signal recovery_message(text: String)

const RETRY_DELAY_MS := 1000

var ws: WebSocketPeer = null
var inbox: Array = []
var connected: bool = false
var auto_reconnect := false

var guest_id: int = 0
var resume_token := ""
var nick: String = ""
var room_token: String = ""
var seat: int = 0
## Последний `state` от сервера (Dictionary): current_player, units, scores...
var state: Dictionary = {}
## События боя (удары, ранения, гибель) — для анимаций.
var events: Array = []
var _seq: int = 0
var _url := ""
var _retry_after := 0
var _recovering := false
var _resume_sent := false
var _resume_unavailable := false


func connect_to_server(url: String) -> void:
	_url = url
	_open_socket()


func _open_socket() -> void:
	connected = false
	ws = WebSocketPeer.new()
	ws.connect_to_url(_url)
	_retry_after = Time.get_ticks_msec() + RETRY_DELAY_MS
	_resume_sent = false


func poll() -> void:
	if ws == null:
		return
	ws.poll()
	connected = ws.get_ready_state() == WebSocketPeer.STATE_OPEN
	while ws.get_available_packet_count() > 0:
		_on_message(JSON.parse_string(ws.get_packet().get_string_from_utf8()))
	if auto_reconnect and not state.is_empty() and not resume_token.is_empty() and not _resume_unavailable:
		_poll_reconnect()


func _poll_reconnect() -> void:
	if ws.get_ready_state() == WebSocketPeer.STATE_CLOSED:
		if ws.get_close_reason() == "session resumed":
			_recovering = false
			_resume_unavailable = true
			recovery_message.emit("Это место уже открыто в другом подключении.")
			return
		if not _recovering:
			_recovering = true
			recovery_message.emit("Связь потеряна. Восстанавливаем подключение…")
		if Time.get_ticks_msec() >= _retry_after:
			_open_socket()
	elif connected and _recovering and not _resume_sent:
		resume(nick, guest_id, resume_token)
		_resume_sent = true


func can_send_intent() -> bool:
	return connected and not _recovering and not _resume_unavailable


func send(obj: Dictionary) -> void:
	if connected:
		obj["seq"] = _seq
		if ws.send_text(JSON.stringify(obj)) == OK:
			_seq += 1


func hello(nick_: String) -> void:
	nick = nick_
	send({"type": "hello", "payload": {"nick": nick}})


func resume(nick_: String, guest_id_: int, resume_token_: String = "") -> void:
	nick = nick_
	send({"type": "hello", "payload": {"nick": nick, "guest_id": guest_id_,
		"resume_token": resume_token_}})


func create_room(faction: String = "") -> void:
	send({"type": "create_room", "payload": {"faction": faction}})


func join_room(token: String, faction: String = "") -> void:
	send({"type": "join_room", "payload": {"invite_token": token, "faction": faction}})


## Намерение хода: intent("move", {"from": [q,r], "to": [q,r]}).
func intent(action: String, fields: Dictionary = {}) -> void:
	if not can_send_intent():
		return
	var payload := fields.duplicate()
	payload["action"] = action
	send({"type": "intent", "payload": payload})


func last(type: String) -> Dictionary:
	var result := {}
	for m in inbox:
		if m.get("type", "") == type:
			result = m
	return result


func _on_message(m) -> void:
	if not m is Dictionary:
		return
	inbox.append(m)
	match str(m.get("type", "")):
		"welcome":
			var payload: Dictionary = m.get("payload", {})
			guest_id = int(payload.get("guest_id", 0))
			resume_token = str(payload.get("resume_token", ""))
			_seq = maxi(_seq, int(payload.get("next_seq", 0)))
		"room_created", "seat_assigned":
			room_token = str(m.get("payload", {}).get("invite_token", ""))
			seat = int(m.get("payload", {}).get("player", 0))
			guest_id = int(m.get("payload", {}).get("guest_id", guest_id))
			resume_token = str(m.get("payload", {}).get("resume_token", resume_token))
		"state":
			state = m.get("payload", {})
			if _recovering:
				_recovering = false
				recovery_message.emit("Связь восстановлена. Матч продолжается.")
		"rejected":
			if _recovering and m.get("code") == "resume_unavailable":
				_recovering = false
				_resume_unavailable = true
				recovery_message.emit("Матч недоступен. Откройте игру заново.")
		"event":
			events.append(m.get("payload", {}))
	message_received.emit(m)

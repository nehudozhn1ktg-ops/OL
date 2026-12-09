class_name GameServer
extends RefCounted

## Авторитетный сервер OneLife (NET-001): транспорт и комнаты.
## Чистая логика без сцен — проверяется headless-тестом tests/server.gd.
## Правила матча здесь не дублируются: их держит Game из scripts/rules/.
##
## Протокол (JSON): {type, payload, seq}. Типы: hello, welcome, create_room,
## room_created, join_room, seat_assigned, rejected. Дальше добавятся
## choose_faction / intent / state / event.

const MAX_SEATS := 4
const DEFENSE_TIMEOUT_MS := 30000
const STARTING_FUSION_TIMEOUT_MS := 30000

var tcp: TCPServer = null
## invite_token -> {seats: {seat:int -> peer_id}}
var rooms: Dictionary = {}
## Сессии гостей переживают разрыв WebSocket, пока работает сервер.
var _guests: Dictionary = {}

var _peers: Array[Dictionary] = []
var _next_peer_id: int = 1
var _crypto := Crypto.new()
## Время жизни незапущенной комнаты (мс) и лимит неудачных входов на peer.
var room_timeout_ms: int = 300000
var max_bad_joins: int = 10


func listen(port: int) -> Error:
	tcp = TCPServer.new()
	return tcp.listen(port)


func stop() -> void:
	if tcp != null:
		tcp.stop()


func peer_count() -> int:
	return _peers.size()


func room_count() -> int:
	return rooms.size()


## Один шаг сервера: принять новые соединения, разобрать входящие, вычистить
## закрытые. Зовётся в цикле (headless server) или из теста.
func poll() -> void:
	_expire_starting_fusions()
	_expire_defense_waits()
	while tcp != null and tcp.is_connection_available():
		var ws := WebSocketPeer.new()
		ws.accept_stream(tcp.take_connection())
		_peers.append({"ws": ws, "id": _next_peer_id, "nick": "гость", "room": "", "player": 0,
			"seq": -1, "bad_joins": 0, "resume_token": _new_token()})
		_next_peer_id += 1

	for peer in _peers:
		var ws: WebSocketPeer = peer["ws"]
		ws.poll()
		while ws.get_ready_state() == WebSocketPeer.STATE_OPEN and ws.get_available_packet_count() > 0:
			_handle(peer, ws.get_packet().get_string_from_utf8())

	_peers = _peers.filter(func(peer): return peer["ws"].get_ready_state() != WebSocketPeer.STATE_CLOSED)
	if room_timeout_ms > 0:
		_expire_rooms()


func _handle(p: Dictionary, raw: String) -> void:
	var msg = JSON.parse_string(raw)
	if not msg is Dictionary or not msg.has("type"):
		_send(p, {"type": "rejected", "reason": "плохой json"})
		return
	var seq := int(msg.get("seq", -1))
	if seq >= 0:
		if seq <= int(p.get("seq", -1)):
			_send(p, {"type": "rejected", "reason": "повтор сообщения"})
			return
		p["seq"] = seq
		_save_guest(p)
	var payload: Dictionary = msg.get("payload", {})
	match str(msg["type"]):
		"hello":
			_resume_or_register(p, payload)
		"create_room":
			_create_room(p, str(payload.get("faction", "")))
		"join_room":
			_join_room(p, str(payload.get("invite_token", "")), str(payload.get("faction", "")))
		"intent":
			_intent(p, payload)
		_:
			_send(p, {"type": "rejected", "reason": "неизвестный тип сообщения"})


func _create_room(p: Dictionary, faction: String) -> void:
	if p["room"] != "":
		_send(p, {"type": "rejected", "reason": "уже в комнате"})
		return
	if not faction.is_empty() and not MatchSetup.PLAYABLE_FACTIONS.has(faction):
		_send(p, {"type": "rejected", "reason": "неизвестная фракция"})
		return
	var token := _new_token()
	var choices: Dictionary = {}
	if not faction.is_empty():
		choices[1] = faction
	rooms[token] = {"seats": {1: p["id"]}, "faction_choices": choices, "created": Time.get_ticks_msec()}
	p["room"] = token
	p["player"] = 1
	_save_guest(p)
	_send_assignment(p, "room_created")


func _join_room(p: Dictionary, token: String, faction: String) -> void:
	if p["room"] != "":
		_send(p, {"type": "rejected", "reason": "уже в комнате"})
		return
	if not rooms.has(token):
		p["bad_joins"] = int(p.get("bad_joins", 0)) + 1
		if int(p["bad_joins"]) > max_bad_joins:
			_send(p, {"type": "rejected", "reason": "слишком много попыток"})
			return
		_send(p, {"type": "rejected", "reason": "комната не найдена"})
		return
	var room: Dictionary = rooms[token]
	var seats: Dictionary = room["seats"]
	if seats.size() >= MAX_SEATS:
		_send(p, {"type": "rejected", "reason": "комната полна"})
		return
	var choices: Dictionary = room["faction_choices"]
	if not faction.is_empty():
		if not MatchSetup.PLAYABLE_FACTIONS.has(faction):
			_send(p, {"type": "rejected", "reason": "неизвестная фракция"})
			return
		if choices.values().has(faction):
			_send(p, {"type": "rejected", "reason": "эта фракция уже выбрана, выберите другую"})
			return
	var seat := 1
	while seats.has(seat):
		seat += 1
	seats[seat] = p["id"]
	if not faction.is_empty():
		choices[seat] = faction
	p["room"] = token
	p["player"] = seat
	_save_guest(p)
	_send_assignment(p, "seat_assigned")
	if seats.size() >= MAX_SEATS:
		_start_match(token)


## Истечение незапущенных комнат (таймаут из аудита P3).
func _expire_rooms() -> void:
	var now := Time.get_ticks_msec()
	for token in rooms.keys():
		var room: Dictionary = rooms[token]
		var seats: Dictionary = room.get("seats", {})
		if seats.size() >= MAX_SEATS:
			continue
		if now - int(room.get("created", 0)) > room_timeout_ms:
			_broadcast(token, {"type": "room_closed", "payload": {"reason": "комната истекла"}})
			rooms.erase(token)


func _resume_or_register(p: Dictionary, payload: Dictionary) -> void:
	var resume_id := int(payload.get("guest_id", 0))
	if resume_id != 0:
		var rec: Dictionary = _guests.get(resume_id, {})
		var resume_token := str(payload.get("resume_token", ""))
		var room := str(rec.get("room", ""))
		if (resume_token.is_empty() or resume_token != rec.get("resume_token")
				or (not room.is_empty() and not rooms.has(room)) or not p["room"].is_empty()):
			_send(p, {"type": "rejected", "code": "resume_unavailable",
				"reason": "не удалось восстановить место в матче"})
			return
		for previous in _peers:
			if previous["id"] == resume_id and not is_same(previous, p):
				previous["id"] = 0
				previous["room"] = ""
				previous["player"] = 0
				previous["ws"].close(1000, "session resumed")
		_guests.erase(p["id"])
		p["id"] = resume_id
		p["nick"] = rec["nick"]
		p["room"] = room
		p["player"] = rec["player"]
		p["seq"] = rec["seq"]
		p["resume_token"] = rec["resume_token"]
	elif payload.has("nick") and str(payload["nick"]) != "":
		p["nick"] = str(payload["nick"])
	_save_guest(p)
	_send(p, {"type": "welcome", "payload": {"guest_id": p["id"], "nick": p["nick"],
		"resume_token": p["resume_token"], "next_seq": int(p["seq"]) + 1}})
	if p["room"] != "" and rooms.has(p["room"]):
		_send_assignment(p, "seat_assigned")
		if rooms[p["room"]].get("game") != null:
			_send(p, {"type": "state", "payload": _state(p["room"])})


func _send_assignment(p: Dictionary, type: String) -> void:
	_send(p, {"type": type, "payload": {"invite_token": p["room"], "player": p["player"],
		"guest_id": p["id"], "resume_token": p["resume_token"]}})


## Сохранить текущее состояние гостя (переживает обрыв).
func _save_guest(p: Dictionary) -> void:
	if int(p["id"]) > 0:
		_guests[int(p["id"])] = {"nick": p["nick"], "room": p["room"],
			"player": p["player"], "seq": int(p.get("seq", -1)), "resume_token": p["resume_token"]}


## Матч: когда комната заполнилась, сервер сам строит партию и становится
## единственным авторитетом правил. Клиент дальше шлёт только намерения.
func _start_match(token: String) -> void:
	var room: Dictionary = rooms[token]
	var board := Board.new()
	if not board.load_map(MatchSetup.MAP_PATH):
		_broadcast(token, {"type": "rejected", "reason": "не загрузилась карта"})
		return
	var game := Game.new()
	game.setup(board, null, MAX_SEATS)

	var faction_ids := _assign_factions(room["faction_choices"])
	MatchSetup.place(game, board, faction_ids)
	game.prepare_starting_fusion()
	if game.starting_fusion_player != 0:
		room["starting_fusion_deadline_ms"] = Time.get_ticks_msec() + STARTING_FUSION_TIMEOUT_MS
	room["game"] = game
	room["board"] = board
	room["factions"] = faction_ids
	_broadcast(token, {"type": "match_started", "payload": {"players": faction_ids}})
	_broadcast(token, {"type": "state", "payload": _state(token)})


func _assign_factions(requested: Dictionary) -> Dictionary:
	var assigned := requested.duplicate()
	var available: Array = MatchSetup.PLAYABLE_FACTIONS.duplicate()
	for faction in requested.values():
		available.erase(faction)
	for seat in range(1, MAX_SEATS + 1):
		var default_faction: String = MatchSetup.FACTIONS[seat - 1]
		if not assigned.has(seat) and available.has(default_faction):
			assigned[seat] = default_faction
			available.erase(default_faction)
	for seat in range(1, MAX_SEATS + 1):
		if not assigned.has(seat):
			assigned[seat] = available.pop_front()
	return assigned


## Намерение хода. Сервер проверяет, что ходит именно этот игрок, и применяет
## действие через правила (Game.can_*), затем рассылает state/event.
func _intent(p: Dictionary, payload: Dictionary) -> void:
	var token: String = p["room"]
	if token == "" or not rooms.has(token):
		_send(p, {"type": "rejected", "reason": "не в комнате"})
		return
	var game: Game = rooms[token].get("game")
	if game == null:
		_send(p, {"type": "rejected", "reason": "матч не начат"})
		return
	var action := str(payload.get("action", ""))
	if game.starting_fusion_player != 0:
		_starting_fusion_intent(p, token, game, action, payload)
		return
	if action == "defend_attack":
		_defend_attack(p, token, game, payload)
		return
	if game.winner != 0:
		_send(p, {"type": "rejected", "reason": "матч завершён"})
		return
	if game.pending_response_unit() != null:
		_send(p, {"type": "rejected", "reason": "дождитесь ответа защитника"})
		return
	if game.current_player != int(p["player"]):
		_send(p, {"type": "rejected", "reason": "сейчас ход другого игрока"})
		return
	match action:
		"end_turn":
			var artifact_players := game.artifact_effects.size()
			game.end_turn()
			if artifact_players < game.artifact_effects.size():
				_broadcast(token, {"type": "event", "payload": {"kind": "artifact",
					"reason": "Рассвет пятого раунда. Эффект Артефакта доступен всем."}})
			_broadcast(token, {"type": "state", "payload": _state(token)})
		"activate":
			_activate(p, token, game, payload)
		"move":
			_move(p, token, game, payload)
		"attack":
			_attack(p, token, game, payload)
		"prepare_surge":
			_prepare_surge(p, token, game, payload)
		"castle":
			_castle(p, token, game, payload)
		"fuse":
			_fuse(p, token, game, payload)
		"teleport":
			_teleport(p, token, game, payload)
		"ice_lance":
			_ice_lance(p, token, game, payload)
		"magnetism":
			_magnetism(p, token, game, payload)
		"resurrect_elemental":
			_resurrect_elemental(p, token, game, payload)
		"place_barricade":
			_place_barricade(p, token, game, payload)
		"place_cocoon":
			_place_cocoon(p, token, game, payload)
		"use_magic_shield":
			_use_magic_shield(p, token, game, payload)
		"cast_spell":
			_cast_spell(p, token, game, payload)
		"nature_energy":
			var verdict := game.use_nature_energy(game.current_player)
			if not verdict["ok"]:
				_send(p, {"type": "rejected", "reason": verdict["reason"]})
				return
			_broadcast(token, {"type": "state", "payload": _state(token)})
		"use_urn_of_souls":
			var result := game.use_urn_of_souls(int(p["player"]))
			if result["ok"]:
				_broadcast(token, {"type": "state", "payload": _state(token)})
			else:
				_send(p, {"type": "rejected", "reason": result["reason"]})
		_:
			_send(p, {"type": "rejected", "reason": "действие не поддерживается"})


func _starting_fusion_intent(p: Dictionary, token: String, game: Game, action: String, payload: Dictionary) -> void:
	var player := int(p["player"])
	if player != game.starting_fusion_player or action not in ["starting_fusion", "skip_starting_fusion"]:
		_send(p, {"type": "rejected", "reason": "дождитесь предстартового выбора Эфиральда"})
		return
	if action == "skip_starting_fusion":
		game.skip_starting_fusion(player)
		_finish_starting_fusion(token, "Эфиральд пропустил предстартовое слияние.")
		return
	if not _valid_coord(payload.get("from")) or not _valid_coord(payload.get("target")):
		_send(p, {"type": "rejected", "reason": "неверные координаты слияния"})
		return
	var result := game.starting_fusion(game.unit_at(_coord(payload["from"])), game.unit_at(_coord(payload["target"])))
	if not result["ok"]:
		_send(p, {"type": "rejected", "reason": result["reason"]})
		return
	_finish_starting_fusion(token, str(result["reason"]))


func _expire_starting_fusions() -> void:
	var now := Time.get_ticks_msec()
	for token in rooms:
		var room: Dictionary = rooms[token]
		if room.has("starting_fusion_deadline_ms") and int(room["starting_fusion_deadline_ms"]) <= now:
			var game: Game = room["game"]
			game.skip_starting_fusion(game.starting_fusion_player)
			_finish_starting_fusion(token, "Время предстартового слияния истекло. Матч начался.", true)


func _finish_starting_fusion(token: String, reason: String, timed_out: bool = false) -> void:
	rooms[token].erase("starting_fusion_deadline_ms")
	_broadcast(token, {"type": "event", "payload": {"kind": "starting_fusion", "reason": reason, "timed_out": timed_out}})
	_broadcast(token, {"type": "state", "payload": _state(token)})


func _activate(p: Dictionary, token: String, game: Game, payload: Dictionary) -> void:
	var unit := game.unit_at(_coord(payload.get("from")))
	if unit == null or unit.owner != game.current_player:
		_send(p, {"type": "rejected", "reason": "нет вашей фигуры на этой клетке"})
		return
	if not game.activate(unit):
		_send(p, {"type": "rejected", "reason": game.can_activate(unit)["reason"]})
		return
	_broadcast(token, {"type": "state", "payload": _state(token)})


func _move(p: Dictionary, token: String, game: Game, payload: Dictionary) -> void:
	var unit := game.unit_at(_coord(payload.get("from")))
	if unit == null:
		_send(p, {"type": "rejected", "reason": "нет фигуры на этой клетке"})
		return
	var to := _coord(payload.get("to"))
	var boost := _biomass_amount(payload.get("move_boost", 0), 3)
	if boost < 0:
		_send(p, {"type": "rejected", "reason": "неверное усиление движения"})
		return
	var verdict := game.move_with_biomass(unit, to, boost)
	if not verdict["ok"]:
		_send(p, {"type": "rejected", "reason": verdict["reason"]})
		return
	if game.pending_response_unit() != null:
		_start_defense_window(token)
	_broadcast(token, {"type": "state", "payload": _state(token)})


func _castle(p: Dictionary, token: String, game: Game, payload: Dictionary) -> void:
	if not _valid_coord(payload.get("from")) or not _valid_coord(payload.get("target")):
		_send(p, {"type": "rejected", "reason": "неверные координаты рокировки"})
		return
	var unit := game.unit_at(_coord(payload["from"]))
	if unit == null:
		_send(p, {"type": "rejected", "reason": "нет фигуры на этой клетке"})
		return
	var result := game.castle(unit, game.unit_at(_coord(payload["target"])))
	if not result["ok"]:
		_send(p, {"type": "rejected", "reason": result["reason"]})
		return
	result["kind"] = "castle"
	_broadcast(token, {"type": "event", "payload": result})
	_broadcast(token, {"type": "state", "payload": _state(token)})


func _fuse(p: Dictionary, token: String, game: Game, payload: Dictionary) -> void:
	if not _valid_coord(payload.get("from")) or not _valid_coord(payload.get("target")):
		_send(p, {"type": "rejected", "reason": "неверные координаты слияния"})
		return
	var result := game.fuse(game.unit_at(_coord(payload["from"])), game.unit_at(_coord(payload["target"])), true)
	if not result["ok"]:
		_send(p, {"type": "rejected", "reason": result["reason"]})
		return
	result["kind"] = "fusion"
	_broadcast(token, {"type": "event", "payload": result})
	_broadcast(token, {"type": "state", "payload": _state(token)})


func _teleport(p: Dictionary, token: String, game: Game, payload: Dictionary) -> void:
	if not _valid_coord(payload.get("from")) or not _valid_coord(payload.get("target")):
		_send(p, {"type": "rejected", "reason": "неверные координаты телепортации"})
		return
	var result := game.teleport(game.unit_at(_coord(payload["from"])), _coord(payload["target"]), true)
	if not result["ok"]:
		_send(p, {"type": "rejected", "reason": result["reason"]})
		return
	result["kind"] = "teleport"
	_broadcast(token, {"type": "event", "payload": result})
	_broadcast(token, {"type": "state", "payload": _state(token)})


func _resurrect_elemental(p: Dictionary, token: String, game: Game, payload: Dictionary) -> void:
	if not _valid_coord(payload.get("from")) or not _valid_coord(payload.get("target")):
		_send(p, {"type": "rejected", "reason": "неверные координаты возрождения"})
		return
	var element := str(payload.get("element", ""))
	if element.is_empty():
		_send(p, {"type": "rejected", "reason": "выберите элементаля"})
		return
	var archmage := game.unit_at(_coord(payload["from"]))
	var result := game.resurrect_elemental(archmage, _coord(payload["target"]), element, true)
	if not result["ok"]:
		_send(p, {"type": "rejected", "reason": result["reason"]})
		return
	result["kind"] = "resurrect_elemental"
	_broadcast(token, {"type": "event", "payload": result})
	_broadcast(token, {"type": "state", "payload": _state(token)})


func _prepare_surge(p: Dictionary, token: String, game: Game, payload: Dictionary) -> void:
	if not _valid_coord(payload.get("from")):
		_send(p, {"type": "rejected", "reason": "неверные координаты фигуры"})
		return
	var unit := game.unit_at(_coord(payload["from"]))
	if unit == null:
		_send(p, {"type": "rejected", "reason": "нет фигуры на этой клетке"})
		return
	var result := game.prepare_essence_surge(unit)
	if not result["ok"]:
		_send(p, {"type": "rejected", "reason": result["reason"]})
		return
	result["kind"] = "surge"
	_broadcast(token, {"type": "event", "payload": result})
	_broadcast(token, {"type": "state", "payload": _state(token)})


func _attack(p: Dictionary, token: String, game: Game, payload: Dictionary) -> void:
	if not _valid_coord(payload.get("from")) or not _valid_coord(payload.get("target")):
		_send(p, {"type": "rejected", "reason": "неверные координаты атаки"})
		return
	var attacker := game.unit_at(_coord(payload.get("from")))
	var target := _coord(payload.get("target"))
	var defender := game.unit_at(target)
	if attacker == null:
		_send(p, {"type": "rejected", "reason": "нет фигуры на этой клетке"})
		return
	var cocoon_target := game.has_cocoon(target)
	var flag_target := game.has_flag(target)
	var artifact_target := game.board.has_artifact(target)
	var barricade_target := game.board.has_barricade(target)
	if defender == null and not cocoon_target and not flag_target and not artifact_target and not barricade_target:
		_send(p, {"type": "rejected", "reason": "нет цели на этой клетке"})
		return
	var rolled_attack := barricade_target or (defender != null and not (cocoon_target or flag_target or artifact_target))
	var crystal_guess: Variant = payload.get("crystal_guess", "")
	if not Game.accepts_crystal_guess(rolled_attack and attacker.abilities.has("crystal_gamble"), crystal_guess):
		_send(p, {"type": "rejected", "reason": "неверный выбор чётности атаки"})
		return
	# Клик по цели может активировать фигуру. Проверяем цель до расхода активации.
	var activate_on_attack := bool(payload.get("activate", false)) and not attacker.activated
	var damage_boost := _biomass_amount(payload.get("damage_boost", 0), 2)
	var range_boost = payload.get("range_boost", false)
	var surge = payload.get("surge", false)
	if damage_boost < 0 or not range_boost is bool or not surge is bool:
		_send(p, {"type": "rejected", "reason": "неверное усиление атаки"})
		return
	var verdict: Dictionary
	if artifact_target:
		verdict = game.can_attack_artifact(attacker, target, not activate_on_attack)
	elif flag_target:
		verdict = game.can_attack_flag(attacker, target, not activate_on_attack)
	elif cocoon_target:
		verdict = game.can_attack_cocoon(attacker, target, not activate_on_attack)
	elif barricade_target:
		verdict = game.can_attack_barricade(attacker, target, not activate_on_attack)
	else:
		if surge:
			var error := game.attack_surge_error(attacker)
			if not error.is_empty():
				_send(p, {"type": "rejected", "reason": error})
				return
		if not game.can_empower_attack(attacker.owner, damage_boost, range_boost):
			_send(p, {"type": "rejected", "reason": "усиление атаки недоступно"})
			return
		verdict = game.can_attack(attacker, defender, int(range_boost), not activate_on_attack)
	if not verdict["ok"]:
		_send(p, {"type": "rejected", "reason": verdict["reason"]})
		return
	if activate_on_attack and not game.activate(attacker):
		_send(p, {"type": "rejected", "reason": game.can_activate(attacker)["reason"]})
		return
	if artifact_target:
		var outcome := game.attack_artifact(attacker, target)
		outcome["kind"] = "artifact"
		_broadcast(token, {"type": "event", "payload": outcome})
		_broadcast(token, {"type": "state", "payload": _state(token)})
		return
	if flag_target:
		var outcome := game.attack_flag(attacker, target)
		outcome["kind"] = "flag"
		_broadcast(token, {"type": "event", "payload": outcome})
		_broadcast(token, {"type": "state", "payload": _state(token)})
		return
	if cocoon_target:
		var outcome := game.attack_cocoon(attacker, target)
		_broadcast(token, {"type": "event", "payload": {"kind": "cocoon", "reason": outcome["reason"]}})
		_broadcast(token, {"type": "state", "payload": _state(token)})
		return
	if barricade_target:
		var outcome := game.attack_barricade(attacker, target, crystal_guess)
		outcome["kind"] = "barricade"
		_broadcast(token, {"type": "event", "payload": outcome})
		_broadcast(token, {"type": "state", "payload": _state(token)})
		return
	var declaration := game.declare_attack(attacker, defender, damage_boost, range_boost, surge, crystal_guess)
	_apply_attack_declaration(p, token, game, declaration)


func _ice_lance(p: Dictionary, token: String, game: Game, payload: Dictionary) -> void:
	if not _valid_coord(payload.get("from")) or not _valid_coord(payload.get("target")):
		_send(p, {"type": "rejected", "reason": "неверные координаты шипа"})
		return
	var ice := game.unit_at(_coord(payload["from"]))
	var declaration := game.declare_ice_lance(ice, _coord(payload["target"]), true)
	_apply_attack_declaration(p, token, game, declaration)


func _magnetism(p: Dictionary, token: String, game: Game, payload: Dictionary) -> void:
	if not _valid_coord(payload.get("from")) or not _valid_coord(payload.get("ally")) 			or not _valid_coord(payload.get("to")):
		_send(p, {"type": "rejected", "reason": "неверные координаты притяжения"})
		return
	var magnet := game.unit_at(_coord(payload["from"]))
	var ally := game.unit_at(_coord(payload["ally"]))
	var result := game.pull_ally(magnet, ally, _coord(payload["to"]))
	if not result["ok"]:
		_send(p, {"type": "rejected", "reason": result["reason"]})
		return
	if game.pending_response_unit() != null:
		_start_defense_window(token)
	result["kind"] = "magnetism"
	_broadcast(token, {"type": "event", "payload": result})
	_broadcast(token, {"type": "state", "payload": _state(token)})


func _apply_attack_declaration(p: Dictionary, token: String, game: Game, declaration: Dictionary) -> void:
	if not declaration["ok"]:
		_send(p, {"type": "rejected", "reason": declaration["reason"]})
		return
	if declaration["needs_defense"]:
		_start_defense_window(token)
		_broadcast(token, {"type": "state", "payload": _state(token)})
	else:
		_finish_network_attack(token, game)


func _defend_attack(p: Dictionary, token: String, game: Game, payload: Dictionary) -> void:
	var responder := game.pending_response_unit()
	if responder == null:
		_send(p, {"type": "rejected", "reason": "нет атаки, ожидающей ответа"})
		return
	var attack_guess := game.pending_crystal_attack() != null
	if responder.owner != int(p["player"]):
		var reason := "выбор делает владелец атакующего Кристалла" if attack_guess else "ответить может только защитник"
		_send(p, {"type": "rejected", "reason": reason})
		return
	if payload.get("defense_id") != rooms[token].get("defense_id"):
		_send(p, {"type": "rejected", "reason": "ответ устарел"})
		return
	if int(rooms[token]["defense_deadline_ms"]) <= Time.get_ticks_msec():
		_finish_network_attack(token, game, true)
		_send(p, {"type": "rejected", "reason": "время ответа истекло"})
		return
	var crystal_guess: Variant = payload.get("crystal_guess", "")
	if not Game.accepts_crystal_guess(attack_guess or game.can_guess_crystal_defense(), crystal_guess):
		_send(p, {"type": "rejected", "reason": "неверный выбор чётности"})
		return
	if attack_guess:
		_finish_network_attack(token, game, false, "", crystal_guess)
		return
	var defender := game.pending_defender()
	if payload.has("castle_target"):
		if not _valid_coord(payload["castle_target"]):
			_send(p, {"type": "rejected", "reason": "неверная клетка рокировки"})
			return
		var result := game.castle_defense(defender, game.unit_at(_coord(payload["castle_target"])))
		if not result["ok"]:
			_send(p, {"type": "rejected", "reason": result["reason"]})
			return
		_finish_network_attack(token, game, false, result["reason"])
		return
	var legacy_boost = payload.get("boost")
	var boost := _biomass_amount(payload.get("armor_boost", int(legacy_boost) if legacy_boost is bool else -1), 2)
	if boost < 0:
		_send(p, {"type": "rejected", "reason": "нужно выбрать усиление или пропуск"})
		return
	if boost > 0:
		var result := game.defend_with_biomass(defender, boost)
		if not result["ok"]:
			_send(p, {"type": "rejected", "reason": result["reason"]})
			return
	_finish_network_attack(token, game, false, "", crystal_guess)


func _expire_defense_waits() -> void:
	var now := Time.get_ticks_msec()
	for token in rooms:
		var room: Dictionary = rooms[token]
		if room.has("defense_deadline_ms") and int(room["defense_deadline_ms"]) <= now:
			_finish_network_attack(token, room["game"], true)


func _finish_network_attack(token: String, game: Game, timed_out: bool = false, defense_note: String = "",
		crystal_guess: String = "") -> void:
	rooms[token].erase("defense_deadline_ms")
	var blow := game.resolve_attack(crystal_guess)
	if not defense_note.is_empty():
		blow["reason"] = defense_note + ". " + str(blow.get("reason", ""))
	if game.pending_response_unit() != null:
		_start_defense_window(token)
	if not blow.is_empty():
		if timed_out:
			blow["defense_timed_out"] = true
		_broadcast(token, {"type": "event", "payload": blow})
	_broadcast(token, {"type": "state", "payload": _state(token)})


func _start_defense_window(token: String) -> void:
	var room: Dictionary = rooms[token]
	room["defense_id"] = int(room.get("defense_id", 0)) + 1
	room["defense_deadline_ms"] = Time.get_ticks_msec() + DEFENSE_TIMEOUT_MS


func _coord(v) -> Vector2i:
	if v is Array and v.size() >= 2:
		return Vector2i(int(v[0]), int(v[1]))
	return Vector2i(-999999, -999999)


func _valid_coord(value: Variant) -> bool:
	if not value is Array or value.size() != 2:
		return false
	for component in value:
		if not (component is int or component is float):
			return false
		var number := float(component)
		if not is_finite(number) or absf(number) > 2147483647.0 or number != floorf(number):
			return false
	return true


func _biomass_amount(value: Variant, maximum: int) -> int:
	if (value is int or value is float) and value >= 0 and value <= maximum and floorf(float(value)) == value:
		return int(value)
	return -1


func _use_magic_shield(p: Dictionary, token: String, game: Game, payload: Dictionary) -> void:
	if not _valid_coord(payload.get("target")):
		_send(p, {"type": "rejected", "reason": "неверная клетка для щита"})
		return
	var result := game.use_shield(int(p["player"]), game.unit_at(_coord(payload["target"])))
	if not result["ok"]:
		_send(p, {"type": "rejected", "reason": result["reason"]})
		return
	result["kind"] = "magic_shield"
	_broadcast(token, {"type": "event", "payload": result})
	_broadcast(token, {"type": "state", "payload": _state(token)})


func _place_barricade(p: Dictionary, token: String, game: Game, payload: Dictionary) -> void:
	if not _valid_coord(payload.get("target")):
		_send(p, {"type": "rejected", "reason": "неверные координаты баррикады"})
		return
	var result := game.place_barricade(int(p["player"]), _coord(payload["target"]))
	if not result["ok"]:
		_send(p, {"type": "rejected", "reason": result["reason"]})
		return
	_broadcast(token, {"type": "event", "payload": {"kind": "barricade", "reason": result["reason"]}})
	_broadcast(token, {"type": "state", "payload": _state(token)})


func _place_cocoon(p: Dictionary, token: String, game: Game, payload: Dictionary) -> void:
	if not _valid_coord(payload.get("target")):
		_send(p, {"type": "rejected", "reason": "неверные координаты кокона"})
		return
	var result := game.place_cocoon(int(p["player"]), _coord(payload["target"]))
	if not result["ok"]:
		_send(p, {"type": "rejected", "reason": result["reason"]})
		return
	_broadcast(token, {"type": "event", "payload": {"kind": "cocoon", "reason": result["reason"]}})
	_broadcast(token, {"type": "state", "payload": _state(token)})


func _cast_spell(p: Dictionary, token: String, game: Game, payload: Dictionary) -> void:
	if game.winner != 0:
		_send(p, {"type": "rejected", "reason": "партия завершена"})
		return
	if not _valid_coord(payload.get("from")) or not _valid_coord(payload.get("target")):
		_send(p, {"type": "rejected", "reason": "неверные координаты заклинания"})
		return
	var caster := game.unit_at(_coord(payload["from"]))
	if caster == null or caster.owner != int(p["player"]) or not caster.abilities.has("cast_spell"):
		_send(p, {"type": "rejected", "reason": "на исходной клетке нет вашего Некроманта"})
		return

	var target := _coord(payload["target"])
	var spell := str(payload.get("spell", ""))
	var result: Dictionary
	match spell:
		"summon":
			result = game.summon(caster, str(payload.get("unit_id", "")), target)
		"resurrect":
			var fallen: Unit
			var fallen_id := str(payload.get("fallen_id", ""))
			for unit in game.graveyard:
				if unit.owner == caster.owner and str(unit.get_instance_id()) == fallen_id:
					fallen = unit
					break
			result = game.resurrect(caster, fallen, target)
		"slay":
			result = game.slay(caster, game.unit_at(target))
		_:
			_send(p, {"type": "rejected", "reason": "неизвестное заклинание"})
			return
	if not result["ok"]:
		_send(p, {"type": "rejected", "reason": result["reason"]})
		return

	_broadcast(token, {"type": "event", "payload": {"kind": "spell", "spell": spell,
		"player": caster.owner, "target": [target.x, target.y], "reason": result["reason"]}})
	_broadcast(token, {"type": "state", "payload": _state(token)})


## Компактное состояние матча для рассылки клиентам.
func _state(token: String) -> Dictionary:
	var game: Game = rooms[token]["game"]
	var urns := {}
	for player in game.factions:
		if game.factions[player] == "undead":
			urns[str(player)] = game.urn_state(player)
	var units: Array = []
	for u in game.units:
		units.append({"owner": u.owner, "q": u.coord.x, "r": u.coord.y,
			"name": u.name_ru, "wounded": u.wounded, "activated": u.activated, "moved": u.moved,
			"attacked": u.attacked, "acted": u.acted,
			"can_cast_spell": u.abilities.has("cast_spell") and not u.essence_surged,
			"crystal_gamble": u.abilities.has("crystal_gamble"),
			"can_castle": game.factions.get(u.owner) == "people" and not u.castled and not u.turn_finished
				and (u.activated or game.can_activate(u)["ok"]),
			"turn_finished": u.turn_finished,
			"shield": u.shield,
			"fusion_targets": game.fusion_targets(u),
			"teleport_targets": game.teleport_targets(u),
			"ice_lance_targets": game.ice_lance_targets(u),
			"magnetism": game.magnetism_options(u),
			"elemental_resurrection": game.elemental_resurrection(u),
			"surge": game.essence_surge_choice(u),
			"kind": u.kind})
	var barricades: Array[Dictionary] = []
	for coord: Vector2i in game.board.barricade_objects:
		barricades.append({"q": coord.x, "r": coord.y, "owner": game.board.barricade_objects[coord],
			"hp": Board.BARRICADE_HP})
	var cocoons: Array[Dictionary] = []
	for player in game.cocoon:
		var coord: Vector2i = game.cocoon[player]
		cocoons.append({"owner": int(player), "q": coord.x, "r": coord.y})
	var flags: Array = []
	for coord: Vector2i in game.flags:
		flags.append([coord.x, coord.y])
	var nature_energy := {}
	if game.factions.get(game.current_player) == "elves" and game.winner == 0:
		nature_energy = game.can_use_nature_energy(game.current_player)
		nature_energy["remaining"] = game.energy_of(game.current_player)
	var state := {
		"current_player": game.current_player,
		"turn_number": game.turn_number,
		"round_number": game.round_number,
		"is_day": game.is_day,
		"winner": game.winner,
		"factions": game.factions.duplicate(),
		"scores": game.scores.duplicate(),
		"nature_energy": nature_energy,
		"urns": urns,
		"units": units,
		"cocoons": cocoons,
		"barricades": barricades,
		"flags": flags,
		"castle_range": game.castle_range(game.current_player),
		"artifact_effects": game.artifact_effects.duplicate(),
		"biomass": game.biomass.duplicate(),
		"biomass_bonus": game.biomass_artifact_bonus(game.current_player),
		"shield_control": game.shield_control(game.current_player),
	}
	if game.starting_fusion_player != 0:
		state["starting_fusion"] = {"player": game.starting_fusion_player,
			"remaining_ms": maxi(0, int(rooms[token]["starting_fusion_deadline_ms"]) - Time.get_ticks_msec())}
	if game.board.artifact_position != null:
		var center: Vector2i = game.board.artifact_position
		state["artifact"] = [center.x, center.y]
	var current := game.current_player
	if game.factions.get(current) == "people" and game.winner == 0:
		var control := game.can_use_barricade(current)
		control["remaining"] = game.barricades_of(current)
		var placements: Array = []
		for coord in game.barricade_placements(current):
			placements.append([coord.x, coord.y])
		control["targets"] = placements
		state["barricade_control"] = control
	if game.factions.get(current) == "infected" and game.winner == 0:
		var control := game.can_use_cocoon(current)
		var placements: Array = []
		for coord in game.cocoon_placements(current):
			placements.append([coord.x, coord.y])
		control["targets"] = placements
		control["used"] = bool(game.cocoon_used.get(current, false))
		state["cocoon_control"] = control
	var defender := game.pending_defender()
	var responder := game.pending_response_unit()
	if responder != null:
		var choices: Array = []
		for ally in game.castle_defense_targets(defender):
			choices.append([ally.coord.x, ally.coord.y])
		var kind := "explosion" if game.pending_attack.has("blast_damage") else "attack"
		if not choices.is_empty():
			kind = "castle"
		var attack_guess := game.pending_crystal_attack() != null
		state["pending_defense"] = {"id": rooms[token]["defense_id"], "player": responder.owner,
			"kind": kind, "castle_targets": choices,
			"reaction": game.pending_attack.get("reaction", ""),
			"crystal_attack": attack_guess,
			"crystal_guess": attack_guess or game.can_guess_crystal_defense(),
			"biomass_armor_max": game.max_biomass_defense(defender),
			"target": [responder.coord.x, responder.coord.y],
			"remaining_ms": maxi(0, int(rooms[token]["defense_deadline_ms"]) - Time.get_ticks_msec())}
	return state


func _broadcast(token: String, msg: Dictionary) -> void:
	for p in _peers:
		if p["room"] == token:
			_send(p, msg)


func _send(p: Dictionary, msg: Dictionary) -> void:
	if msg["type"] == "state":
		var game: Game = rooms[p["room"]]["game"]
		var seat := int(p["player"])
		if game.factions.get(seat) == "undead":
			var state: Dictionary = msg["payload"].duplicate()
			state["necromancy"] = _necromancy_state(game, seat)
			msg = {"type": "state", "payload": state}
	p["ws"].send_text(JSON.stringify(msg))


func _necromancy_state(game: Game, seat: int) -> Dictionary:
	var summons: Array[Dictionary] = []
	var definitions: Dictionary = game.summon_defs.get(seat, {})
	for id in definitions:
		var definition: Dictionary = definitions[id]
		summons.append({"id": id, "name": definition["name"], "kind": definition["kind"]})
	var fallen: Array[Dictionary] = []
	for unit in game.graveyard:
		if unit.owner == seat and unit.kind != "king":
			fallen.append({"id": str(unit.get_instance_id()), "name": unit.name_ru, "kind": unit.kind})
	var spells := {}
	if game.current_player == seat and game.winner == 0:
		for caster in game.units_of(seat):
			if caster.abilities.has("cast_spell") and game.can_act(caster)["ok"]:
				spells[str(caster.coord)] = _network_spells(game, caster)
	return {"essence": game.essence_of(seat), "summons": summons, "fallen": fallen, "spells": spells}


func _network_spells(game: Game, caster: Unit) -> Array[Dictionary]:
	var spells := game.necromancer_spells(caster)
	for spell in spells:
		if spell.has("unit"):
			spell["fallen_id"] = str(spell["unit"].get_instance_id())
			spell.erase("unit")
		var targets: Array = []
		for coord in spell["targets"]:
			targets.append([coord.x, coord.y])
		spell["targets"] = targets
	return spells


## Непредсказуемый invite token: 16 байт из CSPRNG → 32 hex-символа.
func _new_token() -> String:
	var bytes := _crypto.generate_random_bytes(16)
	var hex := ""
	for b in bytes:
		hex += "0123456789abcdef"[(b >> 4) & 0xF]
		hex += "0123456789abcdef"[b & 0xF]
	return hex

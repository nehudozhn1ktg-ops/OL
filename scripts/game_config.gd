extends RefCounted
class_name GameConfig

const BROWSER_MATCH_KEY := "onelife.active_match.v1"

## Выбор фракций из стартового меню. Значения по умолчанию — демо-партия,
## которую видно и в отладочном снимке (`-- --shot`).

static var factions: Dictionary = {1: "infected", 2: "undead", 3: "people", 4: "elves"}

## Онлайн-режим (NET-001): true — клиент играет по сети, false — локально.
static var online: bool = false
static var server_url: String = "ws://127.0.0.1:8125/"
## Сетевой клиент, созданный в меню и переданный игровой сцене.
static var client: GameClient = null


static func player_count() -> int:
	return factions.size()


static func path_for(player: int) -> String:
	return "res://data/factions/%s.json" % str(factions.get(player, "undead"))


static func id_for(player: int) -> String:
	return str(factions.get(player, "undead"))


static func browser_match() -> Dictionary:
	var storage := _tab_storage()
	if storage == null:
		return {}
	var stored: Variant = storage.getItem(BROWSER_MATCH_KEY)
	if not stored is String:
		return {}
	var saved: Variant = JSON.parse_string(stored)
	if (not saved is Dictionary or not saved.get("url") is String
			or not saved.get("resume_token") is String or saved["resume_token"].is_empty()
			or int(saved.get("guest_id", 0)) <= 0 or int(saved.get("seat", 0)) <= 0):
		return {}
	return saved


static func remember_browser_match() -> void:
	var storage := _tab_storage()
	if storage == null or client == null or client.resume_token.is_empty():
		return
	storage.setItem(BROWSER_MATCH_KEY, JSON.stringify({
		"url": server_url,
		"resume_token": client.resume_token,
		"guest_id": client.guest_id,
		"seat": client.seat,
	}))


static func forget_browser_match() -> void:
	var storage := _tab_storage()
	if storage != null:
		storage.removeItem(BROWSER_MATCH_KEY)


static func _tab_storage() -> JavaScriptObject:
	if OS.has_feature("web"):
		return JavaScriptBridge.get_interface("sessionStorage")
	return null

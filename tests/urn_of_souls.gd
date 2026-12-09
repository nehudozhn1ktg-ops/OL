extends SceneTree

## Урна душ нежити (патч 7): до конца хода эссенция — максимум, в конце хода
## возвращается к значению начала хода. Одноразовая.
## Запуск: godot --headless --path . --script res://tests/urn_of_souls.gd

var failures: int = 0
var checks: int = 0


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_urn()
	await _test_urn_button()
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


func _make_game() -> Game:
	var board := Board.new()
	board.build_disk(3)
	var game := Game.new()
	game.setup(board, Dice.new(7))
	return game


func _test_urn() -> void:
	print("Урна душ: эссенция на максимум до конца хода")
	var game := _make_game()
	game.factions[1] = "undead"
	game.start_essence(1)
	game.add_essence(1, 1)
	game.begin_turn()
	_check("эссенция 2 на старте", game.essence_of(1) == 2, "=%d" % game.essence_of(1))
	game.spend_essence(1, 1)
	_check("эссенция потрачена до использования урны", game.essence_of(1) == 1)

	var v := game.use_urn_of_souls(1)
	_check("урна применена", v["ok"])
	_check("эссенция стала максимумом (4)", game.essence_of(1) == 4)

	game.spend_essence(1, 3)
	_check("эссенция потрачена до 1", game.essence_of(1) == 1)

	game.end_turn()
	game.end_turn()  # снова ход игрока 1
	_check("эссенция вернулась к значению начала хода (2)", game.essence_of(1) == 2, "=%d" % game.essence_of(1))

	var again := game.use_urn_of_souls(1)
	_check("повторно нельзя (одноразовая)", again["ok"] == false)

	game = _make_game()
	game.factions = {1: "people", 2: "undead"}
	game.start_essence(2)
	_check("чужая фракция не пользуется урной", not game.use_urn_of_souls(1)["ok"])
	_check("нежить не пользуется урной вне своего хода", not game.use_urn_of_souls(2)["ok"])
	game.end_turn()
	_check("отклонённые действия не потратили урну", game.use_urn_of_souls(2)["ok"])


func _test_urn_button() -> void:
	var scene := preload("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	var grid: HexGrid = scene.get_node("HexGrid")
	var hud: Hud = scene.get_node("UI/Hud")
	var menu := hud._extra_menu
	var urn := menu.get_item_index(Hud.ExtraAction.URN)
	await process_frame
	_check("пункт урны выключен в ход заражённых", menu.is_item_disabled(urn))
	grid.end_turn()
	await process_frame
	await process_frame
	hud._btn_extra.pressed.emit()
	_check("в ход нежити пункт урны доступен в открытом меню", menu.visible and not menu.is_item_disabled(urn))
	menu.id_pressed.emit(Hud.ExtraAction.URN)
	await process_frame
	await process_frame
	_check("нажатие пополняет эссенцию и отключает кнопку",
		grid.game.essence_of(2) == 4 and menu.is_item_disabled(urn) and hud._btn_extra.disabled)
	scene.queue_free()

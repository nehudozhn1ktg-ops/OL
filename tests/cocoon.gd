extends SceneTree

## Кокон возрождения заражённых (патч 7): ставится рядом со своей фигурой, при
## первой гибели на его месте появляется здоровая копия. Противник получает очко.
## Уничтожается атакой любой силы.
## Запуск: godot --headless --path . --script res://tests/cocoon.gd

var failures: int = 0
var checks: int = 0


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_cocoon()
	_test_destroyed_cocoon()
	_test_movement()
	_test_local_board()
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


func _test_cocoon() -> void:
	print("Кокон возрождения")
	var game := _make_game()
	game.factions[1] = "infected"
	game.factions[2] = "undead"
	var unit := game.add_unit(1, Vector2i(0, 0)).configure("pawn", 2, 0, 0)
	var attacker := game.add_unit(2, Vector2i(0, 1)).configure("pawn", 2, 0, 0)

	game.board.set_terrain(Vector2i(0, -1), Board.TERRAIN_WATER)
	_check("на воду нельзя", game.place_cocoon(1, Vector2i(0, -1))["ok"] == false)
	_check("вдали нельзя", game.place_cocoon(1, Vector2i(3, 0))["ok"] == false)
	game.current_player = 2
	_check("Заражённые ставят кокон только в свой ход", not game.place_cocoon(1, Vector2i(1, 0))["ok"])
	_check("другая фракция не может поставить кокон", not game.place_cocoon(2, Vector2i(-1, 1))["ok"])
	game.current_player = 1

	var cocoon_cell := Vector2i(1, 0)
	_check("кокон поставлен", game.place_cocoon(1, cocoon_cell)["ok"])
	_check("кокон на клетке", game.cocoon_of(1) == cocoon_cell)
	_check("второй кокон нельзя", game.place_cocoon(1, Vector2i(1, 1))["ok"] == false)

	unit.wounded = true
	game.current_player = 2
	game.activate(attacker)
	game.dice.force([4, 1])
	var blow := game.attack(attacker, unit)
	var replica := game.unit_at(cocoon_cell)
	_check("оригинал уничтожен и добавлен в кладбище",
		blow.get("killed", false) and game.graveyard.has(unit) and not game.units.has(unit))
	_check("на месте кокона новая здоровая копия",
		blow.get("reborn", false) and replica != null and replica != unit and not replica.wounded)
	_check("кокон израсходован", game.cocoon_of(1) == Vector2i(-999999, -999999))
	_check("противник получил очко и обычную эссенцию за гибель",
		game.scores[2] == 1 and game.essence_of(2) == Game.ESSENCE_PER_KILL)
	game.end_turn()
	_check("после возрождения нельзя поставить второй кокон",
		not game.place_cocoon(1, Vector2i(2, 0))["ok"])


func _test_destroyed_cocoon() -> void:
	var game := _make_game()
	game.factions = {1: "infected", 2: "people"}
	game.add_unit(1, Vector2i.ZERO)
	var attacker := game.add_unit(2, Vector2i(0, 1))
	var cell := Vector2i(1, 0)
	_check("поставлен один кокон", game.place_cocoon(1, cell)["ok"])
	game.end_turn()
	game.activate(attacker)
	_check("противник разрушил кокон", game.attack_cocoon(attacker, cell)["destroyed"])
	game.end_turn()
	_check("после разрушения клетка снова доступна для хода", game.can_move(game.units[0], cell)["ok"])
	_check("разрушенную фишку нельзя поставить снова", not game.place_cocoon(1, cell)["ok"])
	game.setup(game.board, Dice.new(7))
	game.factions[1] = "infected"
	game.add_unit(1, Vector2i.ZERO)
	_check("в новой партии доступен новый кокон", game.place_cocoon(1, cell)["ok"])


func _test_movement() -> void:
	var game := _make_game()
	game.factions[1] = "infected"
	var unit := game.add_unit(1, Vector2i.ZERO).configure("pawn", 2, 0, 0)
	var cell := Vector2i(1, 0)
	game.board.barricade_objects[cell] = 2
	_check("кокон нельзя поставить поверх баррикады", not game.place_cocoon(1, cell)["ok"])
	game.board.remove_barricade(cell)
	_check("отказ не потратил фишку", game.place_cocoon(1, cell)["ok"])
	_check("нельзя встать на кокон", not game.move_unit(unit, cell))
	_check("нельзя пройти через кокон за два шага", not game.can_move(unit, Vector2i(2, 0))["ok"])
	_check("можно обойти кокон за три шага", game.can_move(unit, Vector2i(2, 0), 1)["ok"])


func _test_local_board() -> void:
	var scene := preload("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	var grid: HexGrid = scene.get_node("HexGrid")
	var hud: Hud = scene.get_node("UI/Hud")
	var game := _make_game()
	game.factions[1] = "infected"
	game.add_unit(1, Vector2i.ZERO)
	var enemy := game.add_unit(2, Vector2i(0, 1))
	grid.game = game
	grid.board = game.board
	hud._btn_extra.pressed.emit()
	var menu := hud._extra_menu
	var choice := menu.get_item_index(Hud.ExtraAction.COCOON)
	var available := menu.visible and choice >= 0 and not menu.is_item_disabled(choice)
	_check("в меню дополнительных действий доступен кокон", available)
	if available:
		var cell := Vector2i(1, 0)
		menu.id_pressed.emit(Hud.ExtraAction.COCOON)
		_check("поле подсветило клетку постановки", grid.legal_cells.has(cell))
		grid._click(cell)
		_check("клик выставил кокон", game.cocoon_of(1) == cell)
		hud._on_tile_hovered_changed(cell, true)
		_check("подсказка называет выставленную фишку", hud._lbl_tooltip.text.begins_with("Кокон Заражённых"))
		grid.end_turn()
		grid.select_unit(enemy)
		grid.choose_action("attack")
		grid._click(cell)
		_check("атака по кокону удалила фишку", game.cocoon.is_empty() and enemy.attacked)
	scene.queue_free()

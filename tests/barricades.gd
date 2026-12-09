extends SceneTree

## Баррикады людей (патч 7): ставятся рядом со своей фигурой, непроходимы,
## уничтожаются атакой любой силы. На воду и занятые клетки — нельзя.
## Запуск: godot --headless --path . --script res://tests/barricades.gd

var failures: int = 0
var checks: int = 0


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_barricades()
	_test_damage_and_actions()
	_test_button()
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


func _test_barricades() -> void:
	print("Баррикады")
	var game := _make_game()
	game.factions[1] = "people"
	game.start_barricades(1)
	_check("стартовые 4 баррикады", game.barricades_of(1) == 4)

	var unit := game.add_unit(1, Vector2i(0, 0)).configure("pawn", 2, 0, 0)
	var cell := Vector2i(0, 1)
	game.board.set_terrain(cell, Board.TERRAIN_FOREST)
	game.pending_attack = {"attacker": unit}
	_check("нельзя поставить баррикаду во время ответа на атаку", not game.place_barricade(1, cell)["ok"])
	game.pending_attack.clear()
	var v := game.place_barricade(1, cell)
	_check("баррикада поставлена", v["ok"])
	_check("осталось 3", game.barricades_of(1) == 3)
	_check("лес остаётся под баррикадой", game.board.terrain_at(cell) == Board.TERRAIN_FOREST)
	_check("баррикада непроходима", not game.board.is_passable(cell))
	_check("в баррикаду нельзя толкнуть", not game.board.can_push_into(cell))
	_check("повторная постановка не расходует фишку",
		not game.place_barricade(1, cell)["ok"] and game.barricades_of(1) == 3)

	game.board.set_terrain(Vector2i(1, 0), Board.TERRAIN_WATER)
	_check("на воду нельзя", game.place_barricade(1, Vector2i(1, 0))["ok"] == false)
	_check("на занятую фигурой нельзя", game.place_barricade(1, unit.coord)["ok"] == false)
	_check("вдали от своих фигур нельзя", game.place_barricade(1, Vector2i(3, 0))["ok"] == false)

	var attacker := game.add_unit(1, Vector2i(1, 1)).configure("pawn", 2, 0, 0)
	game.activate(attacker)
	var av := game.attack_barricade(attacker, cell)
	_check("баррикада разрушена атакой", av["destroyed"])
	_check("после разрушения лес сохраняется", game.board.terrain_at(cell) == Board.TERRAIN_FOREST and game.board.is_passable(cell))
	_check("после разрушения клетка доступна для толчка", game.board.can_push_into(cell))
	_check("разрушение не возвращает фишку", game.barricades_of(1) == 3)
	game.end_turn()
	var before := game.barricades_of(1)
	_check("чужой ход не тратит баррикаду", not game.place_barricade(1, cell)["ok"] and game.barricades_of(1) == before)
	game.end_turn()
	for coord in [Vector2i(-1, 0), Vector2i(0, -1), Vector2i(-1, 1)]:
		_check("можно потратить одну из оставшихся фишек", game.place_barricade(1, coord)["ok"])
	_check("пятую баррикаду поставить нельзя", game.barricades_of(1) == 0 and not game.place_barricade(1, cell)["ok"])


func _test_damage_and_actions() -> void:
	var game := _make_game()
	game.factions[1] = "people"
	game.start_barricades(1)
	game.add_unit(1, Vector2i.ZERO)
	var cell := Vector2i(1, 0)
	var next_cell := Vector2i(-1, 1)
	game.place_barricade(1, cell)
	game.place_barricade(1, next_cell)
	game.end_turn()
	var first := game.add_unit(2, Vector2i(0, 1)).configure("pawn", 2, -1, 0)
	var second := game.add_unit(2, Vector2i(-1, 0)).configure("pawn", 2, 0, 0)
	var third := game.add_unit(2, Vector2i(3, 0))
	_check("баррикада вне дальности обычной пешки", not game.can_attack_barricade(third, cell, false)["ok"])
	third.range = 2
	_check("дальнобойная фигура достаёт баррикаду", game.can_attack_barricade(third, cell, false)["ok"])
	game.activate(first)
	game.pending_attack = {"attacker": first}
	_check("нельзя атаковать баррикаду во время ответа на другую атаку",
		not game.attack_barricade(first, cell)["destroyed"] and not first.attacked)
	game.pending_attack.clear()
	game.dice.force([1, 1], ["white"])
	var first_hit := game.attack_barricade(first, cell)
	_check("минимум 1 урона разрушает баррикаду и тратит атаку",
		first_hit["destroyed"] and first_hit["damage"] == 1 and first.attacked)
	_check("одна фигура не может повторить атаку", not game.can_attack_barricade(first, next_cell)["ok"])
	game.activate(second)
	var hit := game.attack_barricade(second, next_cell)
	_check("одна единица урона уничтожает фишку", hit["destroyed"] and second.attacked)
	_check("для баррикады не бросают защиту или монету",
		game.dice.forced_rolls.is_empty() and game.dice.forced_coins.size() == 1)
	_check("атаки по баррикаде заняли обе базовые активации", not game.activate(third))


func _test_button() -> void:
	var scene := preload("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	var grid: HexGrid = scene.get_node("HexGrid")
	var hud: Hud = scene.get_node("UI/Hud")
	var game := _make_game()
	game.factions[1] = "people"
	game.start_barricades(1)
	game.add_unit(1, Vector2i.ZERO)
	var enemy := game.add_unit(2, Vector2i(0, 1))
	grid.game = game
	grid.board = game.board
	hud._btn_extra.pressed.emit()
	var menu := hud._extra_menu
	var choice := menu.get_item_index(Hud.ExtraAction.BARRICADE)
	var available := menu.visible and choice >= 0 and not menu.is_item_disabled(choice)
	_check("в меню дополнительных действий доступна баррикада", available)
	if available:
		var cell := Vector2i(1, 0)
		menu.id_pressed.emit(Hud.ExtraAction.BARRICADE)
		_check("поле подсветило подходящую клетку", grid.legal_cells.has(cell))
		grid._click(cell)
		_check("клик выставил баррикаду поверх травы",
			game.board.terrain_at(cell) == Board.TERRAIN_GRASS and not game.board.is_passable(cell))
		_check("баррикада блокирует ход", not game.can_move(game.units[0], cell)["ok"])
		grid.end_turn()
		grid.select_unit(enemy)
		grid.choose_action("attack")
		grid._click(cell)
		_check("атака убрала баррикаду", game.board.is_passable(cell) and enemy.attacked)
	scene.queue_free()

extends SceneTree

## Рокировка людей (патч 7): активная — активированная фигура меняется местами
## с соседней своей (раз за ход); защитная — до броска атака перенаправляется.
## Запуск: godot --headless --path . --script res://tests/castle.gd

var failures: int = 0
var checks: int = 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_active_castle()
	_test_defensive_castle()
	_test_active_castle_order()
	_test_switching_units()
	_test_lost_activation()
	_test_artifact_castling_range()
	_test_local_scene()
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


func _test_active_castle() -> void:
	print("Активная рокировка")
	var game := _make_game()
	game.factions[1] = "people"
	var u1 := game.add_unit(1, Vector2i(0, 0)).configure("pawn", 2, 0, 0)
	var u2 := game.add_unit(1, Vector2i(1, 0)).configure("pawn", 2, 0, 0)
	var far := game.add_unit(1, Vector2i(3, 0)).configure("pawn", 2, 0, 0)

	_check("корректная рокировка может начать активацию", game.can_castle(u1, u2)["ok"])
	_check("рокировка выполнена", game.castle(u1, u2)["ok"])
	_check("координаты поменялись", u1.coord == Vector2i(1, 0) and u2.coord == Vector2i(0, 0))
	_check("повторно в этот ход нельзя", game.can_castle(u1, u2)["ok"] == false)

	game.activate(far)
	_check("с дальней своей нельзя", game.can_castle(far, u1)["ok"] == false)

	var game2 := _make_game()
	game2.factions[1] = "undead"
	var a := game2.add_unit(1, Vector2i(0, 0))
	var b := game2.add_unit(1, Vector2i(1, 0))
	game2.activate(a)
	_check("не-людям рокировка недоступна", game2.can_castle(a, b)["ok"] == false)


func _test_defensive_castle() -> void:
	print("Защитная рокировка")
	var game := _make_game()
	game.factions[1] = "people"
	game.factions[2] = "undead"
	var defender := game.add_unit(1, Vector2i(0, 0)).configure("pawn", 2, 0, 0)
	var ally := game.add_unit(1, Vector2i(1, 0)).configure("pawn", 2, 0, 0)
	var attacker := game.add_unit(2, Vector2i(0, 1)).configure("pawn", 2, 0, 0)

	game.current_player = 2
	game.activate(attacker)
	game.declare_attack(attacker, defender)
	_check("защитная рокировка доступна", game.can_castle_defense(defender))

	var v := game.castle_defense(defender, ally)
	_check("защитная рокировка выполнена", v["ok"])
	_check("атака перенаправлена на союзника", game.pending_defender() == ally)

	var blow := game.resolve_attack()
	_check("бросок прошёл по перенаправленной цели", blow.has("damage"))


func _test_local_scene() -> void:
	var scene := preload("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	var grid: HexGrid = scene.get_node("HexGrid")
	var game := _make_game()
	grid.game = game
	grid.board = game.board
	grid.faction_ids = {1: "people", 2: "undead"}
	game.factions = grid.faction_ids
	var first := game.add_unit(1, Vector2i(0, 0)).configure("pawn", 2, 0, 0)
	var ally := game.add_unit(1, Vector2i(1, 0)).configure("pawn", 2, 0, 0)
	var attacker := game.add_unit(2, Vector2i(0, 1)).configure("pawn", 2, 8, 0)
	grid._click(first.coord)
	var button := scene.find_child("Castle", true, false) as Button
	_check("в локальной партии есть кнопка рокировки", button != null and button.is_visible_in_tree())
	if button != null:
		button.pressed.emit()
		grid._click(ally.coord)
	_check("рокировка на локальном поле меняет фигуры местами", first.coord == Vector2i(1, 0))

	game.current_player = 2
	game.begin_turn()
	game.dice.force([4, 1], ["white"])
	grid._click(attacker.coord)
	grid.choose_action("attack")
	var defender := game.unit_at(Vector2i.ZERO)
	grid._click(defender.coord)
	_check("локальная атака ждёт выбора соседнего союзника", grid.pending_defense)
	var replacement := game.unit_at(Vector2i(1, 0))
	grid._click(replacement.coord)
	_check("локальная защитная рокировка перенаправила атаку",
		not grid.pending_defense and replacement.wounded and not defender.wounded)
	scene.free()


func _test_active_castle_order() -> void:
	for timing in ["до", "между", "после"]:
		var game := _make_game()
		game.factions[1] = "people"
		var first := game.add_unit(1, Vector2i.ZERO).configure("pawn", 2, 0, 0)
		var ally := game.add_unit(1, Vector2i(1, 0))
		var enemy := game.add_unit(2, Vector2i(1, -1))
		var destination := Vector2i(0, 1)
		if timing != "до":
			game.activate(first)
			game.dice.force([1, 4])
			game.attack(first, enemy)
		if timing == "после":
			game.move_unit(first, destination)
		var previous := first.coord
		var ally_cell := ally.coord
		_check("рокировка %s основных действий разрешена и активирует фигуру" % timing,
			game.castle(first, ally)["ok"] and first.activated and first.coord == ally_cell and ally.coord == previous)
		if timing == "до":
			game.dice.force([1, 4])
			game.attack(first, enemy)
		if timing != "после":
			game.move_unit(first, destination)
		_check("после рокировки %s доступны оба основных действия в одном окне" % timing,
			first.attacked and first.moved and game.activated_count(1) == 1 and not ally.activated)


func _test_switching_units() -> void:
	var game := _make_game()
	game.factions[1] = "people"
	var first := game.add_unit(1, Vector2i.ZERO).configure("pawn", 2, 0, 0)
	var second := game.add_unit(1, Vector2i(1, 0)).configure("pawn", 2, 0, 0)
	var third := game.add_unit(1, Vector2i(-1, 0)).configure("pawn", 2, 0, 0)
	var enemy := game.add_unit(2, Vector2i(1, -1))
	game.castle(first, second)
	_check("рокировка заняла одну активацию и оставила атаку фигуре",
		game.activated_count(1) == 1 and game.can_attack(first, enemy)["ok"])
	_check("неудачный ход другой фигурой сохраняет окно первой",
		not game.move_unit(second, first.coord) and game.can_attack(first, enemy)["ok"])
	_check("вторая фигура может начать с обычного движения", game.move_unit(second, Vector2i(0, -1)))
	_check("движение второй закрывает атаку и движение первой",
		not game.can_attack(first, enemy)["ok"] and not game.can_move(first, Vector2i(0, 1))["ok"])
	game.activate(second)
	game.dice.force([1, 4])
	game.attack(second, enemy)
	_check("осталась одна атака второй фигуры, третья не активируется",
		second.attacked and not first.attacked and not game.activate(third))
	game.begin_turn()
	_check("новый ход снова позволяет активировать первую", game.activate(first))


func _test_lost_activation() -> void:
	var game := _make_game()
	var first := game.add_unit(1, Vector2i.ZERO).configure("pawn", 2, 0, 0)
	var second := game.add_unit(1, Vector2i(-1, 0))
	var third := game.add_unit(1, Vector2i(-2, 0))
	var fort := Vector2i(2, 0)
	game.board.set_terrain(fort, Board.TERRAIN_FORT)
	game.add_unit(2, fort).configure("pawn", 2, 8, 0)
	game.activate(first)
	game.dice.force([4, 1], ["black"])
	game.move_unit(first, Vector2i(1, 0))
	_check("гибель от реакции укрепления не возвращает активацию",
		not game.units.has(first) and game.activate(second) and not game.activate(third))


func _test_artifact_castling_range() -> void:
	var game := _make_game()
	game.factions[1] = "people"
	game.factions[2] = "undead"
	game.round_number = 2
	game.is_day = false
	var artifact := Vector2i(1, 0)
	game.board.artifact_position = artifact
	var king := game.add_unit(1, Vector2i.ZERO).configure("king", 2, 0, 0)
	var initiator := game.add_unit(1, Vector2i(-2, 0))
	var ally := game.add_unit(1, Vector2i(0, -2))
	var enemy := game.add_unit(2, Vector2i(1, -2))
	_check("до захвата активная рокировка на две клетки недоступна", not game.can_castle(initiator, ally)["ok"])
	game.activate(king)
	game.dice.force([3])
	_check("король захватил Артефакт первой активацией", game.attack_artifact(king, artifact)["destroyed"])
	var start := initiator.coord
	var destination := ally.coord
	_check("вторая фигура сразу рокируется на две клетки в том же ходу",
		game.castle(initiator, ally)["ok"] and initiator.coord == destination and ally.coord == start
		and game.activated_count(1) == 2)
	_check("усиление урона получает только инициатор активной рокировки",
		game.attack_bonus(initiator) == initiator.damage + 1 and game.attack_bonus(ally) == ally.damage)
	game.dice.force([2, 4])
	var attack := game.attack(initiator, enemy)
	_check("атака после рокировки получает дополнительный урон",
		int(attack["damage"]) == 2 + initiator.damage + 1)
	game.end_turn()
	_check("после передачи хода усиление урона снимается", game.attack_bonus(initiator) == initiator.damage)
	game.activate(enemy)
	game.declare_attack(enemy, initiator)
	_check("после захвата защитная рокировка тоже доступна на две клетки",
		game.castle_defense_targets(initiator).has(ally))
	game.castle_defense(initiator, ally)
	game.dice.force([2, 1], ["white"])
	var redirected := game.resolve_attack()
	_check("броню получает только фигура, принявшая удар после рокировки",
		int(redirected["defense"]) == 1 + ally.armor + 1 and not redirected["hit"]
		and initiator.armor_boost == 0 and ally.armor_boost == 0)

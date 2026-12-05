extends SceneTree

## Магический щит (+2 к броне для следующей защиты) и телепортация Лавы.
## Запуск: godot --headless --path . --script res://tests/elemental_actions.gd

var failures: int = 0
var checks: int = 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_shield()
	_test_teleport()
	_test_shield_from_scene()
	_test_teleport_from_scene()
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


func _test_shield() -> void:
	print("Магический щит")
	var game := _make_game()
	game.factions[1] = "elemental"
	game.start_shield(1)
	_check("щитов 3 на старте", game.shield_of(1) == 3)

	var unit := game.add_unit(1, Vector2i(0, 0)).configure("pawn", 2, 0, 3)
	unit.elemental = true
	var attacker := game.add_unit(2, Vector2i(0, 1)).configure("pawn", 2, 0, 0)
	attacker.elemental = true
	var archmage := game.add_unit(1, Vector2i(-1, 0)).configure("king", 2, 0, 0)
	var fusion := game.add_unit(1, Vector2i(1, 0)).configure("pawn", 2, 0, 0)
	fusion.fusion = true
	_check("Архимаг и чужой элементаль не расходуют щит",
		not game.use_shield(1, archmage)["ok"] and not game.use_shield(1, attacker)["ok"]
		and game.shield_of(1) == 3)
	_check("щит поднят", game.use_shield(1, unit)["ok"])
	_check("щитов осталось 2", game.shield_of(1) == 2)
	_check("повторно на ту же фигуру нельзя", game.use_shield(1, unit)["ok"] == false)
	_check("на другую фигуру в том же ходу щит не ставится", not game.use_shield(1, fusion)["ok"])
	game.end_turn()
	_check("щит переживает смену хода", unit.shield)
	_check("в чужой ход щит недоступен", not game.use_shield(1, fusion)["ok"])

	game.current_player = 2
	game.activate(attacker)
	game.dice.force([4, 1])
	var blow := game.attack(attacker, unit)
	_check("защита со щитом 6 (1+3+2)", blow["defense"] == 6, "def=%d" % blow["defense"])
	_check("атака отбита", blow["hit"] == false)
	_check("щит сброшен после защиты", unit.shield == false)
	_check("после защиты фишка не возвращается", game.shield_of(1) == 2)
	game.end_turn()
	_check("в следующий свой ход можно поднять щит на слиянии",
		game.use_shield(1, fusion)["ok"] and fusion.shield and game.shield_of(1) == 1)
	game.end_turn()
	game.end_turn()
	_check("третья фишка расходуется без пополнения", game.use_shield(1, unit)["ok"] and game.shield_of(1) == 0)
	game.end_turn()
	game.end_turn()
	var spare := game.add_unit(1, Vector2i(-1, 1))
	spare.elemental = true
	_check("после трёх фишек щит недоступен в новом ходу",
		game.shield_of(1) == 0 and not game.use_shield(1, spare)["ok"])


func _test_shield_from_scene() -> void:
	var scene := preload("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	var grid: HexGrid = scene.get_node("HexGrid")
	var hud: Hud = scene.get_node("UI/Hud")
	grid.game = _make_game()
	grid.board = grid.game.board
	grid.game.factions[1] = "elemental"
	grid.game.start_shield(1)
	var unit := grid.game.add_unit(1, Vector2i.ZERO)
	unit.elemental = true
	var archmage := grid.game.add_unit(1, Vector2i(0, 1)).configure("king", 2, 0, 0)
	hud._refresh_magic_shield()
	var button := scene.find_child("MagicShield", true, false) as Button
	_check("в локальной сцене кнопка показывает три фишки",
		button != null and button.is_visible_in_tree() and button.text.ends_with("3"))
	if button != null:
		button.pressed.emit()
		_check("подсвечен элементаль, Архимаг не подсвечен",
			grid.legal_cells.has(unit.coord) and not grid.legal_cells.has(archmage.coord))
		grid._click(unit.coord)
		_check("клик поднимает щит без активации фигуры",
			unit.shield and not unit.activated and grid.game.shield_of(1) == 2)
	scene.free()


func _test_teleport() -> void:
	print("Телепортация Лавы")
	var game := _make_game()
	game.factions[1] = "elemental"
	var lava := game.add_unit(1, Vector2i(0, 0)).configure("cmd", 3, 2, 2)
	lava.with_ability("lava_teleport")
	_check("без активации нельзя", game.can_teleport(lava, Vector2i(2, 0))["ok"] == false)
	game.activate(lava)
	var enemy := game.add_unit(2, Vector2i(3, 0))
	var barrier := Vector2i(1, 0)
	game.board.set_terrain(barrier, Board.TERRAIN_BARRICADE)
	_check("телепортация на баррикаду недоступна", not game.can_teleport(lava, barrier)["ok"])
	_check("телепортация выполнена", game.teleport(lava, Vector2i(2, 0))["ok"])
	_check("фигура переместилась", lava.coord == Vector2i(2, 0))
	_check("после телепортации ещё можно идти",
		not lava.moved and game.move_unit(lava, Vector2i(2, 1)))
	_check("телепортация расходует действие", lava.acted and not game.can_attack(lava, enemy)["ok"])
	_check("повторно нельзя", not game.can_teleport(lava, Vector2i(2, 0))["ok"])

	var second_game := _make_game()
	var attacking := second_game.add_unit(1, Vector2i.ZERO).configure("cmd", 3, 2, 2)
	attacking.with_ability("lava_teleport")
	var defender := second_game.add_unit(2, Vector2i(1, 0))
	second_game.activate(attacking)
	second_game.attack(attacking, defender)
	_check("после атаки телепортация недоступна",
		not second_game.can_teleport(attacking, Vector2i(2, 0))["ok"])

	var walker_game := _make_game()
	var walker := walker_game.add_unit(1, Vector2i.ZERO).with_ability("lava_teleport")
	_check("обычное движение можно сделать до телепортации",
		walker_game.move_unit(walker, Vector2i(0, 1))
		and walker_game.teleport(walker, Vector2i(0, 2), true)["ok"] and walker.acted)

func _test_teleport_from_scene() -> void:
	var scene := preload("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	var grid: HexGrid = scene.get_node("HexGrid")
	grid.game = _make_game()
	grid.board = grid.game.board
	var lava := grid.game.add_unit(1, Vector2i.ZERO).with_ability("lava_teleport")
	grid.select_unit(lava)
	var button := scene.find_child("LavaTeleport", true, false) as Button
	_check("в локальной сцене доступна кнопка Лавы", button != null and button.is_visible_in_tree())
	if button != null:
		button.pressed.emit()
		var cell := Vector2i(0, 2)
		_check("подсвечена допустимая цель", grid.legal_cells.has(cell))
		grid._click(cell)
		_check("клик активирует Лаву и переносит на выбранную клетку",
			lava.coord == cell and lava.activated and lava.acted and not lava.moved)
	scene.free()

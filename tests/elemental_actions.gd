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
	_check("телепортация выполнена", game.teleport(lava, Vector2i(2, 0))["ok"])
	_check("фигура переместилась", lava.coord == Vector2i(2, 0))
	_check("фигура помечена двинутой", lava.moved)
	_check("повторно нельзя", game.can_teleport(lava, Vector2i(3, 0))["ok"] == false)

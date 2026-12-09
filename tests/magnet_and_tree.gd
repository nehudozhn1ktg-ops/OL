extends SceneTree

## Дерево (трава = лес) и Магнетизм (притянуть союзника после движения).
## Запуск: godot --headless --path . --script res://tests/magnet_and_tree.gd

var failures: int = 0
var checks: int = 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_tree_bark()
	_test_magnet_pull()
	_test_magnet_window_closed()
	_test_magnet_with_attack()
	_test_magnet_fort()
	_test_magnet_from_scene()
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


func _test_tree_bark() -> void:
	print("Дерево: трава считается лесом")
	var game := _make_game()
	var derevo := game.add_unit(1, Vector2i(0, 0)).configure("cmd", 3, 2, 2)
	derevo.with_ability("tree_bark").with_ability("earth_armor_bonus")
	# на траве: дерево даёт лесной бонус (+1 защита)
	_check("на траве +1 (лес через tree_bark)", game.terrain_defense_bonus(derevo) == 1,
		"=%d" % game.terrain_defense_bonus(derevo))
	# поставим настоящий лес и проверим
	game.board.set_terrain(Vector2i(1, 0), Board.TERRAIN_FOREST)
	derevo.coord = Vector2i(1, 0)
	_check("в настоящем лесу тоже +1", game.terrain_defense_bonus(derevo) == 1)


func _test_magnet_pull() -> void:
	print("Магнетизм: притянуть союзника после движения")
	var game := _make_game()
	var magnet := game.add_unit(1, Vector2i(0, 0)).configure("cmd", 3, 2, 2)
	magnet.with_ability("magnet_pull")
	var ally := game.add_unit(1, Vector2i(2, 0)).configure("pawn", 2, 0, 0)

	var pull_to := Vector2i(2, -1)
	_check("притяжение закрыто до движения", not game.can_pull_ally(magnet, ally, pull_to)["ok"])
	game.move_unit(magnet, Vector2i(1, 0))
	_check("магнетизм доступен после движения", game.can_pull_ally(magnet, ally, pull_to)["ok"],
		game.can_pull_ally(magnet, ally, pull_to)["reason"])
	var v := game.pull_ally(magnet, ally, pull_to)
	_check("союзник притянут", v["ok"])
	_check("союзник переместился", ally.coord == pull_to)
	_check("притяжение не расходует активацию или движение союзника",
		not magnet.activated and not ally.activated and not ally.moved and game.activated_count(1) == 0)
	_check("повторное притяжение за то же движение запрещено",
		not game.pull_ally(magnet, ally, Vector2i(1, 1))["ok"])
	_check("союзник может сделать обычное передвижение", game.move_unit(ally, Vector2i(2, -2)))
	_check("действие другой фигурой завершает окно Магнетизма", magnet.turn_finished)


func _test_magnet_window_closed() -> void:
	var game := _make_game()
	var magnet := game.add_unit(1, Vector2i.ZERO).with_ability("magnet_pull")
	var ally := game.add_unit(1, Vector2i(2, 0))
	game.move_unit(magnet, Vector2i(1, 0))
	var cell := Vector2i(2, -1)
	_check("до смены фигуры неиспользованное притяжение доступно",
		game.can_pull_ally(magnet, ally, cell)["ok"])
	game.move_unit(ally, Vector2i(3, 0))
	_check("смена фигуры закрывает неиспользованное притяжение",
		not game.pull_ally(magnet, ally, cell)["ok"] and not magnet.magnet_pull_used
		and ally.coord == Vector2i(3, 0))


func _test_magnet_with_attack() -> void:
	for attack_first in [true, false]:
		var game := _make_game()
		var magnet := game.add_unit(1, Vector2i.ZERO).with_ability("magnet_pull")
		var ally := game.add_unit(1, Vector2i(2, 0))
		var enemy := game.add_unit(2, Vector2i(1, -1))
		game.activate(magnet)
		game.dice.force([1, 4])
		if attack_first:
			game.attack(magnet, enemy)
		game.move_unit(magnet, Vector2i(1, 0))
		if not attack_first:
			game.attack(magnet, enemy)
		_check("притяжение после движения и атаки, атака первой: %s" % attack_first,
			magnet.attacked and magnet.moved and game.pull_ally(magnet, ally, Vector2i(0, 0))["ok"])


func _test_magnet_fort() -> void:
	var game := _make_game()
	var magnet := game.add_unit(1, Vector2i(-1, 0)).with_ability("magnet_pull")
	var ally := game.add_unit(1, Vector2i(-2, 1))
	ally.no_wound = true
	var fort := Vector2i(2, 0)
	var enemy := game.add_unit(2, fort)
	game.board.set_terrain(fort, Board.TERRAIN_FORT)
	game.move_unit(magnet, Vector2i.ZERO)
	game.dice.force([4, 1])
	var result := game.pull_ally(magnet, ally, Vector2i(1, 0))
	_check("укрепление атакует притянутого союзника", result["ok"] and not game.units.has(ally)
		and game.last_fort_reactions.size() == 1 and game.last_fort_reactions[0]["attacker"] == enemy)

func _test_magnet_from_scene() -> void:
	var scene := preload("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	var grid: HexGrid = scene.get_node("HexGrid")
	grid.game = _make_game()
	grid.board = grid.game.board
	var magnet := grid.game.add_unit(1, Vector2i.ZERO).with_ability("magnet_pull")
	var ally := grid.game.add_unit(1, Vector2i(-2, 0))
	var king := grid.game.add_unit(1, Vector2i(-2, 1)).configure("king", 2, 0, 0)
	grid._click(magnet.coord)
	var button := scene.find_child("Magnetism", true, false) as Button
	_check("до движения кнопка притяжения скрыта", button != null and not button.is_visible_in_tree())
	if button != null:
		grid.choose_action("move")
		grid._click(Vector2i(1, 0))
		_check("после движения без активации кнопка появляется", button.is_visible_in_tree()
			and grid.selected_unit == magnet and not magnet.activated)
		button.pressed.emit()
		_check("можно выбрать дальнюю пешку, король исключён",
			grid.legal_cells.has(ally.coord) and not grid.legal_cells.has(king.coord))
		grid._click(ally.coord)
		var to := Vector2i(2, -1)
		_check("подсвечена свободная клетка у Магнетизма", grid.legal_cells.has(to))
		grid.hovered = to
		grid.has_hover = true
		grid._click(to)
		_check("клик притягивает пешку без расхода движений или активаций",
			ally.coord == to and not ally.moved and grid.game.activated_count(1) == 0)
		_check("под курсором появилась карточка притянутого союзника", grid.hovered_unit == ally)
	scene.free()

extends SceneTree

## Архимаг Эфиральда: наследует пассивки живых элементалей, атака И действие,
## возрождает погибшего элементаля на соседней клетке.
## Запуск: godot --headless --path . --script res://tests/archmage.gd

var failures: int = 0
var checks: int = 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_heart_of_elements()
	_test_attack_and_act()
	_test_resurrect()
	_test_elemental_resurrection_from_scene()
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


func _test_heart_of_elements() -> void:
	print("Сердце стихий: пассивки элементалей")
	var game := _make_game()
	var am := game.add_unit(1, Vector2i(0, 0)).configure("king", 2, 2, 3)
	am.with_ability("heart_of_elements")

	_check("без элементалей: урон 2", game.attack_bonus(am) == 2)
	_check("без элементалей: броня 3", game.defense_bonus(am) == 3)

	var earth := game.add_unit(1, Vector2i(1, 0)).configure("pawn", 1, 1, 3)
	earth.with_ability("earth_armor_bonus")
	earth.elemental = true
	_check("с Землёй: броня +1 = 4", game.defense_bonus(am) == 4)

	var fire := game.add_unit(1, Vector2i(2, 0)).configure("pawn", 1, 1, 3)
	fire.with_ability("fire_damage_bonus")
	fire.elemental = true
	_check("с Огнём: урон +1 = 3", game.attack_bonus(am) == 3)

	var water := game.add_unit(1, Vector2i(3, 0)).configure("pawn", 1, 1, 3)
	water.with_ability("water_move_bonus")
	water.elemental = true
	water.mp_left = 2
	_check("с Водой: движение +1 = 3", game.move_value(am) == 3, "mp=%d" % water.mp_left)

	# после гибели элементаля бонус пропадает
	game._remove(earth)
	_check("после гибели Земли: броня 3", game.defense_bonus(am) == 3)


func _test_attack_and_act() -> void:
	print("Атака И действие")
	var game := _make_game()
	var am := game.add_unit(1, Vector2i(0, 0)).configure("king", 2, 2, 3)
	am.with_ability("heart_of_elements")
	game.activate(am)

	var enemy := game.add_unit(2, Vector2i(0, 1)).configure("pawn", 2, 0, 0)
	game.dice.force([1, 4])  # урон 1, защита 4 — промах, но атака засчитана
	game.attack(am, enemy)
	_check("после атаки может действовать", game.can_act(am)["ok"])


func _test_resurrect() -> void:
	print("Возрождение элементаля")
	var game := _make_game()
	var am := game.add_unit(1, Vector2i(0, 0)).configure("king", 2, 2, 3)
	am.with_ability("heart_of_elements")
	game.activate(am)

	var fire := game.add_unit(1, Vector2i(1, 0)).configure("pawn", 1, 1, 3)
	fire.with_ability("fire_damage_bonus")
	fire.elemental = true
	game._remove(fire)
	_check("Огонь в могиле", game.graveyard.has(fire))

	var cell := Vector2i(0, 1)
	var v := game.resurrect_elemental(am, cell)
	_check("элементаль возрождён", v["ok"])
	_check("Огонь на поле", game.units.has(fire))
	_check("клетка (0,1)", fire.coord == cell)
	_check("живой (не ранен)", fire.wounded == false and fire.no_wound == true)
func _test_elemental_resurrection_from_scene() -> void:
	print("Возвращение элемента из исчезнувшего слияния")
	var scene := preload("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	var grid: HexGrid = scene.get_node("HexGrid")
	var game := _make_game()
	grid.game = game
	grid.board = game.board
	game.factions[1] = "elemental"
	var data := FactionData.load_file("res://data/factions/elemental.json")
	game.register_fusions(1, FactionData.fusions(data))
	var archmage := game.add_unit_from_data(1, Vector2i.ZERO, data["units"][0])
	var fire := game.add_unit_from_data(1, Vector2i(0, 2), data["units"][1])
	var earth := game.add_unit_from_data(1, Vector2i(0, 3), data["units"][2])
	fire.shield = true
	game.fuse(fire, earth, true)
	game.activate(archmage)
	var lava := game.unit_at(Vector2i(0, 3))
	var cell := Vector2i(0, 1)
	_check("Огонь и Землю нельзя вернуть, пока жива Лава",
		not game.can_resurrect_elemental(archmage, cell)["ok"])
	game._remove(lava)
	game.board.barricade_objects[cell] = 2
	_check("Архимаг не возвращает элементаля на баррикаду",
		not game.can_resurrect_elemental(archmage, cell)["ok"] and not archmage.acted)
	game.board.remove_barricade(cell)
	grid.select_unit(archmage)
	var button := scene.find_child("RestoreElemental", true, false) as Button
	var menu := scene.find_child("RestoreElementalMenu", true, false) as PopupMenu
	_check("после гибели Лавы на поле доступно действие Архимага",
		button != null and menu != null and button.is_visible_in_tree())
	if button != null and menu != null:
		button.pressed.emit()
		_check("в меню есть выбор Огня и Земли", menu.item_count == 2
			and menu.get_item_text(0) == "Огонь" and menu.get_item_text(1) == "Земля")
		menu.id_pressed.emit(1)
		var enemy := game.add_unit(2, Vector2i(1, 0))
		grid._click(cell)
		_check("вернулась выбранная Земля, Архимаг может атаковать",
			game.unit_at(cell) == earth and not game.units.has(fire)
			and archmage.acted and game.can_attack(archmage, enemy)["ok"])
		_check("Архимаг не может вернуть второго элементаля в ту же активацию",
			not game.can_resurrect_elemental(archmage, Vector2i(-1, 0), fire.unit_id)["ok"])
		menu.hide()
	scene.free()

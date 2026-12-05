extends SceneTree

## Слияние Эфиральда (патч 7): два соседних элементаля → слияние на месте цели.
## Запуск: godot --headless --path . --script res://tests/fusion.gd

var failures: int = 0
var checks: int = 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_fusion()
	_test_fusion_action()
	_test_fusion_from_scene()
	_test_restore_archmage()
	_test_starting_fusion_from_scene()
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


func _elem(game: Game, id: String, at: Vector2i) -> Unit:
	var u := game.add_unit(1, at).configure("pawn", 1, 1, 3)
	u.unit_id = id
	u.elemental = true
	u.no_wound = true
	return u


func _test_fusion() -> void:
	print("Слияние Эфиральда")
	var game := _make_game()
	game.factions[1] = "elemental"
	var data := FactionData.load_file("res://data/factions/elemental.json")
	game.register_fusions(1, FactionData.fusions(data))
	_check("слияний зарегистрировано 10", game.fusion_defs[1].size() == 10)

	var fire := _elem(game, "el_fire", Vector2i(0, 0))
	var earth := _elem(game, "el_earth", Vector2i(1, 0))
	_check("без активации нельзя", game.can_fuse(fire, earth)["ok"] == false)
	game.activate(fire)
	var v := game.fuse(fire, earth)
	_check("слияние создано", v["ok"])
	var fused := game.unit_at(Vector2i(1, 0))
	_check("«Лава» создана на месте цели", fused != null and fused.unit_id == "lava")
	_check("элементали убраны", not game.units.has(fire) and not game.units.has(earth))

	var a := _elem(game, "el_fire", Vector2i(0, 2))
	var b := _elem(game, "el_water", Vector2i(1, 2))
	var non := game.add_unit(1, Vector2i(0, 1)).configure("pawn", 2, 0, 0)
	game.activate(a)
	_check("не-элементаль в пару нельзя", game.can_fuse(a, non)["ok"] == false)

	var c := _elem(game, "el_air", Vector2i(3, 0))
	_check("не-соседнюю пару нельзя", game.can_fuse(a, c)["ok"] == false)

	var game2 := _make_game()
	game2.factions[1] = "undead"
	var d := game2.add_unit(1, Vector2i(0, 0)).configure("pawn", 1, 1, 3)
	var e := game2.add_unit(1, Vector2i(1, 0)).configure("pawn", 1, 1, 3)
	game2.activate(d)
	_check("не-Эфиральду слияние недоступно", game2.can_fuse(d, e)["ok"] == false)

func _test_fusion_action() -> void:
	var game := _make_game()
	game.factions[1] = "elemental"
	game.register_fusions(1, FactionData.fusions(FactionData.load_file("res://data/factions/elemental.json")))
	var fire := _elem(game, "el_fire", Vector2i.ZERO)
	var earth := _elem(game, "el_earth", Vector2i(1, 0))
	game.add_flag(1, Vector2i(-2, 0))
	game.activate(fire)
	fire.attacked = true
	_check("после атаки слияние недоступно", not game.can_fuse(fire, earth)["ok"])
	fire.attacked = false
	_check("после отказа обе фигуры остались на поле", game.units.size() == 2)
	game.start_shield(1)
	game.use_shield(1, earth)
	game.fuse(fire, earth)
	_check("последние элементали сливаются без потери флага и без записи о гибели",
		game.units.size() == 1 and game.has_flag(Vector2i(-2, 0)) and game.graveyard.is_empty())
	_check("слияние расходует активацию инициатора", game.activated_count(1) == 1)
	var fused := game.unit_at(Vector2i(1, 0))
	_check("щит исчезает без возврата фишки", fused != null and not fused.shield and game.shield_of(1) == 2)
	_check("слияние может использовать вторую активацию в том же ходу",
		fused != null and game.activate(fused) and game.activated_count(1) == 2)


func _test_fusion_from_scene() -> void:
	var scene := preload("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	var grid: HexGrid = scene.get_node("HexGrid")
	grid.game = _make_game()
	grid.board = grid.game.board
	grid.game.factions[1] = "elemental"
	grid.game.register_fusions(1, FactionData.fusions(FactionData.load_file("res://data/factions/elemental.json")))
	var fire := _elem(grid.game, "el_fire", Vector2i.ZERO)
	var earth := _elem(grid.game, "el_earth", Vector2i(1, 0))
	grid._click(fire.coord)
	var button := scene.find_child("Fusion", true, false) as Button
	_check("в локальной сцене есть кнопка слияния", button != null and button.is_visible_in_tree())
	if button != null:
		button.pressed.emit()
		_check("подсветка цели не расходует активацию", grid.legal_cells.has(earth.coord) and not fire.activated)
		grid._click(earth.coord)
		var fused := grid.game.unit_at(earth.coord)
		_check("клик создаёт Лаву и занимает активацию", fused != null and fused.unit_id == "lava"
			and not grid.game.units.has(fire) and grid.game.activated_count(1) == 1)
	scene.free()

func _test_restore_archmage() -> void:
	print("Восстановление Архимага")
	var game := _make_game()
	game.factions[1] = "elemental"
	var archmage := game.add_unit(1, Vector2i(-1, 0)).configure("king", 2, 2, 3)
	archmage.with_ability("heart_of_elements")
	var first := game.add_unit(1, Vector2i.ZERO)
	first.fusion = true
	var second := game.add_unit(1, Vector2i(1, 0))
	second.fusion = true
	var distant := game.add_unit(1, Vector2i(0, 3))
	distant.fusion = true
	var other := game.add_unit(2, Vector2i(0, 1))
	other.fusion = true

	_check("нельзя создать второго живого Архимага", not game.can_fuse(first, second, false)["ok"])
	game._remove(archmage)
	_check("в цель нельзя выбрать далёкое или чужое слияние",
		not game.can_fuse(first, distant, false)["ok"] and not game.can_fuse(first, other, false)["ok"])
	_check("поле предлагает ровно соседнее союзное слияние", game.fusion_targets(first) == [[1, 0]])
	_check("неверная цель не тратит активацию",
		not game.fuse(first, other, true)["ok"] and game.activated_count(1) == 0)
	first.shield = true
	second.shield = true
	var result := game.fuse(first, second, true)
	_check("Архимаг вернулся на клетку второго слияния",
		result["ok"] and game.unit_at(Vector2i(1, 0)) == archmage and not game.graveyard.has(archmage))
	_check("пара расходуется без записи о гибели и без переноса щита",
		not game.units.has(first) and not game.units.has(second) and not archmage.shield
		and game.graveyard.is_empty())
	_check("восстановление расходует одну активацию", game.activated_count(1) == 1)
	_check("восстановленный Архимаг использует оставшуюся активацию",
		game.activate(archmage) and game.activated_count(1) == 2)

func _test_starting_fusion_from_scene() -> void:
	print("Предстартовое слияние")
	var scene := preload("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	var grid: HexGrid = scene.get_node("HexGrid")
	grid.game = _make_game()
	grid.board = grid.game.board
	var game := grid.game
	game.factions = {1: "people", 2: "elemental"}
	game.register_fusions(2, FactionData.fusions(FactionData.load_file("res://data/factions/elemental.json")))
	var first_player := game.add_unit(1, Vector2i(0, 1))
	var fire := _elem(game, "el_fire", Vector2i.ZERO)
	var earth := _elem(game, "el_earth", Vector2i(3, 0))
	fire.owner = 2
	earth.owner = 2
	game.prepare_starting_fusion()
	var hud: Hud = scene.get_node("UI/Hud")
	hud._refresh_starting_fusion()
	var skip := scene.find_child("EndTurn", true, false) as Button
	_check("сцену можно начать без слияния через видимую кнопку",
		skip != null and skip.is_visible_in_tree() and skip.text == "Начать без слияния")
	_check("первый игрок ждёт решения Эфиральда на втором месте",
		game.starting_fusion_player == 2 and not game.can_activate(first_player)["ok"])
	game.end_turn()
	_check("до выбора нельзя передать ход", game.current_player == 1)
	grid._click(fire.coord)
	_check("подсвечен дальний свой элементаль и исключён чужой",
		grid.legal_cells.has(earth.coord) and not grid.legal_cells.has(first_player.coord))
	grid.has_hover = true
	grid.hovered = earth.coord
	grid.hovered_unit = earth
	grid._click(earth.coord)
	var fusion := game.unit_at(earth.coord)
	_check("две дальние фигуры слились на клетке второй без затрат активации",
		fusion != null and fusion.unit_id == "lava" and not game.units.has(fire)
		and not fusion.activated and game.activated_count(2) == 0)
	_check("подсказка под курсором получает созданное слияние", grid.hovered_unit == fusion)
	_check("выбор больше не предлагают, первый игрок может начать ход",
		game.starting_fusion_player == 0 and game.can_activate(first_player)["ok"])
	scene.free()

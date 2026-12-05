extends SceneTree

var checks := 0
var failures := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_map_centers()
	_test_automatic_release()
	_test_early_capture()
	_test_local_capture()
	_test_ethereald_start()
	_test_local_ethereald_start()
	print("РЕЗУЛЬТАТ: %d проверок, провалов %d" % [checks, failures])
	quit(0 if failures == 0 else 1)


func _check(label: String, passed: bool) -> void:
	checks += 1
	if passed:
		print("  OK   %s" % label)
	else:
		failures += 1
		print("  FAIL %s" % label)


func _test_map_centers() -> void:
	var centers := {"1x1": Vector2i(0, 5), "1x1x1": Vector2i(0, 7),
		"2x2": Vector2i(0, 6), "4ffa": Vector2i(0, 6), "sym-1x1": Vector2i.ZERO}
	for name in centers:
		var board := Board.new()
		board.load_map("res://assets/maps/data/%s.json" % name)
		var center: Vector2i = centers[name]
		var expected_terrain := Board.TERRAIN_GRASS if name == "sym-1x1" else Board.TERRAIN_FORT
		_check("%s: Артефакт стоит на центральной клетке поверх её местности" % name,
			board.has_artifact(center)
			and board.terrain_at(center) == expected_terrain and not board.is_passable(center))


func _test_automatic_release() -> void:
	var board := Board.new()
	board.build_disk(2)
	board.set_terrain(Vector2i.ZERO, Board.TERRAIN_FOREST)
	var game := Game.new()
	board.artifact_position = Vector2i.ZERO
	game.setup(board, Dice.new(1), 4)
	var nearby := game.add_unit(1, Vector2i(-1, 0)).configure("pawn", 2, 0, 0)
	_check("фигура не может пройти на клетку с Артефактом",
		not game.reachable(nearby).has(Vector2i.ZERO))
	for step in 15:
		game.end_turn()
	_check("последний ход ночи четвёртого раунда сохраняет Артефакт",
		game.round_number == 4 and not game.is_day and board.has_artifact(Vector2i.ZERO))
	game.end_turn()
	var everyone := true
	for player in range(1, 5):
		everyone = everyone and game.has_artifact_effect(player)
	_check("на рассвете пятого раунда Артефакт уходит, эффект доступен всем",
		game.round_number == 5 and game.is_day and not board.has_artifact(Vector2i.ZERO)
		and everyone)
	_check("освободившаяся клетка остаётся лесом и допускает движение",
		board.terrain_at(Vector2i.ZERO) == Board.TERRAIN_FOREST
		and game.move_unit(nearby, Vector2i.ZERO))


func _test_early_capture() -> void:
	var board := Board.new()
	board.build_disk(3)
	board.set_terrain(Vector2i.ZERO, Board.TERRAIN_FORT)
	board.artifact_position = Vector2i.ZERO
	var game := Game.new()
	game.setup(board, Dice.new(1), 2)
	var archer := game.add_unit(1, Vector2i(-2, 0)).configure("pawn", 2, 8, 0)
	archer.range = 2
	var king := game.add_unit(2, Vector2i(1, 0)).configure("king", 2, 0, 0)
	game.activate(archer)
	game.dice.force([3])
	_check("днём первого раунда броска и атаки нет",
		not game.attack_artifact(archer, Vector2i.ZERO)["destroyed"]
		and not archer.attacked and game.dice.forced_rolls == [3])
	game.end_turn()
	game.end_turn()
	game.activate(archer)
	var miss := game.attack_artifact(archer, Vector2i.ZERO)
	_check("ночью стреляет с двух клеток, тройка тратит атаку без захвата",
		archer.attacked and miss["roll"] == 3 and not miss["destroyed"] and board.has_artifact(Vector2i.ZERO))
	game.end_turn()
	game.activate(king)
	game.dice.force([3])
	var capture := game.attack_artifact(king, Vector2i.ZERO)
	_check("король захватывает на тройке, очки и тип клетки сохраняются",
		capture["destroyed"] and game.scores[2] == 0 and board.terrain_at(Vector2i.ZERO) == Board.TERRAIN_FORT)
	_check("после захвата ранний эффект доступен только захватившему",
		game.has_artifact_effect(2) and not game.has_artifact_effect(1))
	for step in 5:
		game.end_turn()
	_check("после раннего захвата на рассвете пятого раунда эффект остаётся у захватившего",
		game.round_number == 5 and not game.has_artifact_effect(1) and game.has_artifact_effect(2))


func _test_local_capture() -> void:
	var scene := preload("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	var grid: HexGrid = scene.get_node("HexGrid")
	var board := Board.new()
	board.build_disk(2)
	board.artifact_position = Vector2i.ZERO
	grid.board = board
	var game := Game.new()
	game.setup(board, Dice.new(1), 2)
	grid.game = game
	game.round_number = 2
	game.is_day = false
	game.dice.force([4])
	var unit := game.add_unit(1, Vector2i(0, 1))
	grid._click(unit.coord)
	grid.choose_action("attack")
	grid._click(Vector2i.ZERO)
	_check("в локальной партии клик после выбора атаки захватывает Артефакт",
		unit.attacked and game.has_artifact_effect(1) and board.is_passable(Vector2i.ZERO))
	scene.free()


func _test_ethereald_start() -> void:
	var board := Board.new()
	board.load_map("res://assets/maps/data/2x2.json")
	var center := Vector2i(0, 6)
	var game := Game.new()
	game.setup(board, Dice.new(1), 4)
	MatchSetup.place(game, board, {1: "people", 2: "elemental", 3: "elves", 4: "undead"})
	_check("с Эфиральдом Артефакт снимается до первого хода",
		game.round_number == 1 and game.is_day and not board.has_artifact(center)
		and board.terrain_at(center) == Board.TERRAIN_FORT)
	_check("усиление у всех остальных мест, включая место союзника",
		game.artifact_effects == [1, 3, 4] and game.castle_range(1) == 2)
	for step in 16:
		game.end_turn()
	_check("на рассвете пятого раунда получатели не меняются",
		game.round_number == 5 and game.artifact_effects == [1, 3, 4])


func _test_local_ethereald_start() -> void:
	var original := GameConfig.factions.duplicate()
	GameConfig.factions = {1: "elemental", 2: "infected", 3: "undead", 4: "elves"}
	var scene := preload("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	var grid: HexGrid = scene.get_node("HexGrid")
	_check("в локальной сцене Эфиральд сразу усиливает остальных",
		grid.game.artifact_effects == [2, 3, 4] and grid.board.artifact_position == null
		and grid.game.biomass_artifact_bonus(2) == 1)
	scene.free()
	GameConfig.factions = original

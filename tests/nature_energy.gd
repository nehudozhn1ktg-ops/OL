extends SceneTree

## Энергия природы эльфов (патч 7): +1 активация раз в ход за 1 энергию.
## Запуск: godot --headless --path . --script res://tests/nature_energy.gd

var failures: int = 0
var checks: int = 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_energy()
	await _test_local_menu_and_hud()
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


func _test_energy() -> void:
	print("Энергия природы: +1 активация")
	var game := _make_game()
	game.factions[1] = "elves"
	game.start_energy(1)
	_check("стартовая энергия 2", game.energy_of(1) == 2, "=%d" % game.energy_of(1))

	var a := game.add_unit(1, Vector2i(0, 0))
	var b := game.add_unit(1, Vector2i(1, 0))
	var c := game.add_unit(1, Vector2i(2, 0))
	game.activate(a)
	game.activate(b)
	_check("две активации использованы", game.activated_count(1) == 2)
	_check("третью нельзя (лимит 2)", game.can_activate(c)["ok"] == false)

	var verdict := game.use_nature_energy(1)
	_check("энергия применена", verdict["ok"])
	_check("энергия потрачена (осталась 1)", game.energy_of(1) == 1)
	_check("третья активация теперь доступна", game.can_activate(c)["ok"])
	game.activate(c)
	_check("активаций теперь 3", game.activated_count(1) == 3)

	var again := game.use_nature_energy(1)
	_check("повторно в тот же ход нельзя", again["ok"] == false)

	game.end_turn()
	game.end_turn()  # снова ход игрока 1
	_check("энергия не восстановилась (1)", game.energy_of(1) == 1)
	_check("активации сброшены", game.activated_count(1) == 0)

	var d := game.add_unit(1, Vector2i(3, 0))
	game.activate(d)
	game.activate(a)
	_check("лимит снова 2 (без энергии)", game.can_activate(b)["ok"] == false)


func _test_local_menu_and_hud() -> void:
	change_scene_to_file("res://scenes/menu.tscn")
	await scene_changed
	current_scene.call("_start", "elves")
	await scene_changed
	var grid: HexGrid = current_scene.get_node("HexGrid")
	var hud: Hud = current_scene.get_node("UI/Hud")
	var button := hud.get_node_or_null("NatureEnergy") as Button
	_check("обычный запуск: четыре отряда по шесть фигур", grid.game.player_count == 4 and grid.game.units.size() == 24)
	if grid.starting_fusion_player() != 0:
		hud.get_node("EndTurn").pressed.emit()
		await process_frame
		await process_frame
	_check("в интерфейсе эльфов есть энергия природы", button != null and button.visible)
	if button == null:
		return
	_check("кнопка показывает два доступных жетона", button.text.ends_with("2") and not button.disabled)
	var units := grid.game.units_of(1)
	if units.size() < 3:
		return
	for i in 2:
		grid.select_unit(units[i])
		grid.choose_action("attack")
	_check("третья фигура не активируется до использования жетона", not grid.game.can_activate(units[2])["ok"])
	button.pressed.emit()
	grid.select_unit(units[2])
	grid.choose_action("attack")
	_check("третья фигура активируется через интерфейс", units[2].activated)
	_check("после нажатия остался один жетон и повторное нажатие недоступно",
		button.text.ends_with("1") and button.disabled and grid.game.energy_of(1) == 1)
	grid.end_turn()
	await process_frame
	await process_frame
	_check("на чужом ходу кнопка скрыта", not button.visible)

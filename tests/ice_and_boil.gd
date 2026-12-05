extends SceneTree

## Ледяной шип (ADR-032) и аура Кипения (2 кубика, мин).
## Запуск: godot --headless --path . --script res://tests/ice_and_boil.gd

var failures: int = 0
var checks: int = 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_ice_lance()
	_test_ice_lance_defense()
	_test_ice_lance_castling()
	_test_ice_lance_from_scene()
	_test_boiling_aura()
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


func _test_ice_lance() -> void:
	print("Ледяное копьё")
	var game := _make_game()
	var lyod := game.add_unit(1, Vector2i(0, 0)).configure("cmd", 3, 2, 2)
	lyod.with_ability("bolt_range_bonus").with_ability("ice_lance")
	game.activate(lyod)

	var target := game.add_unit(2, Vector2i(0, 2)).configure("pawn", 2, 0, 0)
	target.with_ability("boiling_aura")
	_check("шип на дальности 2", game.can_ice_lance(lyod, target)["ok"])
	game.dice.force([4, 1])
	var blow := game.ice_lance(lyod, target)
	_check("шип наносит ровно 4, первый кубик идёт в защиту даже против Кипения",
		blow["damage"] == 4 and blow["defense"] == 4 and game.dice.d4() == 1)
	_check("шип расходует действие и закрывает обычную атаку", lyod.acted and not game.can_attack(lyod, target)["ok"])


func _test_ice_lance_defense() -> void:
	var game := _make_game()
	game.factions[2] = "infected"
	game.start_biomass(2)
	var ice := game.add_unit(1, Vector2i.ZERO).configure("commander", 3, 9, 2)
	ice.with_ability("ice_lance").with_ability("fire_damage_bonus")
	var target := game.add_unit(2, Vector2i(1, 0)).configure("pawn", 2, 0, 2)
	var before := game.biomass_of(2)
	var rejected := game.declare_ice_lance(ice, Vector2i(2, 0), true)
	_check("пустая клетка отклонена без активации", not rejected["ok"] and not ice.activated)
	game.dice.force([2])
	var declaration := game.declare_ice_lance(ice, target.coord, true)
	_check("шип открывает окно ответа Заражённого", declaration["ok"] and declaration["needs_defense"]
		and game.pending_defender() == target and ice.activated)
	if not declaration["ok"]:
		return
	_check("можно потратить 1 биомассу", game.defend_with_biomass(target)["ok"])
	var hit := game.resolve_attack()
	_check("аура даёт +1, броня +1, базовые 9 не прибавляются",
		hit["damage"] == 5 and hit["defense"] == 5 and not hit["hit"] and game.biomass_of(2) == before - 1)


func _test_ice_lance_castling() -> void:
	var game := _make_game()
	game.factions[2] = "people"
	var ice := game.add_unit(1, Vector2i.ZERO).with_ability("ice_lance")
	var target := game.add_unit(2, Vector2i(1, 0))
	var substitute := game.add_unit(2, Vector2i(1, -1)).configure("pawn", 2, 0, 3)
	var declaration := game.declare_ice_lance(ice, target.coord, true)
	_check("шип предлагает защитную рокировку", declaration["ok"] and declaration["needs_defense"])
	if not declaration["ok"]:
		return
	_check("рокировка меняет цель шипа", game.castle_defense(target, substitute)["ok"]
		and game.pending_defender() == substitute)
	game.dice.force([2])
	var hit := game.resolve_attack()
	_check("подставленная фигура защищается своей бронёй", hit["damage"] == 4 and hit["defense"] == 5 and not hit["hit"])


func _test_boiling_aura() -> void:
	print("Аура Кипения (2 кубика, мин)")
	var game := _make_game()
	game.factions[1] = "elemental"
	var kip := game.add_unit(2, Vector2i(0, 0)).configure("cmd", 3, 2, 2)
	kip.with_ability("boiling_aura")

	var attacker := game.add_unit(1, Vector2i(0, 1)).configure("pawn", 2, 0, 0)
	game.activate(attacker)
	game.dice.force([4, 1, 1])  # d1=4, d2=1 → мин=1; защита 1
	var blow := game.attack(attacker, kip)
	_check("урон с ауры = 1 (мин из 4 и 1)", blow["damage"] == 1,
		"dmg=%d (ждали 1)" % blow["damage"])
func _test_ice_lance_from_scene() -> void:
	var scene := preload("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	var grid: HexGrid = scene.get_node("HexGrid")
	grid.game = _make_game()
	grid.board = grid.game.board
	grid.game.factions[2] = "infected"
	grid.game.start_biomass(2)
	var ice := grid.game.add_unit(1, Vector2i.ZERO).with_ability("ice_lance")
	var target := grid.game.add_unit(2, Vector2i(1, 0))
	grid._click(ice.coord)
	var button := scene.find_child("IceLance", true, false) as Button
	_check("локальная кнопка доступна до активации", button != null and button.is_visible_in_tree())
	if button != null:
		button.pressed.emit()
		_check("подсветка цели не тратит активацию", grid.legal_cells.has(target.coord) and not ice.activated)
		grid._click(target.coord)
		_check("клик по цели открывает обычный ответ защитника", grid.pending_defense
			and grid.game.pending_defender() == target and ice.acted)
	scene.free()

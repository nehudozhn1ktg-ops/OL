extends SceneTree

## Всплеск эссенции (ADR-011): 1 эссенция — кубик атаки минимум 3. Только атака,
## только активированные фигуры.
## Запуск: godot --headless --path . --script res://tests/surge.gd

const START := Vector2i.ZERO

var failures: int = 0
var checks: int = 0


func _init() -> void:
	_test_die_minimum()
	_test_surge_spends_essence()
	_test_surge_refuses_without_essence()
	_test_surge_is_attack_only()
	_test_artifact_surge()
	_test_artifact_surge_after_move()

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
	board.build_disk(4)
	var game := Game.new()
	game.setup(board, Dice.new(7))
	return game


func _test_die_minimum() -> void:
	print("Кубик D4 с минимумом 3")
	var dice := Dice.new(42)
	var ok := true
	for _i in 40:
		var r := dice.d4(3)
		if r < 3 or r > 4:
			ok = false
	_check("d4(3) даёт только 3 или 4", ok)


func _test_surge_spends_essence() -> void:
	print("Всплеск тратит эссенцию и бьёт")
	var game := _make_game()
	game.factions[1] = "undead"
	game.essence[1] = 1
	var attacker := game.add_unit(1, START).configure("pawn", 2, 1, 0)
	game.activate(attacker)
	var defender := game.add_unit(2, Vector2i(1, 0)).configure("pawn", 2, 0, 1)
	game.dice.force([3, 1])
	var blow := game.attack_with_surge(attacker, defender)
	_check("удар выполнен", blow["damage"] > 0, str(blow))
	_check("эссенция списана", game.essence_of(1) == 0, "= %d" % game.essence_of(1))


func _test_surge_refuses_without_essence() -> void:
	print("Без эссенции всплеска нет")
	var game := _make_game()
	game.factions[1] = "undead"
	var attacker := game.add_unit(1, START).configure("pawn", 2, 1, 0)
	game.activate(attacker)
	var defender := game.add_unit(2, Vector2i(1, 0)).configure("pawn", 2, 0, 1)
	var blow := game.attack_with_surge(attacker, defender)
	_check("отказ", blow["damage"] == 0)
	_check("причина названа", str(blow["reason"]).contains("эссенции"))


func _test_surge_is_attack_only() -> void:
	print("Всплеск — только на атаку (нужна активация)")
	var game := _make_game()
	game.factions[1] = "undead"
	game.essence[1] = 3
	var attacker := game.add_unit(1, START).configure("pawn", 2, 1, 0)
	var defender := game.add_unit(2, Vector2i(1, 0)).configure("pawn", 2, 0, 1)
	var blow := game.attack_with_surge(attacker, defender)
	_check("без активации отказ", blow["damage"] == 0)
	_check("эссенция не списана", game.essence_of(1) == 3)
func _test_artifact_surge() -> void:
	var game := _make_game()
	game.factions = {1: "undead", 2: "infected"}
	game.round_number = 2
	game.is_day = false
	game.essence[1] = 2
	var artifact := Vector2i(0, 2)
	game.board.artifact_position = artifact
	var king := game.add_unit(1, Vector2i(0, 3)).configure("king", 2, 0, 0)
	var unit := game.add_unit(1, START).configure("pawn", 1, 0, 0)
	var target := game.add_unit(2, Vector2i(3, 0))
	game.activate(king)
	game.dice.force([3])
	game.attack_artifact(king, artifact)
	var boost := game.prepare_essence_surge(unit)
	_check("усиленный Всплеск сразу доступен после захвата и стоит одну эссенцию",
		boost["ok"] and game.essence_of(1) == 1 and game.move_value(unit) == 2
		and unit.activated and game.activated_count(1) == 2)
	_check("повторный Всплеск той же фигуры не списывает эссенцию",
		not game.prepare_essence_surge(unit)["ok"] and game.essence_of(1) == 1)
	_check("обычная фигура Нежити не получает заклинания от Всплеска", not game.can_act(unit)["ok"])
	_check("фигура двигается на две клетки вместо одной", game.move_unit(unit, Vector2i(2, 0)))
	var declaration := game.declare_attack(unit, target)
	_check("атака получает D4 с минимумом 2 и +1 к урону",
		declaration["ok"] and game.pending_attack.get("min_attack") == 2 and game.pending_attack.get("extra_damage") == 1)
	game.dice.force([2, 4])
	_check("Всплеск прибавил урон без повторного списания эссенции",
		game.resolve_attack()["damage"] == 3 and game.essence_of(1) == 1)
	game.end_turn()
	_check("прибавка движения сброшена при передаче хода", game.move_value(unit) == 1)


func _test_artifact_surge_after_move() -> void:
	var game := _make_game()
	game.factions[1] = "undead"
	game.artifact_effects.append(1)
	game.essence[1] = 2
	var necromancer := game.add_unit(1, START).configure("king", 1, 0, 0)
	necromancer.with_ability("cast_spell")
	var other := game.add_unit(1, Vector2i(0, -2)).configure("pawn", 1, 0, 0)
	game.activate(necromancer)
	game.move_unit(necromancer, Vector2i(1, 0))
	_check("Всплеск доступен после активации и движения", game.prepare_essence_surge(necromancer)["ok"])
	_check("потраченное движение не возвращается",
		game.move_value(necromancer) == 0 and not game.move_unit(necromancer, Vector2i(2, 0)))
	_check("Некромант после Всплеска не может применить заклинание", not game.can_act(necromancer)["ok"])
	game.move_unit(other, Vector2i(0, -1))
	_check("после перехода к другой фигуре вернуться к Всплеску предыдущей нельзя",
		not game.prepare_essence_surge(necromancer)["ok"] and game.essence_of(1) == 1)
	other.with_ability("cast_spell")
	game.activate(other)
	game.essence[1] = 4
	var victim := game.add_unit(2, Vector2i(0, -2))
	var spell := game.slay(other, victim)
	_check("после заклинания Всплеск недоступен", spell["ok"] and not game.prepare_essence_surge(other)["ok"])

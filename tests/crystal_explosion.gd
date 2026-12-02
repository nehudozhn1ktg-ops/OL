extends SceneTree

## Кристалл (чёт кубика → +2) и Взрыв (AOE при убийстве).
## Запуск: godot --headless --path . --script res://tests/crystal_explosion.gd

var failures: int = 0
var checks: int = 0


func _init() -> void:
	_test_crystal()
	_test_explosion()
	_test_explosion_cocoon()
	_test_cocoon_does_not_cancel_explosion()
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


func _make_game(players: int = 2) -> Game:
	var board := Board.new()
	board.build_disk(3)
	var game := Game.new()
	game.setup(board, Dice.new(7), players)
	return game


func _test_crystal() -> void:
	print("Кристалл: чёт кубика → +2")
	var game := _make_game()
	var crystal := game.add_unit(1, Vector2i(0, 0)).configure("cmd", 3, 2, 2)
	crystal.with_ability("crystal_gamble")
	game.activate(crystal)
	var target := game.add_unit(2, Vector2i(0, 1)).configure("pawn", 2, 0, 0)

	game.dice.force([4, 1])  # атака 4 (чёт → +2), защита 1
	var blow := game.attack(crystal, target)
	_check("атака 4+2+2=8 (чёт + кристалл + бонус)", blow["damage"] == 8, "dmg=%d" % blow["damage"])


func _test_explosion() -> void:
	print("Взрыв: AOE при убийстве")
	var game := _make_game()
	var vzryv := game.add_unit(1, Vector2i(0, 0)).configure("cmd", 3, 2, 2)
	vzryv.with_ability("explosion")
	game.activate(vzryv)

	var victim := game.add_unit(2, Vector2i(0, 1)).configure("pawn", 2, 0, 0)
	var neighbor := game.add_unit(2, Vector2i(1, 1)).configure("pawn", 2, 0, 0)
	victim.wounded = true  # вторая рана — смерть
	game.dice.force([4, 1])
	game.attack(vzryv, victim)
	_check("сосед ранен взрывом", neighbor.wounded)


func _test_explosion_cocoon() -> void:
	var game := _make_game(3)
	game.factions[3] = "infected"
	var attacker := game.add_unit(1, Vector2i.ZERO).configure("commander", 3, 2, 2)
	attacker.with_ability("explosion")
	game.activate(attacker)
	var primary := game.add_unit(2, Vector2i(0, 1))
	primary.wounded = true
	var secondary := game.add_unit(3, Vector2i(1, 1))
	secondary.wounded = true
	var cell := Vector2i(2, 1)
	game.current_player = 3
	_check("Заражённые выставили кокон", game.place_cocoon(3, cell)["ok"])
	game.current_player = 1
	game.dice.force([4, 1])
	game.attack(attacker, primary)
	var replica := game.unit_at(cell)
	_check("исходная фигура погибла от побочного урона", game.graveyard.has(secondary))
	_check("после побочного урона кокон создал здоровую копию",
		replica != null and replica != secondary and not replica.wounded and game.cocoon.is_empty())
	_check("Взрыв начислил по одному очку за двух погибших", game.scores[1] == 2)


func _test_cocoon_does_not_cancel_explosion() -> void:
	var game := _make_game()
	game.factions[2] = "infected"
	var attacker := game.add_unit(1, Vector2i.ZERO).configure("commander", 3, 2, 2)
	attacker.with_ability("explosion")
	game.activate(attacker)
	var primary := game.add_unit(2, Vector2i(0, 1))
	primary.wounded = true
	var neighbor := game.add_unit(2, Vector2i(1, 1))
	var cell := Vector2i(2, 1)
	game.current_player = 2
	game.place_cocoon(2, cell)
	game.current_player = 1
	game.dice.force([4, 1])
	var blow := game.attack(attacker, primary)
	_check("Взрыв сработал после гибели исходной цели и появления копии",
		blow["killed"] and blow.get("reborn", false) and neighbor.wounded and game.scores[1] == 1)

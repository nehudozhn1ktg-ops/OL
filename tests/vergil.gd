extends SceneTree

var failures := 0
var checks := 0


func _init() -> void:
	var game := _duel(1)
	_check("в данных Вергилия дальность 1", game.units[1].range == 1)
	_check("Вергилий атакует соседнюю фигуру", game.can_attack(game.units[1], game.units[0])["ok"])
	game = _duel(2)
	game.units[1].range = 2
	_check("Вергилий не атакует через клетку", not game.can_attack(game.units[1], game.units[0])["ok"])
	_check("бонус дальности не позволяет Вергилию атаковать издали",
		not game.can_attack(game.units[1], game.units[0], 1)["ok"])

	game = _duel(1)
	game.current_player = 1
	var attacker := game.units[0]
	var vergil := game.units[1]
	vergil.activated = false
	attacker.wounded = true
	game.dice.force([3, 1, 3, 1])
	var result := game.attack(attacker, vergil)
	_check("равенство урона и защиты означает успешную защиту", not result["hit"] and result["damage"] == result["defense"])
	var counter: Dictionary = result.get("counterattack", {})
	_check("контратака добивает раненого нападающего", counter.get("killed", false) and not game.units.has(attacker))
	_check("очко за гибель получает игрок Вергилия", game.scores[2] == 1 and game.scores[1] == 0)
	_check("контратака не требует активации и не тратит атаку Вергилия", not vergil.activated and not vergil.attacked)
	_check("контратака видна в результате боя", str(result["reason"]).contains("контратакует"))

	game = _duel(1)
	game.current_player = 1
	game.units[0].damage = 10
	game.dice.force([4, 1], ["white"])
	result = game.attack(game.units[0], game.units[1])
	_check("при ранении Вергилия контратаки нет", result["wounded"] and not result.has("counterattack"))

	game = _duel(2)
	game.current_player = 1
	game.dice.force([3, 1])
	result = game.attack(game.units[0], game.units[1])
	_check("после защиты от дальнего выстрела контратаки нет", not result["hit"] and not result.has("counterattack"))

	game = _duel(1)
	game.current_player = 1
	game.dice.force([3, 1, 3, 1], ["white"])
	var declaration := game.declare_attack(game.units[0], game.units[1])
	_check("двухфазная атака объявлена", declaration["ok"])
	result = game.resolve_attack()
	counter = result.get("counterattack", {})
	_check("двухфазная атака возвращает результат контратаки", counter.get("wounded", false))

	print("РЕЗУЛЬТАТ: %d проверок, провалов %d" % [checks, failures])
	quit(0 if failures == 0 else 1)


func _duel(distance: int) -> Game:
	var board := Board.new()
	board.build_disk(4)
	var game := Game.new()
	game.setup(board, Dice.new(7))
	var attacker := game.add_unit(1, Vector2i.ZERO).configure("pawn", 3, 2, 0)
	attacker.range = 2
	attacker.activated = true
	var elves := FactionData.load_file("res://data/factions/elves.json")
	for unit in FactionData.unit_defs(elves):
		if unit["id"] == "vergil":
			game.add_unit_from_data(2, Vector2i(distance, 0), unit).activated = true
			break
	game.current_player = 2
	return game


func _check(label: String, condition: bool) -> void:
	checks += 1
	if condition:
		print("  OK   %s" % label)
	else:
		failures += 1
		print("  FAIL %s" % label)

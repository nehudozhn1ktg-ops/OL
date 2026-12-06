extends SceneTree

## Дальний бой и лес по патчу 7 (решение владельца 2026-11-14):
## у фигуры есть дальность атаки (по умолчанию 1 — только соседняя клетка),
## эльфы получают +1 (в данных range 2, у Данте 3); лес даёт +1 защиту только
## при атаке с соседней клетки, из леса бить вдаль можно.
## Запуск: godot --headless --path . --script res://tests/ranged.gd

const FOREST := Vector2i(0, 0)
const NEAR := Vector2i(1, 0)
const TWO_AWAY := Vector2i(2, 0)
const THREE_AWAY := Vector2i(3, 0)

var failures: int = 0
var checks: int = 0


func _init() -> void:
	_test_default_range()
	_test_elf_range()
	_test_dante_range()
	_test_forest_only_melee()
	_test_attack_from_forest()
	_test_fort_always()
	_test_data_loads_range()
	_test_lianor_terrain_bonus()
	_test_grove_artifact_forest()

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


## Атакующий игрока 1 слева, цель игрока 2 справа.
func _duel(attacker_range: int, target_coord: Vector2i) -> Game:
	var game := _make_game()
	var attacker := game.add_unit(1, Vector2i.ZERO)
	attacker.configure("pawn", 3, 0, 0)
	attacker.range = attacker_range
	game.activate(attacker)
	game.add_unit(2, target_coord).configure("pawn", 2, 0, 0)
	return game


func _test_default_range() -> void:
	print("Пешка бьёт только соседнюю клетку")
	var game := _duel(1, NEAR)
	var attacker := game.units[0]
	var target := game.units[1]
	_check("range по умолчанию 1", attacker.range == 1)
	_check("на соседнюю клетку можно", game.can_attack(attacker, target)["ok"])

	var far := _duel(1, TWO_AWAY)
	_check("на две клетки нельзя", far.can_attack(far.units[0], far.units[1])["ok"] == false)
	_check("причина названа",
		far.can_attack(far.units[0], far.units[1])["reason"].contains("дальности атаки"))


func _test_elf_range() -> void:
	print("Эльф (range 2) бьёт на две клетки")
	var game := _duel(2, TWO_AWAY)
	_check("на две клетки можно", game.can_attack(game.units[0], game.units[1])["ok"])

	var too_far := _duel(2, THREE_AWAY)
	_check("на три клетки нельзя", too_far.can_attack(too_far.units[0], too_far.units[1])["ok"] == false)


func _test_dante_range() -> void:
	print("Данте (range 3) бьёт на три клетки")
	var game := _duel(3, THREE_AWAY)
	_check("на три клетки можно", game.can_attack(game.units[0], game.units[1])["ok"])


func _test_forest_only_melee() -> void:
	print("Лес защищает только от атаки в упор")
	var game := _make_game()
	var defender := game.add_unit(2, FOREST)
	defender.configure("pawn", 2, 0, 2)
	game.board.set_terrain(FOREST, Board.TERRAIN_FOREST)
	_check("в упор броня 2 + 1 = 3", game.defense_bonus(defender, 1) == 3,
		"= %d" % game.defense_bonus(defender, 1))
	_check("с дистанции 2 броня 2", game.defense_bonus(defender, 2) == 2,
		"= %d" % game.defense_bonus(defender, 2))


func _test_attack_from_forest() -> void:
	print("Из леса можно бить вдаль")
	var game := _make_game()
	var attacker := game.add_unit(1, FOREST)
	attacker.configure("pawn", 3, 0, 0)
	attacker.range = 2
	game.board.set_terrain(FOREST, Board.TERRAIN_FOREST)
	game.activate(attacker)
	game.add_unit(2, TWO_AWAY).configure("pawn", 2, 0, 0)
	_check("выстрел из леса по траве разрешён", game.can_attack(attacker, game.units[1])["ok"])

	# Проверка боя: защита цели в лесу без террейн-бонуса на дистанции 2.
	var forest_defender := game.add_unit(2, Vector2i(2, -1)).configure("pawn", 2, 0, 3)
	game.board.set_terrain(Vector2i(2, -1), Board.TERRAIN_FOREST)
	game.dice.force([2, 1])
	var blow := game.attack(attacker, forest_defender)
	_check("цель в лесу, дистанция 2 — бонуса нет (защита 1 + броня 3)", blow["defense"] == 4,
		"= %d" % blow["defense"])


func _test_fort_always() -> void:
	print("Укрепление даёт +1 и на дистанции")
	var game := _make_game()
	var defender := game.add_unit(2, FOREST).configure("pawn", 2, 0, 1)
	game.board.set_terrain(FOREST, Board.TERRAIN_FORT)
	_check("в упор 1 + 1 = 2", game.defense_bonus(defender, 1) == 2)
	_check("на дистанции 2 тоже 2", game.defense_bonus(defender, 2) == 2)


func _test_data_loads_range() -> void:
	print("Данные фракций: дальность из листа")
	var unit := Unit.from_data(1, Vector2i.ZERO, {"range": 2})
	_check("Unit читает range", unit.range == 2)

	var faction := FactionData.load_file("res://data/factions/elves.json")
	var dante_range := 0
	for entry in FactionData.roster(faction, 6):
		if str(entry.get("id", "")) == "dante":
			dante_range = int(entry.get("range", 1))
	_check("у Данте range 3", dante_range == 3, "= %d" % dante_range)


func _test_lianor_terrain_bonus() -> void:
	print("Лианор: личные бонусы местности")
	var game := _make_game()
	var faction := FactionData.load_file("res://data/factions/elves.json")
	var lianor: Unit
	for entry in FactionData.roster(faction, 6):
		if entry.get("id") == "lianor_the_silent":
			lianor = game.add_unit_from_data(1, FOREST, entry)
			break
	_check("Лианор загружен из данных фракции", lianor != null)
	if lianor == null:
		return

	var forest := Vector2i(4, 0)
	game.board.set_terrain(forest, Board.TERRAIN_FOREST)
	_check("с травы можно пройти на четвёртую клетку", game.can_move(lianor, forest)["ok"])
	_check("на траве остаются базовые урон и броня",
		game.attack_bonus(lianor) == lianor.damage and game.defense_bonus(lianor) == lianor.armor)
	lianor.coord = forest
	_check("на лесной клетке нет бонуса травы к передвижению", game.move_value(lianor) == lianor.move)
	_check("в лесу в упор личная броня складывается с защитой леса",
		game.defense_bonus(lianor, 1) == lianor.armor + 2)
	_check("при дальнем ударе остаётся личная броня Лианора",
		game.defense_bonus(lianor, 2) == lianor.armor + 1)
	game.board.set_terrain(forest, Board.TERRAIN_FORT)
	_check("на укреплении +1 к урону", game.attack_bonus(lianor) == lianor.damage + 1)
	_check("на укреплении действует обычная броня клетки", game.defense_bonus(lianor) == lianor.armor + 1)
	var neighbor := game.add_unit(2, Vector2i(3, 0))
	game.activate(lianor)
	game.dice.force([2, 4])
	var attack := game.attack(lianor, neighbor)
	_check("бонус укрепления учтён при броске атаки", attack.get("damage") == lianor.damage + 3)
	game.board.set_terrain(forest, Board.TERRAIN_CAMP)
	_check("в лагере нет личного бонуса к урону", game.attack_bonus(lianor) == lianor.damage)


func _test_grove_artifact_forest() -> void:
	var board := Board.new()
	board.build_disk(5)
	var start := Vector2i(-4, 0)
	var entry := Vector2i(-3, 0)
	var exit_forest := Vector2i(3, 0)
	var finish := Vector2i(3, 1)
	var blocked := Vector2i(3, -1)
	for cell in [entry, exit_forest, blocked]:
		board.set_terrain(cell, Board.TERRAIN_FOREST)
	var game := Game.new()
	game.setup(board, Dice.new(7))
	game.factions = {1: "elves", 2: "people"}
	var elf := game.add_unit(1, start).configure("pawn", 3, 0, 0)
	var target := game.add_unit(2, blocked)
	_check("без Артефакта дальний лес недоступен", not game.reachable(elf).has(exit_forest))
	game.artifact_effects.append(1)
	_check("с Артефактом можно войти в лес, перейти и выйти за три клетки",
		game.reachable(elf).has(finish) and game.can_move(elf, finish)["ok"])
	_check("двух клеток хватает для входа и перехода, третья нужна для выхода",
		game.reachable(elf, -1).has(exit_forest) and not game.reachable(elf, -1).has(finish))
	_check("нельзя прыгнуть в занятый лес", not game.reachable(elf).has(blocked))
	game.board.artifact_position = exit_forest
	_check("лес с препятствием не может стать выходом из перехода", not game.can_move(elf, finish)["ok"])
	game.board.artifact_position = null
	_check("путь подтверждён как одно движение без активации",
		game.move_unit(elf, finish) and elf.moved and not elf.activated and elf.coord == finish)
	_check("на траве бонус урона сразу отсутствует", game.attack_bonus(elf) == 0)
	game.begin_turn()
	elf.coord = exit_forest
	game.activate(elf)
	game.dice.force([2, 4])
	_check("из леса Артефакт даёт единицу урона к реальному броску",
		game.attack(elf, target)["damage"] == 3)
	game.current_player = 2
	game.artifact_effects.append(2)
	_check("другой фракции Артефакт не даёт лесного бонуса", game.attack_bonus(target) == 0)

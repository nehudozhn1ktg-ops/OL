extends SceneTree

## Кристалл (выбор чётности → +2) и Взрыв (AOE при убийстве).
## Запуск: godot --headless --path . --script res://tests/crystal_explosion.gd

var failures: int = 0
var checks: int = 0


func _init() -> void:
	_test_crystal()
	_test_crystal_reactions()
	_test_crystal_barricade()
	_test_explosion()
	_test_explosion_cocoon()
	_test_cocoon_does_not_cancel_explosion()
	_test_explosion_destroys_cocoon_and_victim()
	_test_copy_defends_from_blast(true)
	_test_copy_defends_from_blast(false)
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
	for example in [[4, 2, "even", "even", 8, 4], [3, 1, "odd", "odd", 7, 3],
			[4, 2, "odd", "odd", 6, 2], [2, 4, "even", "", 6, 4]]:
		var game := _make_game()
		var attacker := game.add_unit(1, Vector2i.ZERO).configure("cmd", 3, 2, 2).with_ability("crystal_gamble")
		var defender := game.add_unit(2, Vector2i(0, 1)).configure("pawn", 2, 0, 0).with_ability("crystal_gamble")
		game.activate(attacker)
		game.dice.force([int(example[0]), int(example[1])], ["white"])
		var missing := game.declare_attack(attacker, defender)
		_check("выбор обязателен до атаки Кристалла", not missing["ok"] and not attacker.attacked)
		var declared := game.declare_attack(attacker, defender, false, false, false, example[2])
		_check("объявление ждёт защитника, кубики ещё на месте",
			declared["ok"] and declared["needs_defense"] and game.dice.forced_rolls.size() == 2)
		var blow := game.resolve_attack(example[3])
		_check("броски и догадки %s" % [example],
			blow["damage"] == example[4] and blow["defense"] == example[5], str(blow))

	var plain := _make_game()
	var pawn := plain.add_unit(1, Vector2i.ZERO).configure("pawn", 2, 2, 0)
	var enemy := plain.add_unit(2, Vector2i(0, 1)).configure("pawn", 2, 0, 0)
	plain.activate(pawn)
	plain.dice.force([4, 2], ["white"])
	_check("обычная фигура не заявляет чётность", not plain.declare_attack(pawn, enemy, false, false, false, "even")["ok"])
	var declared := plain.declare_attack(pawn, enemy)
	_check("обычная цель не ждёт выбора чётности", declared["ok"] and not declared["needs_defense"])
	var blow := plain.resolve_attack("even")
	_check("обычные фигуры без бонуса атаки и защиты", blow["damage"] == 6 and blow["defense"] == 2)


func _test_crystal_reactions() -> void:
	for crystal_attacks in [false, true]:
		for guess in ["even", "odd"]:
			_test_crystal_counter(crystal_attacks, guess)
			_test_crystal_fort(crystal_attacks, guess)
	_test_fort_queue()


func _test_crystal_counter(crystal_attacks: bool, guess: String) -> void:
	var game := _make_game()
	var attacker := game.add_unit(1, Vector2i.ZERO).configure("cmd", 3, 2, 2)
	var defender := game.add_unit(2, Vector2i(0, 1)).configure("cmd", 3, 0, 5)
	defender.with_ability("counterattack_if_defended_in_melee")
	var crystal: Unit = defender if crystal_attacks else attacker
	crystal.with_ability("crystal_gamble")
	game.activate(attacker)
	game.dice.force([1, 4, 4, 2], ["white"])
	game.declare_attack(attacker, defender, false, false, false, "" if crystal_attacks else "odd")
	game.resolve_attack("even" if crystal_attacks else "")
	_check("контрудар ждёт нового выбора Кристалла до броска",
		game.pending_response_unit() == crystal and game.dice.forced_rolls.size() == 2
		and (game.pending_crystal_attack() != null) == crystal_attacks)
	var blow := game.resolve_attack(guess)
	var bonus := 2 if guess == "even" else 0
	_check("контрудар: чётность %s действует только в текущей роли" % guess,
		blow.get("kind") == "counterattack" and blow["damage"] == 4 + (bonus if crystal_attacks else 0)
		and blow["defense"] == 4 + (0 if crystal_attacks else bonus)
		and game.pending_response_unit() == null)


func _test_crystal_fort(crystal_attacks: bool, guess: String) -> void:
	var game := _make_game()
	var guard := game.add_unit(2, Vector2i(1, 0)).configure("cmd", 3, 2, 2)
	var mover := game.add_unit(1, Vector2i(0, 1)).configure("pawn", 3, 0, 1)
	var crystal: Unit = guard if crystal_attacks else mover
	crystal.with_ability("crystal_gamble")
	game.board.set_terrain(guard.coord, Board.TERRAIN_FORT)
	game.dice.force([4, 2], ["white"])
	_check("движение завершилось на соседней клетке", game.move_unit(mover, Vector2i.ZERO))
	_check("укрепление ждёт выбора Кристалла до броска",
		game.pending_response_unit() == crystal and game.dice.forced_rolls.size() == 2
		and (game.pending_crystal_attack() != null) == crystal_attacks)
	var blow := game.resolve_attack(guess)
	var bonus := 2 if guess == "even" else 0
	_check("укрепление: чётность %s действует только в текущей роли" % guess,
		blow.get("kind") == "fort" and blow["damage"] == 6 + (bonus if crystal_attacks else 0)
		and blow["defense"] == 3 + (0 if crystal_attacks else bonus)
		and game.last_fort_reactions.size() == 1 and not guard.activated and not guard.attacked)


func _test_fort_queue() -> void:
	var game := _make_game()
	var mover := game.add_unit(1, Vector2i(0, 1)).configure("pawn", 3, 0, 1).with_ability("crystal_gamble")
	var first := game.add_unit(2, Vector2i(1, 0)).configure("cmd", 3, 0, 0).with_ability("crystal_gamble")
	var second := game.add_unit(2, Vector2i(1, -1)).configure("cmd", 3, 0, 0)
	game.board.set_terrain(first.coord, Board.TERRAIN_FORT)
	game.board.set_terrain(second.coord, Board.TERRAIN_FORT)
	game.dice.force([2, 4, 1, 4])
	game.move_unit(mover, Vector2i.ZERO)
	var ready := game.pending_response_unit() == first
	var intermediate := game.resolve_attack("even")
	_check("выборы атаки и защиты идут по очереди до обоих бросков", ready and intermediate.is_empty()
		and game.pending_response_unit() == mover and game.dice.forced_rolls.size() == 4)
	game.resolve_attack("even")
	_check("второе укрепление ждёт отдельный выбор защиты", game.pending_response_unit() == mover
		and game.last_fort_reactions.size() == 1 and game.dice.forced_rolls.size() == 2)
	game.resolve_attack("odd")
	_check("порядок двух укреплений сохранён", game.pending_response_unit() == null
		and game.last_fort_reactions.size() == 2 and game.last_fort_reactions[0]["attacker"] == first
		and game.last_fort_reactions[1]["attacker"] == second)


func _test_crystal_barricade() -> void:
	var game := _make_game()
	var crystal := game.add_unit(1, Vector2i.ZERO).configure("cmd", 3, 2, 2).with_ability("crystal_gamble")
	var target := Vector2i(0, 1)
	game.board.barricade_objects[target] = 2
	game.activate(crystal)
	game.dice.force([3])
	var missing := game.attack_barricade(crystal, target)
	_check("баррикада: Кристалл выбирает чётность до броска",
		not missing["destroyed"] and not crystal.attacked and game.dice.forced_rolls.size() == 1)
	var blow := game.attack_barricade(crystal, target, "odd")
	_check("баррикада рушится, верная догадка увеличивает урон",
		blow["destroyed"] and blow.get("damage", 0) == 7)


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
	_test_explosion_cocoon_at(Vector2i(2, 1), true)


func _test_explosion_destroys_cocoon_and_victim() -> void:
	_test_explosion_cocoon_at(Vector2i(1, 0), false)


func _test_explosion_cocoon_at(cell: Vector2i, expect_copy: bool) -> void:
	var game := _make_game(3)
	game.factions[3] = "infected"
	var attacker := game.add_unit(1, Vector2i.ZERO).configure("commander", 3, 2, 2)
	attacker.with_ability("explosion")
	game.activate(attacker)
	var primary := game.add_unit(2, Vector2i(0, 1))
	primary.wounded = true
	var secondary := game.add_unit(3, Vector2i(1, 1))
	secondary.wounded = true
	game.current_player = 3
	_check("Заражённые выставили кокон", game.place_cocoon(3, cell)["ok"])
	game.current_player = 1
	game.dice.force([4, 1])
	game.attack(attacker, primary)
	var replica := game.unit_at(cell)
	_check("исходная фигура погибла от побочного урона", game.graveyard.has(secondary))
	if expect_copy:
		_check("кокон вне зоны Взрыва создал здоровую копию",
			replica != null and replica != secondary and not replica.wounded and game.cocoon.is_empty())
	else:
		_check("кокон и фигура погибли одновременно, копии нет", replica == null and game.cocoon.is_empty())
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


func _test_copy_defends_from_blast(boost_armor: bool) -> void:
	var game := _make_game()
	game.factions[2] = "infected"
	var attacker := game.add_unit(1, Vector2i.ZERO).configure("commander", 3, 2, 2)
	attacker.with_ability("explosion")
	game.activate(attacker)
	var primary := game.add_unit(2, Vector2i(0, 1)).configure("pawn", 2, 0, 1)
	primary.wounded = true
	var cell := Vector2i(1, 0)
	game.current_player = 2
	game.place_cocoon(2, cell)
	game.current_player = 1
	game.dice.force([4, 1, 4], ["white"])
	var primary_blow := game.attack(attacker, primary)
	var copy := game.unit_at(cell)
	_check("прямой удар сначала создал копию", primary_blow["killed"] and copy != null and not copy.wounded)
	_check("копия ждёт ответа биомассой до броска", game.pending_defender() == copy and game.dice.forced_rolls.size() == 1)
	if game.pending_defender() != copy or copy == null:
		return
	if boost_armor:
		var boost := game.defend_with_biomass(copy)
		_check("копия тратит одну биомассу", boost["ok"] and game.biomass_of(2) == Game.BIOMASS_PER_LOSS - 1)
	var wave := game.resolve_attack()
	_check("Взрыв повторяет урон атаки", wave["damage"] == primary_blow["damage"])
	if boost_armor:
		_check("после усиления копия выдержала Взрыв", wave["defense"] == 6 and not wave["hit"] and not copy.wounded)
	else:
		_check("при пропуске защиты копия может быть ранена",
			wave["defense"] == 5 and wave["hit"] and copy.wounded and game.biomass_of(2) == Game.BIOMASS_PER_LOSS)

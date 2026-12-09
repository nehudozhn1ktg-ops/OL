extends RefCounted
class_name Game

const MIN_ATTACK_DAMAGE := 1
const ICE_LANCE_DAMAGE := 4

## Партия по правилам 0.7.1.
##
## Ход: активируются две фигуры (движение + атака), остальные только двигаются.
## Бой: D4 + бонус урона против D4 + броня + террейн + ауры.
## Проигрыш в защите: монета — белая сторона ранит, чёрная убивает.
## Раненая фигура при следующем проигрыше погибает без монеты.

const MAX_ACTIVATIONS := 2
const FLAG_POINTS := 3
const WIN_POINTS_FFA := 8
const WIN_POINTS_TEAM := 16

## Биомасса заражённых: шкала на фракционном листе 0–6, в начале матча — максимум.
const BIOMASS_MAX := 6
const BIOMASS_DAMAGE_COST := 1
const BIOMASS_RANGE_COST := 2
const BIOMASS_MOVE_COST := 1
const BIOMASS_ARMOR_COST := 1
## +2 биомассы за каждую свою уничтоженную фигуру, +1 за уничтоженного противника.
const BIOMASS_PER_LOSS := 2
const BIOMASS_PER_KILL := 1

## Эссенция нежити: старт 1, максимум 4, +1 за убитого противника.
const ESSENCE_MAX := 4
const ESSENCE_START := 1
const ESSENCE_PER_KILL := 1

## Энергия природы эльфов: 2 фишки на фракционном листе, без пополнения.
const ENERGY_START := 2

## Баррикады людей: 4 фишки, без пополнения.
const BARRICADE_START := 4

## Цены заклинаний Некроманта (ADR-012, патч 7): пешка — 2, командир — 3,
## уничтожение чужой пешки/командира — 4.
const ESSENCE_SUMMON_PAWN := 2
const ESSENCE_SUMMON_COMMANDER := 3
const ESSENCE_RESURRECT_PAWN := 2
const ESSENCE_RESURRECT_COMMANDER := 3
const ESSENCE_SLAY := 4

## Бонусы защиты от террейна (легенда карт).
const TERRAIN_DEFENSE := {
	Board.TERRAIN_FOREST: 1,
	Board.TERRAIN_FORT: 1,
}

var board: Board
var dice: Dice
var units: Array[Unit] = []
var current_player: int = 1
## Число игроков в партии (2 — дуэль, 4 — FFA). Задаётся в setup().
var player_count: int = 2
var turn_number: int = 1
var round_number: int = 1
var is_day: bool = true
var scores: Dictionary = {1: 0, 2: 0, 3: 0, 4: 0}

var points_collected_last: int = 0

## Реакции укрепления после последнего движения (ADR-002): список ударов.
var last_fort_reactions: Array[Dictionary] = []
var _fort_reactors: Array[Unit] = []
var _fort_mover: Unit

## Флаги: coord -> владелец. Террейн «флаг» один для всех, поэтому владелец
## хранится отдельно от подложки карты.
var flags: Dictionary = {}
## Биомасса заражённых по игрокам (0–6). Начисляется за бои, тратится на усиления.
var biomass: Dictionary = {}
## Победитель партии: 0 — игра идёт, иначе id победившего игрока.
var winner: int = 0
## Фракции по игрокам: player -> id фракции ("undead", "infected", ...).
var factions: Dictionary = {}
## Эссенция нежити по игрокам (0–4).
var essence: Dictionary = {}
## Энергия природы эльфов (0–2) и +1 активация в текущий ход (сбрасывается в начале хода).
var energy: Dictionary = {}
var extra_activations: Dictionary = {}
## Урна душ нежити: одноразовая фишка — до конца хода эссенция на максимуме.
var urn_used: Dictionary = {}
var urn_active: Dictionary = {}
var essence_at_turn_start: int = 0
## Баррикады людей: player -> остаток фишек (0–4).
var barricades: Dictionary = {}
## Кокон заражённых: player -> клетка кокона (возрождение первой погибшей).
var cocoon: Dictionary = {}
## Кто уже выставил свою единственную фишку в этой партии.
var cocoon_used: Dictionary = {}
## Магический щит Эфиральда: player -> остаток щитов (0–3).
var shield: Dictionary = {}
var _shield_used_this_turn := false
## Погибшие фигуры — для воскрешения Некромантом (ADR-012).
var graveyard: Array[Unit] = []
## Призываемые фигуры: player -> {unit_id: Dictionary (данные фракционного листа)}.
var summon_defs: Dictionary = {}
## Слияния Эфиральда: player -> {fusion_id: Dictionary}.
var fusion_defs: Dictionary = {}
var starting_fusion_player: int = 0
var _starting_fusion_offered: bool = false
var _merged_elementals: Array[Unit] = []
## Отложенная атака (двухфазный бой, ADR-015): объявление → (ответ защитника) → бросок.
## Ключи: attacker, defender, extra_damage, min_attack. Пусто — атаки не объявлено.
var pending_attack: Dictionary = {}
var artifact_effects: Array[int] = []
var _acting_unit: Unit
var _removed_activations: Dictionary = {}


func setup(board_: Board, dice_: Dice = null, player_count_: int = 2) -> void:
	board = board_
	dice = dice_ if dice_ != null else Dice.new()
	player_count = maxi(1, player_count_)
	units.clear()
	current_player = 1
	turn_number = 1
	round_number = 1
	is_day = true
	scores = {1: 0, 2: 0, 3: 0, 4: 0}
	flags.clear()
	last_fort_reactions.clear()
	_fort_reactors.clear()
	_fort_mover = null
	biomass.clear()
	essence.clear()
	energy.clear()
	extra_activations.clear()
	urn_used.clear()
	urn_active.clear()
	barricades.clear()
	cocoon.clear()
	cocoon_used.clear()
	shield.clear()
	graveyard.clear()
	summon_defs.clear()
	fusion_defs.clear()
	starting_fusion_player = 0
	_starting_fusion_offered = false
	_merged_elementals.clear()
	pending_attack.clear()
	artifact_effects.clear()
	winner = 0
	begin_turn()


func add_unit(owner: int, at: Vector2i, water_walk: bool = false) -> Unit:
	var unit := Unit.new(owner, at, water_walk)
	units.append(unit)
	return unit


func add_unit_from_data(owner: int, at: Vector2i, data: Dictionary) -> Unit:
	var unit := Unit.from_data(owner, at, data)
	units.append(unit)
	return unit


## Расставить отряд на клетках лагеря (соседях флага) в случайном порядке.
## Канон: фигуры — на клетках «лагерь» рядом с флагом, какая фигура на какой
## клетке — случайно. Число клеток берётся по размеру отряда (не всегда 6).
func place_roster(player: int, anchor: Vector2i, roster: Array) -> Array[Unit]:
	var spots := board.deployment_cells(anchor, roster.size())
	var order := roster.duplicate()
	order.shuffle()
	var placed: Array[Unit] = []
	for i in mini(spots.size(), order.size()):
		placed.append(add_unit_from_data(player, spots[i], order[i]))
	return placed


func unit_at(coord: Vector2i) -> Unit:
	for unit in units:
		if unit.coord == coord:
			return unit
	return null


# --- Взаимодействия: свойства объектов дают числа ---------------------------

## Бонус защиты от террейна. Патч 7: лес защищает только от атаки с соседней
## клетки — дальний выстрел в лес бонуса не получает. Дерево (tree_bark):
## трава для этой фигуры считается лесом.
func terrain_defense_bonus(unit: Unit, distance: int = 1) -> int:
	var terrain: int = board.terrain_at(unit.coord)
	if unit.abilities.has("tree_bark") and terrain == Board.TERRAIN_GRASS:
		terrain = Board.TERRAIN_FOREST
	if terrain == Board.TERRAIN_FOREST and distance > 1:
		return 0
	return int(TERRAIN_DEFENSE.get(terrain, 0))


## Аура «командир»: союзники в радиусе 1 получают +1 к защите.
func aura_defense_bonus(unit: Unit) -> int:
	var bonus := 0
	for other in units:
		if other == unit or other.owner != unit.owner:
			continue
		if other.abilities.has("commander") and board.distance(other.coord, unit.coord) <= 1:
			bonus += 1
	return bonus


func defense_bonus(unit: Unit, distance: int = 1) -> int:
	var bonus: int = unit.armor + terrain_defense_bonus(unit, distance) + aura_defense_bonus(unit)
	bonus += lianor_terrain_bonus(unit, Board.TERRAIN_FOREST)
	if unit.abilities.has("earth_armor_bonus") or _has_elemental_ability(unit, "earth_armor_bonus"):
		bonus += 1
	return bonus


## Дальность атаки фигуры в клетках (1 — только соседняя).
func attack_range(unit: Unit) -> int:
	if unit.abilities.has("melee_attack_only"):
		return 1
	var r: int = maxi(1, unit.range)
	if unit.abilities.has("bolt_range_bonus") or _has_elemental_ability(unit, "bolt_range_bonus"):
		r += 1
	return r


func attack_bonus(unit: Unit) -> int:
	var bonus: int = unit.damage + unit.castle_damage_bonus + lianor_terrain_bonus(unit, Board.TERRAIN_FORT)
	bonus += grove_forest_attack_bonus(unit)
	if unit.abilities.has("fire_damage_bonus") or _has_elemental_ability(unit, "fire_damage_bonus"):
		bonus += 1
	return bonus


func grove_forest_attack_bonus(unit: Unit) -> int:
	return int(_has_grove_artifact(unit.owner) and board.terrain_at(unit.coord) == Board.TERRAIN_FOREST)


func _has_grove_artifact(player: int) -> bool:
	return factions.get(player) == "elves" and has_artifact_effect(player)


## Пула передвижения фигуры с учётом пассивок (Вода +1).
func move_value(unit: Unit) -> int:
	var v: int = unit.mp_left + lianor_terrain_bonus(unit, Board.TERRAIN_GRASS) + int(unit.essence_surged and not unit.moved)
	if unit.abilities.has("water_move_bonus") or _has_elemental_ability(unit, "water_move_bonus"):
		v += 1
	return v


## Личный бонус Лианора зависит от клетки, на которой он сейчас стоит.
func lianor_terrain_bonus(unit: Unit, terrain: int) -> int:
	return int(unit.abilities.has("stationary_terrain_bonus") and board.terrain_at(unit.coord) == terrain)


## Есть ли среди живых элементалей владельца такой с пассивкой (для Архимага).
func _has_elemental_ability(unit: Unit, ability: String) -> bool:
	if not unit.abilities.has("heart_of_elements"):
		return false
	for u in units:
		if u.owner == unit.owner and u.elemental and u.abilities.has(ability):
			return true
	return false


# --- Активация фигур --------------------------------------------------------

func activated_count(player: int) -> int:
	var count := int(_removed_activations.get(player, 0))
	for unit in units:
		if unit.owner == player and unit.activated:
			count += 1
	return count


func _can_use_unit(unit: Unit) -> Dictionary:
	if starting_fusion_player != 0:
		return {"ok": false, "reason": "сначала завершите предстартовое слияние"}
	if unit.owner != current_player:
		return {"ok": false, "reason": "сейчас ход другого игрока"}
	if unit.turn_finished:
		return {"ok": false, "reason": "фигура уже закончила свой ход"}
	return {"ok": true, "reason": ""}


func _start_unit_action(unit: Unit) -> void:
	if _acting_unit != null and _acting_unit != unit and _acting_unit.owner == unit.owner:
		_acting_unit.turn_finished = true
	_acting_unit = unit


func can_activate(unit: Unit) -> Dictionary:
	var turn := _can_use_unit(unit)
	if not turn["ok"]:
		return turn
	if unit.activated:
		return {"ok": false, "reason": "фигура уже активирована"}
	var limit: int = MAX_ACTIVATIONS + int(extra_activations.get(current_player, 0))
	if activated_count(current_player) >= limit:
		return {"ok": false, "reason": "на этот ход уже активированы %d фигуры" % limit}
	return {"ok": true, "reason": ""}


func activate(unit: Unit) -> bool:
	if not can_activate(unit)["ok"]:
		return false
	_start_unit_action(unit)
	unit.activated = true
	return true


# --- Передвижение -----------------------------------------------------------

func can_move(unit: Unit, to: Vector2i, extra_move: int = 0) -> Dictionary:
	var turn := _can_use_unit(unit)
	if not turn["ok"]:
		return turn
	if unit.moved:
		return {"ok": false, "reason": "эта фигура уже двигалась"}
	if not board.has_cell(to):
		return {"ok": false, "reason": "за пределами поля"}
	if has_cocoon(to):
		return {"ok": false, "reason": "клетку занимает кокон"}
	var step: int = move_value(unit) + extra_move
	if board.distance(unit.coord, to) > step and not _has_grove_artifact(unit.owner):
		return {"ok": false, "reason": "дальше, чем позволяет передвижение (%d)" % step}
	if not reachable(unit, extra_move).has(to):
		return {"ok": false, "reason": "нет пути: мешают фигуры, вода или край поля"}
	return {"ok": true, "reason": ""}


## Клетки, куда фигура может дойти за свой ход (BFS по проходимости и занятости).
func reachable(unit: Unit, extra_move: int = 0) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	if unit.owner != current_player or unit.turn_finished or unit.moved:
		return result
	var step: int = move_value(unit) + extra_move
	var seen := {unit.coord: 0}
	var cocoon_cells := cocoon.values()
	var queue: Array = [[unit.coord, 0]]
	var forest_links_added := not _has_grove_artifact(unit.owner)
	while not queue.is_empty():
		var entry: Array = queue.pop_front()
		var current: Vector2i = entry[0]
		var dist: int = entry[1]
		if dist >= step:
			continue
		var next_cells := board.neighbors(current)
		# BFS дошёл до ближайшего леса. Из него любой свободный лес стоит один шаг.
		if not forest_links_added and board.terrain_at(current) == Board.TERRAIN_FOREST:
			forest_links_added = true
			for cell: Vector2i in board.cells:
				if board.terrain_at(cell) == Board.TERRAIN_FOREST:
					next_cells.append(cell)
		for next in next_cells:
			if seen.has(next):
				continue
			if cocoon_cells.has(next) or not board.is_passable(next, unit.traits()):
				continue
			if unit_at(next) != null and not unit.abilities.has("air_phase"):
				continue
			seen[next] = dist + 1
			result.append(next)
			queue.append([next, dist + 1])
	return result


func move_unit(unit: Unit, to: Vector2i, extra_move: int = 0) -> bool:
	if not can_move(unit, to, extra_move)["ok"]:
		return false
	_start_unit_action(unit)
	unit.coord = to
	unit.moved = true
	unit.mp_left = 0
	_resolve_fort_reactions(unit)
	return true


## Движение с усилением биомассой: 1 биомасса = +1 клетка (на 1 или 2).
func move_with_biomass(unit: Unit, to: Vector2i, extra_move: int) -> Dictionary:
	var extra: int = maxi(0, extra_move)
	if extra > 2 + biomass_artifact_bonus(unit.owner):
		return {"ok": false, "reason": "превышен предел усиления движения"}
	var verdict := can_move(unit, to, extra)
	if not verdict["ok"]:
		return verdict
	var cost := BIOMASS_MOVE_COST * extra
	if biomass_of(unit.owner) < cost:
		return {"ok": false,
			"reason": "не хватает биомассы: нужно %d, есть %d" % [cost, biomass_of(unit.owner)]}
	spend_biomass(unit.owner, cost)
	move_unit(unit, to, extra)
	return {"ok": true, "reason": "передвижение +%d за %d биомассы" % [extra, cost]}


# --- Обмен (Линдвурм, ADR-010) ----------------------------------------------

## Обмен местами с другой своей фигурой: стоит 2 передвижения, повторяется,
## пока хватает пула. Цель — любая своя фигура, любое расстояние.
func can_swap(unit: Unit, target: Unit) -> Dictionary:
	var turn := _can_use_unit(unit)
	if not turn["ok"]:
		return turn
	if target == null or not units.has(target):
		return {"ok": false, "reason": "нет такой фигуры"}
	if target == unit:
		return {"ok": false, "reason": "нельзя меняться с собой"}
	if target.owner != unit.owner:
		return {"ok": false, "reason": "меняться можно только со своей фигурой"}
	if unit.moved:
		return {"ok": false, "reason": "фигура уже потратила движение"}
	if unit.mp_left < 2:
		return {"ok": false, "reason": "не хватает передвижения: нужно 2, есть %d" % unit.mp_left}
	if not unit.abilities.has("swap_places_with_any_figure"):
		return {"ok": false, "reason": "эта фигура не умеет обмениваться"}
	return {"ok": true, "reason": ""}


## Обмен координатами, тратит 2 MP. Не помечает фигуру «сдвинутой» — она может
## обменяться ещё раз или дойти остатком пула.
func swap(unit: Unit, target: Unit) -> Dictionary:
	var verdict := can_swap(unit, target)
	if not verdict["ok"]:
		return verdict
	_start_unit_action(unit)
	var a := unit.coord
	unit.coord = target.coord
	target.coord = a
	unit.mp_left -= 2
	return {"ok": true, "reason": "обмен выполнен (осталось %d передвижения)" % unit.mp_left}


# --- Рокировка (люди, патч 7) ------------------------------------------------

func castle_range(player: int) -> int:
	return 2 if factions.get(player) == "people" and has_artifact_effect(player) else 1


## Активная рокировка: фигура меняется местами со своей в пределах дальности.
## Раз за ход фигуры, не заменяет атаку/передвижение, доступна только людям.
func can_castle(unit: Unit, target: Unit) -> Dictionary:
	var turn := _can_use_unit(unit)
	if not turn["ok"]:
		return turn
	if str(factions.get(unit.owner, "")) != "people":
		return {"ok": false, "reason": "рокировка доступна только Ордену креста"}
	if not unit.activated:
		var activation := can_activate(unit)
		if not activation["ok"]:
			return activation
	if unit.castled:
		return {"ok": false, "reason": "эта фигура уже рокировалась в этот ход"}
	if target == null or not units.has(target):
		return {"ok": false, "reason": "нет такой фигуры"}
	if target == unit:
		return {"ok": false, "reason": "нельзя меняться с собой"}
	if target.owner != unit.owner:
		return {"ok": false, "reason": "рокировка только со своей фигурой"}
	var reach := castle_range(unit.owner)
	var distance := board.distance(unit.coord, target.coord)
	if distance < 1 or distance > reach:
		return {"ok": false, "reason": "цель вне дальности рокировки (%d кл.)" % reach}
	return {"ok": true, "reason": ""}


func castle(unit: Unit, target: Unit) -> Dictionary:
	var verdict := can_castle(unit, target)
	if not verdict["ok"]:
		return verdict
	if not unit.activated:
		activate(unit)
	var a := unit.coord
	unit.coord = target.coord
	target.coord = a
	unit.castled = true
	if has_artifact_effect(unit.owner):
		unit.castle_damage_bonus = 1
	return {"ok": true, "reason": "рокировка выполнена"}


## Защитная рокировка: можно ли атакуемую фигуру поменять местами со своей
## до броска (атака перенаправится).
func can_castle_defense(defender: Unit) -> bool:
	return not castle_defense_targets(defender).is_empty()


func castle_defense_targets(defender: Unit) -> Array[Unit]:
	var targets: Array[Unit] = []
	if pending_attack.is_empty() or pending_attack["defender"] != defender:
		return targets
	if pending_attack.has("reaction") or pending_attack.get("castle_applied", false):
		return targets
	if str(factions.get(defender.owner, "")) != "people":
		return targets
	var reach := castle_range(defender.owner)
	for unit in units:
		if unit.owner != defender.owner or unit == defender:
			continue
		if board.distance(unit.coord, defender.coord) <= reach:
			targets.append(unit)
	return targets


func castle_defense(defender: Unit, target: Unit) -> Dictionary:
	if not castle_defense_targets(defender).has(target):
		return {"ok": false, "reason": "выберите союзника в пределах дальности защитной рокировки"}
	var a := defender.coord
	defender.coord = target.coord
	target.coord = a
	pending_attack["defender"] = target
	pending_attack["castle_applied"] = true
	if has_artifact_effect(defender.owner):
		target.armor_boost += 1
	return {"ok": true, "reason": "защитная рокировка: атака перенаправлена"}


# --- Слияние Эфиральда --------------------------------------------------------

## Элементаль, ещё не слитый (участвует в слиянии).
func _is_elemental(unit: Unit) -> bool:
	return unit != null and unit.elemental and not unit.fusion


## По паре элементалей — id их слияния (или пусто).
func _fusion_for(a: Unit, b: Unit) -> String:
	var defs: Dictionary = fusion_defs.get(a.owner, {})
	for fusion_id in defs.keys():
		var elements: Array = defs[fusion_id].get("elements", [])
		if elements.size() != 2:
			continue
		var e0: String = str(elements[0])
		var e1: String = str(elements[1])
		if (e0 == a.unit_id and e1 == b.unit_id) or (e0 == b.unit_id and e1 == a.unit_id):
			return str(fusion_id)
	return ""


## Открыть необязательное слияние Эфиральда до первого хода.
func prepare_starting_fusion() -> void:
	if _starting_fusion_offered:
		return
	_starting_fusion_offered = true
	for player in factions:
		if factions[player] != "elemental":
			continue
		var roster := units_of(int(player))
		for unit in roster:
			if not _is_elemental(unit):
				continue
			for target in roster:
				if _is_elemental(target) and unit != target and _fusion_for(unit, target) != "":
					starting_fusion_player = int(player)
					return


func _can_starting_fuse(unit: Unit, target: Unit) -> bool:
	return starting_fusion_player != 0 and _is_elemental(unit) and _is_elemental(target) 		and unit != target and unit.owner == starting_fusion_player and target.owner == unit.owner 		and units.has(unit) and units.has(target) and _fusion_for(unit, target) != ""


func starting_fusion(unit: Unit, target: Unit) -> Dictionary:
	if not _can_starting_fuse(unit, target):
		return {"ok": false, "reason": "выберите двух своих базовых элементалей"}
	starting_fusion_player = 0
	return _merge_elementals(unit, target)


func skip_starting_fusion(player: int) -> bool:
	if starting_fusion_player == 0 or player != starting_fusion_player:
		return false
	starting_fusion_player = 0
	return true


func can_fuse(unit: Unit, target: Unit, require_activation: bool = true) -> Dictionary:
	if not units.has(unit) or not units.has(target) or winner > 0 or not pending_attack.is_empty():
		return {"ok": false, "reason": "нет доступной пары для слияния"}
	var turn := _can_use_unit(unit)
	if not turn["ok"]:
		return turn
	if str(factions.get(unit.owner, "")) != "elemental":
		return {"ok": false, "reason": "слияние доступно только Эфиральду"}
	if require_activation and not unit.activated:
		return {"ok": false, "reason": "фигура не активирована"}
	if not unit.activated:
		var activation := can_activate(unit)
		if not activation["ok"]:
			return activation
	if unit.attacked or unit.acted:
		return {"ok": false, "reason": "фигура уже атаковала или выполнила действие"}
	if target == unit or target.owner != unit.owner:
		return {"ok": false, "reason": "выберите другую свою фигуру"}
	if board.distance(unit.coord, target.coord) != 1:
		return {"ok": false, "reason": "фигуры должны быть соседними"}
	if unit.fusion and target.fusion:
		if _fallen_archmage(unit.owner) == null:
			return {"ok": false, "reason": "для восстановления нужен павший Архимаг"}
		return {"ok": true, "reason": ""}
	if not _is_elemental(unit) or not _is_elemental(target):
		return {"ok": false, "reason": "выберите двух элементалей или два готовых слияния"}
	if _fusion_for(unit, target) == "":
		return {"ok": false, "reason": "нет слияния для этой пары"}
	return {"ok": true, "reason": ""}


func _fallen_archmage(player: int) -> Unit:
	for unit in units:
		if unit.owner == player and unit.abilities.has("heart_of_elements"):
			return null
	for fallen in graveyard:
		if fallen.owner == player and fallen.abilities.has("heart_of_elements"):
			return fallen
	return null


## Слить двух соседних элементалей или вернуть Архимага на клетку цели.
func fuse(unit: Unit, target: Unit, activate_if_needed: bool = false) -> Dictionary:
	var verdict := can_fuse(unit, target, not activate_if_needed)
	if not verdict["ok"]:
		return verdict
	var cell := target.coord
	var owner := unit.owner
	var archmage := _fallen_archmage(owner) if unit.fusion else null
	if not unit.activated:
		activate(unit)
	unit.acted = true
	if archmage != null:
		_detach_unit(unit)
		_detach_unit(target)
		graveyard.erase(archmage)
		archmage.coord = cell
		archmage.reset_turn_state()
		archmage.wounded = false
		archmage.shield = false
		archmage.armor_boost = 0
		units.append(archmage)
		return {"ok": true, "reason": "Архимаг восстановлен."}
	return _merge_elementals(unit, target)


func _merge_elementals(unit: Unit, target: Unit) -> Dictionary:
	var fusion_id := _fusion_for(unit, target)
	var def: Dictionary = fusion_defs[unit.owner][fusion_id]
	var cell := target.coord
	_merged_elementals.append(unit)
	_merged_elementals.append(target)
	_detach_unit(unit)
	_detach_unit(target)
	var fusion_unit := add_unit_from_data(unit.owner, cell, def)
	fusion_unit.no_wound = true
	fusion_unit.fusion = true
	return {"ok": true, "reason": "Слияние «%s» создано." % str(def.get("name", fusion_id))}


func fusion_targets(unit: Unit) -> Array:
	var targets: Array = []
	if starting_fusion_player != 0:
		if _is_elemental(unit) and unit.owner == starting_fusion_player:
			for target in units_of(starting_fusion_player):
				if _can_starting_fuse(unit, target):
					targets.append([target.coord.x, target.coord.y])
		return targets
	if unit == null or not (_is_elemental(unit) or unit.fusion) or unit.owner != current_player or winner > 0:
		return targets
	for cell in board.neighbors(unit.coord):
		if can_fuse(unit, unit_at(cell), false)["ok"]:
			targets.append([cell.x, cell.y])
	return targets


## Телепортация Лавы на расстояние своего передвижения (патч 7).
func can_teleport(unit: Unit, to: Vector2i, require_activation: bool = true) -> Dictionary:
	if not units.has(unit) or winner > 0 or not pending_attack.is_empty():
		return {"ok": false, "reason": "телепортация сейчас недоступна"}
	var turn := _can_use_unit(unit)
	if not turn["ok"]:
		return turn
	if not unit.abilities.has("lava_teleport"):
		return {"ok": false, "reason": "телепортация доступна только Лаве"}
	if not unit.activated:
		if require_activation:
			return {"ok": false, "reason": "фигура не активирована"}
		var activation := can_activate(unit)
		if not activation["ok"]:
			return activation
	if unit.attacked or unit.acted:
		return {"ok": false, "reason": "фигура уже атаковала или выполнила действие"}
	if not board.has_cell(to):
		return {"ok": false, "reason": "за пределами поля"}
	if unit_at(to) != null or has_cocoon(to):
		return {"ok": false, "reason": "клетка занята"}
	if not board.is_passable(to):
		return {"ok": false, "reason": "клетка непроходима"}
	var dist: int = board.distance(unit.coord, to)
	if dist > unit.move:
		return {"ok": false, "reason": "дальше, чем позволяет передвижение"}
	return {"ok": true, "reason": ""}


func teleport(unit: Unit, to: Vector2i, activate_if_needed: bool = false) -> Dictionary:
	var verdict := can_teleport(unit, to, not activate_if_needed)
	if not verdict["ok"]:
		return verdict
	if not unit.activated:
		activate(unit)
	unit.coord = to
	unit.acted = true
	return {"ok": true, "reason": "Лава телепортировалась."}


func teleport_targets(unit: Unit) -> Array:
	var targets: Array = []
	if unit == null or not unit.abilities.has("lava_teleport"):
		return targets
	for cell in board.within_radius(unit.coord, unit.move):
		if can_teleport(unit, cell, false)["ok"]:
			targets.append([cell.x, cell.y])
	return targets


## Магнетизм после своего движения может один раз притянуть союзника (ADR-033).
func _can_use_magnetism(unit: Unit) -> Dictionary:
	if not units.has(unit) or not unit.abilities.has("magnet_pull"):
		return {"ok": false, "reason": "притяжение доступно только Магнетизму"}
	if winner != 0 or not pending_attack.is_empty():
		return {"ok": false, "reason": "притяжение сейчас недоступно"}
	var turn := _can_use_unit(unit)
	if not turn["ok"]:
		return turn
	if not unit.moved:
		return {"ok": false, "reason": "сначала передвиньте Магнетизм"}
	if unit.magnet_pull_used:
		return {"ok": false, "reason": "притяжение после этого движения уже использовано"}
	return {"ok": true, "reason": ""}


func _is_magnetism_ally(unit: Unit, target: Unit) -> bool:
	return units.has(target) and target != unit and target.owner == unit.owner 		and target.kind in ["pawn", "commander"]


func _is_magnetism_cell(unit: Unit, to: Vector2i) -> bool:
	return board.distance(unit.coord, to) == 1 and board.is_passable(to) 		and unit_at(to) == null and not has_cocoon(to)


func can_pull_ally(unit: Unit, target: Unit, to: Vector2i) -> Dictionary:
	var verdict := _can_use_magnetism(unit)
	if not verdict["ok"]:
		return verdict
	if not _is_magnetism_ally(unit, target):
		return {"ok": false, "reason": "выберите свою пешку или командира"}
	if not _is_magnetism_cell(unit, to):
		return {"ok": false, "reason": "выберите свободную соседнюю клетку у Магнетизма"}
	return {"ok": true, "reason": ""}


func magnetism_options(unit: Unit) -> Dictionary:
	if not _can_use_magnetism(unit)["ok"]:
		return {}
	var allies := []
	for target in units_of(unit.owner):
		if _is_magnetism_ally(unit, target):
			allies.append([target.coord.x, target.coord.y])
	var targets := []
	for cell in board.neighbors(unit.coord):
		if _is_magnetism_cell(unit, cell):
			targets.append([cell.x, cell.y])
	if allies.is_empty() or targets.is_empty():
		return {}
	return {"allies": allies, "targets": targets}


func pull_ally(unit: Unit, target: Unit, to: Vector2i) -> Dictionary:
	var verdict := can_pull_ally(unit, target, to)
	if not verdict["ok"]:
		return verdict
	unit.magnet_pull_used = true
	target.coord = to
	var reactions := _resolve_fort_reactions(target)
	var reason := "Фигура притянута."
	if not units.has(target):
		reason = "Притянутая фигура погибла от реакции укрепления."
	elif not reactions.is_empty():
		reason += " Сработала реакция укрепления."
	return {"ok": true, "reason": reason}


# --- Бой --------------------------------------------------------------------

func _can_spend_attack(attacker: Unit, require_activation: bool) -> Dictionary:
	var turn := _can_use_unit(attacker)
	if not turn["ok"]:
		return turn
	if require_activation and not attacker.activated:
		return {"ok": false, "reason": "фигура не активирована: она может только двигаться"}
	if not attacker.can_attack:
		return {"ok": false, "reason": "эта фигура не может атаковать"}
	if attacker.attacked:
		return {"ok": false, "reason": "эта фигура уже атаковала"}
	if attacker.acted and not attacker.abilities.has("heart_of_elements"):
		return {"ok": false, "reason": "фигура уже потратила действие (атака или действие)"}
	return {"ok": true, "reason": ""}


func can_attack(attacker: Unit, defender: Unit, extra_range: int = 0, require_activation: bool = true) -> Dictionary:
	var verdict := _can_spend_attack(attacker, require_activation)
	if not verdict["ok"]:
		return verdict
	if attacker.owner == defender.owner:
		return {"ok": false, "reason": "своих не атакуют"}
	var reach: int = attack_range(attacker)
	if not attacker.abilities.has("melee_attack_only"):
		reach += extra_range
	var dist: int = board.distance(attacker.coord, defender.coord)
	if dist > 1 and defender.abilities.has("heat_shield"):
		return {"ok": false, "reason": "цель невосприимчива к дальним атакам"}
	if dist < 1 or dist > reach:
		return {"ok": false, "reason": "цель дальше дальности атаки (%d)" % reach}
	return {"ok": true, "reason": ""}


## Один бросок атаки: {damage, defense, hit, killed, wounded, coin}.
## bonus: {"damage": +N, "range": +N} — усиления (биомасса и т.п.).
func attack(attacker: Unit, defender: Unit, bonus: Dictionary = {}) -> Dictionary:
	var extra_range := int(bonus.get("range", 0))
	var verdict := can_attack(attacker, defender, extra_range)
	if not verdict["ok"]:
		return {"hit": false, "damage": 0, "defense": 0, "killed": false,
			"wounded": false, "coin": "", "reason": verdict["reason"]}

	attacker.attacked = true
	return _resolve_attack_strike(attacker, defender, int(bonus.get("damage", 0)) + int(attacker.essence_surged),
		2 if attacker.essence_surged else 1)


func essence_surge_cost(unit: Unit) -> int:
	return 0 if not is_day and unit.abilities.has("essence_surge_free_at_night") else 1


func attack_surge_error(unit: Unit) -> String:
	if factions.get(unit.owner) != "undead":
		return "всплеск эссенции доступен Нежити"
	if has_artifact_effect(unit.owner):
		return "выберите отдельную кнопку усиленного Всплеска"
	if essence_of(unit.owner) < essence_surge_cost(unit):
		return "не хватает эссенции для всплеска"
	return ""


func can_prepare_essence_surge(unit: Unit) -> Dictionary:
	if factions.get(unit.owner) != "undead" or not has_artifact_effect(unit.owner):
		return {"ok": false, "reason": "нет усиления Артефакта"}
	if not pending_attack.is_empty():
		return {"ok": false, "reason": "сначала завершите атаку"}
	var turn := _can_use_unit(unit)
	if not turn["ok"]:
		return turn
	if unit.essence_surged:
		return {"ok": false, "reason": "Всплеск уже использован этой фигурой"}
	if unit.acted:
		return {"ok": false, "reason": "фигура уже выбрала действие вместо атаки"}
	if not unit.activated:
		var activation := can_activate(unit)
		if not activation["ok"]:
			return activation
	if essence_of(unit.owner) < essence_surge_cost(unit):
		return {"ok": false, "reason": "не хватает эссенции для всплеска"}
	return {"ok": true, "reason": ""}


func prepare_essence_surge(unit: Unit) -> Dictionary:
	var verdict := can_prepare_essence_surge(unit)
	if not verdict["ok"]:
		return verdict
	if not unit.activated:
		activate(unit)
	spend_essence(unit.owner, essence_surge_cost(unit))
	unit.essence_surged = true
	return {"ok": true, "reason": "Всплеск: +1 к движению и урону, кубик атаки 2–4."}


func essence_surge_choice(unit: Unit) -> Dictionary:
	if unit == null or unit.owner != current_player or unit.turn_finished or winner > 0 or not pending_attack.is_empty():
		return {}
	if factions.get(unit.owner) != "undead":
		return {}
	var prepare := has_artifact_effect(unit.owner)
	if prepare:
		if not can_prepare_essence_surge(unit)["ok"]:
			return {}
	elif not unit.can_attack or unit.attacked or unit.acted or not attack_surge_error(unit).is_empty():
		return {}
	elif not unit.activated and not can_activate(unit)["ok"]:
		return {}
	return {"prepare": prepare, "cost": essence_surge_cost(unit)}


## Атака с усилением биомассой: 1 биомасса = +1 урон, 2 = +1 дальность.
func attack_with_biomass(attacker: Unit, defender: Unit,
		damage_up: Variant = false, range_up: bool = false) -> Dictionary:
	var extra_range := 1 if range_up else 0
	var verdict := can_attack(attacker, defender, extra_range)
	if not verdict["ok"]:
		return {"hit": false, "damage": 0, "defense": 0, "killed": false,
			"wounded": false, "coin": "", "reason": verdict["reason"]}

	var damage_boost := int(damage_up)
	var cost := _biomass_attack_cost(damage_boost, range_up)
	if damage_boost < 0 or damage_boost > 1 + biomass_artifact_bonus(attacker.owner):
		return {"hit": false, "damage": 0, "defense": 0, "killed": false,
			"wounded": false, "coin": "", "reason": "превышен предел усиления атаки"}
	if biomass_of(attacker.owner) < cost:
		return {"hit": false, "damage": 0, "defense": 0, "killed": false,
			"wounded": false, "coin": "",
			"reason": "не хватает биомассы: нужно %d, есть %d" % [cost, biomass_of(attacker.owner)]}

	spend_biomass(attacker.owner, cost)
	attacker.attacked = true
	return _resolve_attack_strike(attacker, defender, damage_boost)


## Всплеск эссенции (ADR-011): 1 эссенция — кубик атаки минимум 3. Только атака,
## только активированные фигуры.
func attack_with_surge(attacker: Unit, defender: Unit) -> Dictionary:
	var verdict := can_attack(attacker, defender)
	if not verdict["ok"]:
		return {"hit": false, "damage": 0, "defense": 0, "killed": false,
			"wounded": false, "coin": "", "reason": verdict["reason"]}
	var surge_error := attack_surge_error(attacker)
	if not surge_error.is_empty():
		return {"hit": false, "damage": 0, "defense": 0, "killed": false,
			"wounded": false, "coin": "", "reason": surge_error}
	spend_essence(attacker.owner, essence_surge_cost(attacker))
	attacker.attacked = true
	return _resolve_attack_strike(attacker, defender, 0, 3)


# --- Двухфазная атака (ADR-015): броня биомассой в ответ -----------------------

## Первая фаза — объявление атаки. Проверяет ход/дальность, списывает ресурсы
## атакующего (биомасса за урон/дальность, эссенция за всплеск) и помечает
## «атаковал». Сам бросок откладывается до resolve_attack, чтобы защитник успел
## ответить биомассой (+1 броня). needs_defense=true — защитнику нужна пауза.
static func is_crystal_guess(guess: Variant) -> bool:
	return guess is String and guess in ["even", "odd"]


static func accepts_crystal_guess(crystal: bool, guess: Variant) -> bool:
	return is_crystal_guess(guess) if crystal else (guess is String and guess.is_empty())


func declare_attack(attacker: Unit, defender: Unit,
		damage_up: Variant = false, range_up: bool = false, surge: bool = false,
		crystal_guess: String = "") -> Dictionary:
	if not pending_attack.is_empty():
		return {"ok": false, "reason": "уже объявлена атака — сперва бросок", "needs_defense": false}
	var extra_range := 1 if range_up else 0
	var verdict := can_attack(attacker, defender, extra_range)
	if not verdict["ok"]:
		return {"ok": false, "reason": verdict["reason"], "needs_defense": false}
	if not accepts_crystal_guess(attacker.abilities.has("crystal_gamble"), crystal_guess):
		return {"ok": false, "reason": "неверный выбор чётности атаки", "needs_defense": false}
	var damage_boost := int(damage_up)
	var cost := _biomass_attack_cost(damage_boost, range_up)
	if damage_boost < 0 or damage_boost > 1 + biomass_artifact_bonus(attacker.owner):
		return {"ok": false, "reason": "превышен предел усиления атаки", "needs_defense": false}
	if surge:
		var surge_error := attack_surge_error(attacker)
		if not surge_error.is_empty():
			return {"ok": false, "reason": surge_error, "needs_defense": false}
	if cost > 0 and biomass_of(attacker.owner) < cost:
		return {"ok": false,
			"reason": "не хватает биомассы: нужно %d, есть %d" % [cost, biomass_of(attacker.owner)],
			"needs_defense": false}
	if cost > 0:
		spend_biomass(attacker.owner, cost)
	if surge:
		spend_essence(attacker.owner, essence_surge_cost(attacker))
	attacker.attacked = true
	return _queue_attack(attacker, defender, damage_boost + int(attacker.essence_surged),
		3 if surge else (2 if attacker.essence_surged else 1), 0, crystal_guess)


func _queue_attack(attacker: Unit, defender: Unit, extra_damage: int, min_attack: int,
		fixed_damage: int = 0, crystal_guess: String = "") -> Dictionary:
	pending_attack = {
		"attacker": attacker,
		"defender": defender,
		"extra_damage": extra_damage,
		"min_attack": min_attack,
		"fixed_damage": fixed_damage,
		"crystal_guess": crystal_guess,
	}
	var needs_defense := can_defend_with_biomass(defender) or can_castle_defense(defender) or can_guess_crystal_defense()
	return {"ok": true, "needs_defense": needs_defense, "reason": ""}


func pending_crystal_attack() -> Unit:
	if pending_attack.get("await_attack_guess", false):
		return pending_attack["attacker"] as Unit
	return null


func pending_response_unit() -> Unit:
	var attacker := pending_crystal_attack()
	return attacker if attacker != null else pending_defender()


func can_guess_crystal_defense() -> bool:
	var defender := pending_defender()
	return (defender != null and defender.abilities.has("crystal_gamble")
		and pending_crystal_attack() == null and not pending_attack.has("blast_damage"))


## Защитник отложенной атаки (или null, если атака не объявлена).
func pending_defender() -> Unit:
	return pending_attack.get("defender") as Unit


## Может ли защитник отложенной атаки ответить биомассой: +1 броня к этой защите.
## Только заражённый (фракция infected) с биомассой, максимум +1 за защиту.
func can_defend_with_biomass(defender: Unit) -> bool:
	return max_biomass_defense(defender) > 0


func max_biomass_defense(defender: Unit) -> int:
	if pending_attack.has("reaction") or pending_attack.is_empty() or pending_attack["defender"] != defender:
		return 0
	if str(factions.get(defender.owner, "")) != "infected":
		return 0
	if defender.armor_boost > 0:
		return 0
	return mini(1 + biomass_artifact_bonus(defender.owner), biomass_of(defender.owner) / BIOMASS_ARMOR_COST)


## Защитник тратит 1 биомассу на +1 броню к этой защите (только в ответ на атаку).
func defend_with_biomass(defender: Unit, amount: int = 1) -> Dictionary:
	if amount < 1 or amount > max_biomass_defense(defender):
		return {"ok": false, "reason": "усиление брони недоступно"}
	spend_biomass(defender.owner, amount * BIOMASS_ARMOR_COST)
	defender.armor_boost += amount
	return {"ok": true, "reason": "броня +%d к этой защите (биомассы %d)" % [amount, biomass_of(defender.owner)]}


## Вторая фаза: выполнить отложенный бросок. Если защитник ответил биомассой,
## его +1 броня уже в defender.armor_boost и войдёт в защиту.
func resolve_attack(crystal_guess: String = "") -> Dictionary:
	if pending_attack.is_empty():
		return {"hit": false, "damage": 0, "defense": 0, "killed": false,
			"wounded": false, "coin": "", "reason": "нет объявленной атаки"}
	var attacker: Unit = pending_attack["attacker"]
	if pending_attack.has("obstacle"):
		var target: Vector2i = pending_attack["target"]
		var kind: String = pending_attack["obstacle"]
		pending_attack.clear()
		return _resolve_ice_lance_obstacle(attacker, target, kind)
	var defender: Unit = pending_attack["defender"]
	if pending_attack.has("reaction"):
		return _resolve_reaction(crystal_guess)
	if pending_attack.has("blast_damage"):
		var blast_damage: int = pending_attack["blast_damage"]
		pending_attack.clear()
		var blast := _resolve_blast_defense(attacker, defender, blast_damage)
		_continue_fort_reactions()
		return blast
	var extra_damage: int = pending_attack["extra_damage"]
	var min_attack: int = pending_attack["min_attack"]
	var fixed_damage: int = pending_attack.get("fixed_damage", 0)
	var attack_guess: String = pending_attack["crystal_guess"]
	pending_attack.clear()
	return _resolve_attack_strike(attacker, defender, extra_damage, min_attack, fixed_damage, attack_guess, crystal_guess)


func _resolve_attack_strike(attacker: Unit, defender: Unit, extra_damage: int,
		min_attack: int = 1, fixed_damage: int = 0, attack_guess: String = "", defense_guess: String = "") -> Dictionary:
	var blow := _strike(attacker, defender, extra_damage, min_attack, fixed_damage, attack_guess, defense_guess)
	if blow["hit"] or not defender.abilities.has("counterattack_if_defended_in_melee"):
		return blow
	if not defender.can_attack or board.distance(attacker.coord, defender.coord) != 1:
		return blow

	if _queue_crystal_reaction(defender, attacker, "counterattack"):
		blow["reason"] = "%s контратакует." % defender.name_ru
		return blow
	var counter := _strike(defender, attacker)
	blow["counterattack"] = counter
	var outcome: String = counter["reason"] if counter["hit"] else "Нападающий защитился"
	blow["reason"] = "%s контратакует (%d против %d). %s" % [
		defender.name_ru, counter["damage"], counter["defense"], outcome]
	return blow


func _queue_crystal_reaction(attacker: Unit, defender: Unit, kind: String) -> bool:
	var attacker_guesses := attacker.abilities.has("crystal_gamble")
	if not attacker_guesses and not defender.abilities.has("crystal_gamble"):
		return false
	pending_attack = {"attacker": attacker, "defender": defender, "reaction": kind,
		"await_attack_guess": attacker_guesses, "crystal_guess": ""}
	return true


func _resolve_reaction(guess: String) -> Dictionary:
	var attacker: Unit = pending_attack["attacker"]
	var defender: Unit = pending_attack["defender"]
	var kind: String = pending_attack["reaction"]
	var defense_guess := guess
	if pending_attack["await_attack_guess"]:
		pending_attack["crystal_guess"] = guess
		pending_attack["await_attack_guess"] = false
		if can_guess_crystal_defense():
			return {}
		defense_guess = ""
	var attack_guess: String = pending_attack["crystal_guess"]
	pending_attack.clear()
	var blow := _strike(attacker, defender, 0, 1, 0, attack_guess, defense_guess)
	blow["kind"] = kind
	if kind == "fort":
		_record_fort_reaction(blow, attacker, defender)
	_continue_fort_reactions()
	return blow


## Ледяной шип заменяет атаку и использует обычную защиту (ADR-032).
func can_ice_lance(unit: Unit, defender: Unit, require_activation: bool = true) -> Dictionary:
	if not units.has(defender):
		return {"ok": false, "reason": "на клетке нет цели для шипа"}
	return _can_ice_lance_at(unit, defender.coord, require_activation)


func _can_ice_lance_at(unit: Unit, target: Vector2i, require_activation: bool) -> Dictionary:
	if not units.has(unit) or not unit.abilities.has("ice_lance"):
		return {"ok": false, "reason": "ледяной шип доступен Льду"}
	if winner != 0 or not pending_attack.is_empty():
		return {"ok": false, "reason": "ледяной шип сейчас недоступен"}
	if not require_activation and not unit.activated:
		var activation := can_activate(unit)
		if not activation["ok"]:
			return activation
	if has_flag(target) or board.has_artifact(target):
		return {"ok": false, "reason": "для флага и Артефакта нужен бросок атаки"}
	var defender := unit_at(target)
	if defender != null:
		return can_attack(unit, defender, 0, require_activation)
	if not board.has_barricade(target) and not has_cocoon(target):
		return {"ok": false, "reason": "на клетке нет цели для шипа"}
	var verdict := _can_spend_attack(unit, require_activation)
	if not verdict["ok"]:
		return verdict
	var distance := board.distance(unit.coord, target)
	if distance < 1 or distance > attack_range(unit):
		return {"ok": false, "reason": "препятствие дальше дальности шипа"}
	return {"ok": true, "reason": ""}


func declare_ice_lance(unit: Unit, target: Vector2i, activate_if_needed: bool = false) -> Dictionary:
	var verdict := _can_ice_lance_at(unit, target, not activate_if_needed)
	if not verdict["ok"]:
		return verdict
	if not unit.activated:
		activate(unit)
	unit.acted = true
	var defender := unit_at(target)
	if defender != null:
		return _queue_attack(unit, defender, 0, 1, ICE_LANCE_DAMAGE)
	pending_attack = {"attacker": unit, "target": target,
		"obstacle": "barricade" if board.has_barricade(target) else "cocoon"}
	return {"ok": true, "needs_defense": false, "reason": ""}


func ice_lance_targets(unit: Unit) -> Array:
	var targets: Array = []
	if unit == null or not unit.abilities.has("ice_lance"):
		return targets
	for cell in board.within_radius(unit.coord, attack_range(unit)):
		if _can_ice_lance_at(unit, cell, false)["ok"]:
			targets.append([cell.x, cell.y])
	return targets


func _resolve_ice_lance_obstacle(attacker: Unit, target: Vector2i, kind: String) -> Dictionary:
	var damage := maxi(MIN_ATTACK_DAMAGE, _fixed_attack_damage(attacker, target, ICE_LANCE_DAMAGE))
	var destroyed := board.remove_barricade(target) if kind == "barricade" else _remove_cocoon_at(target)
	var reason := "Баррикада разрушена." if kind == "barricade" else "Кокон разрушен."
	return {"kind": kind, "destroyed": destroyed, "damage": damage, "defense": 0,
		"reason": reason if destroyed else "На клетке уже нет цели для шипа."}


func ice_lance(unit: Unit, defender: Unit) -> Dictionary:
	var verdict := can_ice_lance(unit, defender)
	if not verdict["ok"]:
		return {"hit": false, "damage": 0, "defense": 0, "killed": false,
			"wounded": false, "coin": "", "reason": verdict["reason"]}
	var declaration := declare_ice_lance(unit, defender.coord)
	return declaration if declaration["needs_defense"] else resolve_attack()


## Сам бросок боя, без проверки хода и без расхода атаки: общий путь для
## обычной атаки и для реакции укрепления (ADR-002).
func _strike(attacker: Unit, defender: Unit, extra_damage: int = 0, min_attack: int = 1,
		fixed_damage: int = 0, attack_guess: String = "", defense_guess: String = "") -> Dictionary:
	var shot_distance: int = board.distance(attacker.coord, defender.coord)
	var damage: int
	if fixed_damage > 0:
		damage = _fixed_attack_damage(attacker, defender.coord, fixed_damage) + extra_damage
	else:
		var raw: int
		if defender.abilities.has("boiling_aura"):
			var d1: int = dice.d4(min_attack)
			var d2: int = dice.d4(min_attack)
			raw = mini(d1, d2)
		else:
			raw = dice.d4(min_attack)
		damage = _damage_from_attack_roll(attacker, defender.coord, raw, attack_guess) + extra_damage
	return _resolve_damage(attacker, defender, maxi(MIN_ATTACK_DAMAGE, damage), shot_distance, true, defense_guess)


func _crystal_bonus(unit: Unit, roll: int, guess: String) -> int:
	var parity := "even" if roll % 2 == 0 else "odd"
	return 2 if unit.abilities.has("crystal_gamble") and guess == parity else 0


func _damage_from_attack_roll(attacker: Unit, target: Vector2i, rolled: int, guess: String = "") -> int:
	return rolled + attack_bonus(attacker) + _target_attack_bonus(attacker, target) + _crystal_bonus(attacker, rolled, guess)


func _fixed_attack_damage(attacker: Unit, target: Vector2i, fixed_damage: int) -> int:
	return fixed_damage + attack_bonus(attacker) - attacker.damage + _target_attack_bonus(attacker, target)


func _target_attack_bonus(attacker: Unit, target: Vector2i) -> int:
	return int(attacker.abilities.has("black_flame") and board.terrain_at(target) == Board.TERRAIN_FOREST)


func _resolve_damage(attacker: Unit, defender: Unit, damage: int, shot_distance: int,
		trigger_explosion: bool, crystal_guess: String = "") -> Dictionary:
	var shield_bonus: int = 2 if defender.shield else 0
	var raw_def: int = dice.d4()
	raw_def += _crystal_bonus(defender, raw_def, crystal_guess)
	var defense: int = raw_def + defense_bonus(defender, shot_distance) + defender.armor_boost + shield_bonus
	defender.armor_boost = 0  # усиление брони — на одну защиту
	defender.shield = false  # магический щит — на одну защиту
	var result := {"hit": damage > defense, "damage": damage, "defense": defense,
		"killed": false, "wounded": false, "coin": "", "reason": ""}
	if not result["hit"]:
		return result

	if defender.no_wound:
		result["reason"] = "призванная фигура не имеет механики ранения — погибает"
		_resolve_lethal_hit(attacker, defender, result, trigger_explosion)
		return result

	if defender.wounded:
		result["reason"] = "рана повторно — фигура покидает поле"
		_resolve_lethal_hit(attacker, defender, result, trigger_explosion)
		return result

	var coin: String = dice.coin()
	result["coin"] = coin
	if coin == "black":
		result["reason"] = "чёрная сторона монеты — фигура погибает"
		_resolve_lethal_hit(attacker, defender, result, trigger_explosion)
	else:
		defender.wounded = true
		result["wounded"] = true
		result["reason"] = "белая сторона монеты — фигура ранена"
	return result


func _resolve_lethal_hit(attacker: Unit, defender: Unit, result: Dictionary, trigger_explosion: bool) -> void:
	var center := defender.coord
	var replica := _destroy_unit(defender, attacker.owner)
	result["killed"] = true
	if replica != null:
		result["reborn"] = true
		result["reason"] += ". Кокон создал здоровую копию"
	if trigger_explosion and attacker.abilities.has("explosion"):
		var follow_up := _explode_at(center, attacker, replica, int(result["damage"]))
		if not follow_up.is_empty():
			result["explosion"] = follow_up
			result["reason"] += " " + str(follow_up["reason"])


## Взрыв (слияние Взрыв): при убийстве — ранит соседей цели.
func _explode_at(coord: Vector2i, attacker: Unit, replica: Unit, damage: int) -> Dictionary:
	if damage > 0:
		for player in cocoon.keys():
			if board.distance(coord, cocoon[player]) == 1:
				cocoon.erase(player)
	var victims: Array = []
	for u in units:
		if u != replica and u.owner != attacker.owner and board.distance(coord, u.coord) == 1:
			victims.append(u)
	for u in victims:
		if u.wounded:
			_destroy_unit(u, attacker.owner)
		else:
			u.wounded = true
	if replica == null or board.distance(coord, replica.coord) != 1:
		return {}
	pending_attack = {"attacker": attacker, "defender": replica, "blast_damage": damage}
	if can_defend_with_biomass(replica):
		return {}
	pending_attack.clear()
	return _resolve_blast_defense(attacker, replica, damage)


func _resolve_blast_defense(attacker: Unit, replica: Unit, damage: int) -> Dictionary:
	var result := _resolve_damage(attacker, replica, damage, 1, false)
	result["kind"] = "explosion"
	var outcome: String = result["reason"]
	if outcome.is_empty():
		outcome = "копия выдержала удар"
	result["reason"] = "Взрыв, урон %d против защиты %d. %s" % [damage, result["defense"], outcome]
	return result


## Гибель от атаки или эффекта. Слияния по-прежнему убирают фигуры через _remove.
func _destroy_unit(unit: Unit, owner_id: int, reward_resource: bool = true) -> Unit:
	var replica: Unit
	if cocoon.has(unit.owner):
		var cell: Vector2i = cocoon[unit.owner]
		cocoon.erase(unit.owner)
		replica = unit.copy_unwounded(cell)
		# Новый член отряда должен появиться до проверки потери флага.
		units.append(replica)
	_remove(unit)
	_add_score(owner_id, 1)
	if reward_resource:
		_gain_kill_resource(owner_id)
	return replica


func _detach_unit(unit: Unit) -> void:
	var owner_id := unit.owner
	if unit.activated:
		_removed_activations[owner_id] = int(_removed_activations.get(owner_id, 0)) + 1
	if _acting_unit == unit:
		_acting_unit = null
	units.erase(unit)


func _remove(unit: Unit) -> void:
	var owner_id := unit.owner
	_detach_unit(unit)
	graveyard.append(unit)
	if str(factions.get(owner_id, "")) == "infected":
		add_biomass(owner_id, BIOMASS_PER_LOSS)
	# Канон: потерявшая весь отряд фракция теряет и флаг. Очков за это не дают.
	if units_of(owner_id).is_empty():
		_remove_flag_of(owner_id)


# --- Биомасса заражённых ------------------------------------------------------

## В начале матча биомасса — максимум (фракционный лист, 0–6).
func start_biomass(player: int) -> void:
	biomass[player] = BIOMASS_MAX


func biomass_of(player: int) -> int:
	return int(biomass.get(player, 0))


func add_biomass(player: int, amount: int) -> void:
	var bonus := biomass_artifact_bonus(player) if amount > 0 else 0
	biomass[player] = mini(BIOMASS_MAX, biomass_of(player) + amount + bonus)


func spend_biomass(player: int, amount: int) -> bool:
	if amount <= 0:
		return true
	if biomass_of(player) < amount:
		return false
	biomass[player] = biomass_of(player) - amount
	return true


## Хватает ли биомассы на усиление атаки (+1 урон / +1 дальность).
func can_empower_attack(player: int, damage_up: Variant, range_up: bool) -> bool:
	var damage_boost := int(damage_up)
	return (damage_boost >= 0 and damage_boost <= 1 + biomass_artifact_bonus(player)
		and biomass_of(player) >= _biomass_attack_cost(damage_boost, range_up))


func biomass_artifact_bonus(player: int) -> int:
	return int(factions.get(player) == "infected" and has_artifact_effect(player))


func _biomass_attack_cost(damage_boost: int, range_up: bool) -> int:
	return damage_boost * BIOMASS_DAMAGE_COST + (BIOMASS_RANGE_COST if range_up else 0)


# --- Эссенция нежити ----------------------------------------------------------

## Стартовая эссенция нежити: 1 шт. (фракционный лист).
func start_essence(player: int) -> void:
	essence[player] = ESSENCE_START
	if player == current_player:
		essence_at_turn_start = ESSENCE_START


func essence_of(player: int) -> int:
	return int(essence.get(player, 0))


func add_essence(player: int, amount: int) -> void:
	essence[player] = mini(ESSENCE_MAX, essence_of(player) + amount)


func spend_essence(player: int, amount: int) -> bool:
	if amount <= 0:
		return true
	if essence_of(player) < amount:
		return false
	essence[player] = essence_of(player) - amount
	return true


# --- Энергия природы эльфов ---------------------------------------------------

func start_energy(player: int) -> void:
	energy[player] = ENERGY_START


func energy_of(player: int) -> int:
	return int(energy.get(player, 0))


func spend_energy(player: int, amount: int) -> bool:
	if amount <= 0:
		return true
	if energy_of(player) < amount:
		return false
	energy[player] = energy_of(player) - amount
	return true


func can_use_nature_energy(player: int) -> Dictionary:
	if player != current_player or factions.get(player) != "elves" or winner != 0:
		return {"ok": false, "reason": "энергия природы доступна эльфам в свой ход"}
	if not pending_attack.is_empty():
		return {"ok": false, "reason": "сначала завершите атаку"}
	if energy_of(player) < 1:
		return {"ok": false, "reason": "нет энергии природы"}
	if int(extra_activations.get(player, 0)) >= 1:
		return {"ok": false, "reason": "энергия уже использована в этот ход"}
	return {"ok": true, "reason": ""}


## +1 активация в этот ход (патч 7). Раз в ход, тратит 1 энергию.
func use_nature_energy(player: int) -> Dictionary:
	var verdict := can_use_nature_energy(player)
	if not verdict["ok"]:
		return verdict
	spend_energy(player, 1)
	extra_activations[player] = 1
	return {"ok": true, "reason": "+1 активация в этот ход"}


# --- Урна душ нежити ----------------------------------------------------------

## Одноразовая фишка: до конца хода эссенция — максимум, в конце хода
## возвращается к значению начала хода (патч 7).
func can_use_urn_of_souls(player: int) -> Dictionary:
	if factions.get(player) != "undead":
		return {"ok": false, "reason": "урна душ доступна только нежити"}
	if player != current_player:
		return {"ok": false, "reason": "сейчас ход другого игрока"}
	if winner != 0:
		return {"ok": false, "reason": "партия завершена"}
	if not pending_attack.is_empty():
		return {"ok": false, "reason": "сначала завершите атаку"}
	if bool(urn_used.get(player, false)):
		return {"ok": false, "reason": "урна душ уже использована"}
	return {"ok": true, "reason": ""}


func urn_state(player: int) -> Dictionary:
	return {"essence": essence_of(player), "available": can_use_urn_of_souls(player)["ok"],
		"used": bool(urn_used.get(player, false))}


func use_urn_of_souls(player: int) -> Dictionary:
	var verdict := can_use_urn_of_souls(player)
	if not verdict["ok"]:
		return verdict
	urn_used[player] = true
	essence[player] = ESSENCE_MAX
	urn_active[player] = true
	return {"ok": true, "reason": "до конца хода эссенция — максимум"}


# --- Баррикады людей ----------------------------------------------------------

func start_barricades(player: int) -> void:
	barricades[player] = BARRICADE_START


func barricades_of(player: int) -> int:
	return int(barricades.get(player, 0))


func spend_barricade(player: int) -> bool:
	if barricades_of(player) < 1:
		return false
	barricades[player] = barricades_of(player) - 1
	return true


func can_use_barricade(player: int) -> Dictionary:
	if factions.get(player) != "people":
		return {"ok": false, "reason": "баррикады доступны только Ордену креста"}
	if player != current_player:
		return {"ok": false, "reason": "сейчас ход другого игрока"}
	if starting_fusion_player != 0 or winner != 0 or not pending_attack.is_empty():
		return {"ok": false, "reason": "сейчас нельзя поставить баррикаду"}
	if barricades_of(player) < 1:
		return {"ok": false, "reason": "нет фишек «баррикада»"}
	return {"ok": true, "reason": ""}


## Поставить баррикаду на клетку, соседнюю со своей фигурой (патч 7).
func can_place_barricade(player: int, coord: Vector2i) -> Dictionary:
	var availability := can_use_barricade(player)
	if not availability["ok"]:
		return availability
	if not board.has_cell(coord):
		return {"ok": false, "reason": "клетка за пределами поля"}
	if board.is_water(coord):
		return {"ok": false, "reason": "на воду баррикаду ставить нельзя"}
	if not board.is_passable(coord) or has_cocoon(coord):
		return {"ok": false, "reason": "клетка занята препятствием"}
	if unit_at(coord) != null:
		return {"ok": false, "reason": "клетка занята фигурой"}
	var adjacent := false
	for unit in units_of(player):
		if board.distance(unit.coord, coord) == 1:
			adjacent = true
			break
	if not adjacent:
		return {"ok": false, "reason": "баррикада ставится только рядом со своей фигурой"}
	return {"ok": true, "reason": ""}


func barricade_placements(player: int) -> Array[Vector2i]:
	var targets: Array[Vector2i] = []
	if not can_use_barricade(player)["ok"]:
		return targets
	for unit in units_of(player):
		for coord in board.neighbors(unit.coord):
			if not targets.has(coord) and can_place_barricade(player, coord)["ok"]:
				targets.append(coord)
	return targets


func place_barricade(player: int, coord: Vector2i) -> Dictionary:
	var verdict := can_place_barricade(player, coord)
	if not verdict["ok"]:
		return verdict
	spend_barricade(player)
	board.barricade_objects[coord] = player
	return {"ok": true, "reason": "баррикада поставлена"}


## У баррикады 1 HP и нет защиты. Проверяем обычную дальность и расход атаки.
func can_attack_barricade(attacker: Unit, coord: Vector2i, require_activation: bool = true) -> Dictionary:
	if not board.has_barricade(coord):
		return {"ok": false, "reason": "здесь нет баррикады"}
	if winner != 0 or not pending_attack.is_empty():
		return {"ok": false, "reason": "сейчас нельзя атаковать баррикаду"}
	var verdict := _can_spend_attack(attacker, require_activation)
	if not verdict["ok"]:
		return verdict
	var distance := board.distance(attacker.coord, coord)
	if distance < 1 or distance > attack_range(attacker):
		return {"ok": false, "reason": "баррикада дальше дальности атаки"}
	return {"ok": true, "reason": ""}


func attack_barricade(attacker: Unit, coord: Vector2i, crystal_guess: String = "") -> Dictionary:
	var verdict := can_attack_barricade(attacker, coord)
	if not verdict["ok"]:
		return {"destroyed": false, "reason": verdict["reason"]}
	if not accepts_crystal_guess(attacker.abilities.has("crystal_gamble"), crystal_guess):
		return {"destroyed": false, "reason": "неверный выбор чётности атаки"}
	_start_unit_action(attacker)
	attacker.attacked = true
	var damage := maxi(MIN_ATTACK_DAMAGE, _damage_from_attack_roll(attacker, coord, dice.d4(), crystal_guess))
	board.remove_barricade(coord)
	return {"destroyed": true, "damage": damage, "reason": "баррикада разрушена"}


# --- Кокон возрождения заражённых --------------------------------------------

func can_use_cocoon(player: int) -> Dictionary:
	if factions.get(player) != "infected":
		return {"ok": false, "reason": "кокон доступен только Заражённым"}
	if player != current_player:
		return {"ok": false, "reason": "сейчас ход другого игрока"}
	if winner != 0:
		return {"ok": false, "reason": "партия завершена"}
	if not pending_attack.is_empty():
		return {"ok": false, "reason": "сначала завершите атаку"}
	if cocoon.has(player):
		return {"ok": false, "reason": "кокон уже стоит"}
	if cocoon_used.get(player, false):
		return {"ok": false, "reason": "фишка кокона уже израсходована"}
	return {"ok": true, "reason": ""}


## Поставить кокон на соседнюю незанятую клетку от своей фигуры (патч 7).
func can_place_cocoon(player: int, coord: Vector2i) -> Dictionary:
	var verdict := can_use_cocoon(player)
	if not verdict["ok"]:
		return verdict
	if not board.has_cell(coord):
		return {"ok": false, "reason": "клетка за пределами поля"}
	if board.is_water(coord):
		return {"ok": false, "reason": "на воду кокон ставить нельзя"}
	if not board.is_passable(coord):
		return {"ok": false, "reason": "клетка занята препятствием"}
	if unit_at(coord) != null:
		return {"ok": false, "reason": "клетка занята фигурой"}
	if has_cocoon(coord):
		return {"ok": false, "reason": "клетка занята коконом"}
	var adjacent := false
	for unit in units_of(player):
		if board.distance(unit.coord, coord) == 1:
			adjacent = true
			break
	if not adjacent:
		return {"ok": false, "reason": "кокон ставится только рядом со своей фигурой"}
	return {"ok": true, "reason": ""}


func place_cocoon(player: int, coord: Vector2i) -> Dictionary:
	var verdict := can_place_cocoon(player, coord)
	if not verdict["ok"]:
		return verdict
	cocoon[player] = coord
	cocoon_used[player] = true
	return {"ok": true, "reason": "кокон поставлен"}


func cocoon_of(player: int) -> Vector2i:
	return cocoon.get(player, Vector2i(-999999, -999999))


func has_cocoon(coord: Vector2i) -> bool:
	return cocoon.values().has(coord)


func cocoon_placements(player: int) -> Array[Vector2i]:
	var targets: Array[Vector2i] = []
	if not can_use_cocoon(player)["ok"]:
		return targets
	for unit in units_of(player):
		for coord in board.neighbors(unit.coord):
			if not targets.has(coord) and can_place_cocoon(player, coord)["ok"]:
				targets.append(coord)
	return targets


## Кокон уничтожается атакой любой силы (без броска и очков).
func can_attack_cocoon(attacker: Unit, coord: Vector2i, require_activation: bool = true) -> Dictionary:
	if not has_cocoon(coord):
		return {"ok": false, "reason": "здесь нет кокона"}
	var turn := _can_use_unit(attacker)
	if not turn["ok"]:
		return turn
	if require_activation and not attacker.activated:
		return {"ok": false, "reason": "фигура не активирована"}
	if not attacker.can_attack:
		return {"ok": false, "reason": "эта фигура не может атаковать"}
	if attacker.attacked:
		return {"ok": false, "reason": "эта фигура уже атаковала"}
	if attacker.acted and not attacker.abilities.has("heart_of_elements"):
		return {"ok": false, "reason": "эта фигура уже потратила действие"}
	if board.distance(attacker.coord, coord) != 1:
		return {"ok": false, "reason": "атака только по соседней клетке"}
	return {"ok": true, "reason": ""}


func attack_cocoon(attacker: Unit, coord: Vector2i) -> Dictionary:
	var verdict := can_attack_cocoon(attacker, coord)
	if not verdict["ok"]:
		return {"destroyed": false, "reason": verdict["reason"]}
	attacker.attacked = true
	_remove_cocoon_at(coord)
	return {"destroyed": true, "reason": "кокон разрушен"}


func _remove_cocoon_at(coord: Vector2i) -> bool:
	for player in cocoon:
		if cocoon[player] == coord:
			return cocoon.erase(player)
	return false


# --- Магический щит Эфиральда ------------------------------------------------

func start_shield(player: int) -> void:
	shield[player] = 3


func shield_of(player: int) -> int:
	return int(shield.get(player, 0))


func spend_shield(player: int) -> bool:
	if shield_of(player) < 1:
		return false
	shield[player] = shield_of(player) - 1
	return true


func _shield_block_reason(player: int) -> String:
	if player != current_player or factions.get(player) != "elemental" or winner > 0:
		return "магический щит доступен Эфиральду в свой ход"
	if not pending_attack.is_empty():
		return "сначала завершите атаку"
	if shield_of(player) < 1:
		return "нет магических щитов"
	if _shield_used_this_turn:
		return "щит уже использован в этот ход"
	return ""


func _can_receive_shield(player: int, unit: Unit) -> bool:
	return unit != null and unit.owner == player and (unit.elemental or unit.fusion) and not unit.shield


func shield_control(player: int) -> Dictionary:
	if player != current_player or factions.get(player) != "elemental" or winner > 0:
		return {}
	var reason := _shield_block_reason(player)
	var targets: Array = []
	if reason.is_empty():
		for unit in units:
			if _can_receive_shield(player, unit):
				targets.append([unit.coord.x, unit.coord.y])
		if targets.is_empty():
			reason = "нет элементаля или слияния без щита"
	return {"remaining": shield_of(player), "targets": targets, "ok": reason.is_empty(), "reason": reason}


func use_shield(player: int, unit: Unit) -> Dictionary:
	var reason := _shield_block_reason(player)
	if not reason.is_empty():
		return {"ok": false, "reason": reason}
	if not units.has(unit) or not _can_receive_shield(player, unit):
		return {"ok": false, "reason": "выберите своего элементаля или слияние без щита"}
	spend_shield(player)
	_shield_used_this_turn = true
	unit.shield = true
	return {"ok": true, "reason": "щит поднят (+2 к броне для следующей защиты)"}


## +ресурс за уничтоженного противника — по фракции убийцы.
func _gain_kill_resource(player: int) -> void:
	match str(factions.get(player, "")):
		"undead":
			add_essence(player, ESSENCE_PER_KILL)
		"infected":
			add_biomass(player, BIOMASS_PER_KILL)


# --- Каркас «Атака ИЛИ Действие» и заклинания Некроманта (ADR-012) ------------

## Есть ли у фигуры особое действие. Пока — заклинание Некроманта (cast_spell),
## дальше сюда добавятся действия других фигур.
func has_action(unit: Unit) -> bool:
	return unit.abilities.has("cast_spell") or unit.abilities.has("heart_of_elements") or unit.abilities.has("ice_lance")


## Общая проверка «фигура может действовать»: активирована, ход её игрока,
## ещё не атаковала и не действовала. Атака и действие исключают друг друга.
func can_act(unit: Unit) -> Dictionary:
	var turn := _can_use_unit(unit)
	if not turn["ok"]:
		return turn
	if not unit.activated:
		return {"ok": false, "reason": "фигура не активирована: она может только двигаться"}
	if not has_action(unit):
		return {"ok": false, "reason": "у фигуры нет действия"}
	if unit.essence_surged:
		return {"ok": false, "reason": "Всплеск уже выбран для атаки"}
	if unit.attacked and not unit.abilities.has("heart_of_elements"):
		return {"ok": false, "reason": "фигура уже атаковала"}
	if unit.acted:
		return {"ok": false, "reason": "фигура уже действовала"}
	return {"ok": true, "reason": ""}


func _element_present(player: int, element_id: String) -> bool:
	var definitions: Dictionary = fusion_defs.get(player, {})
	for unit in units_of(player):
		if _is_elemental(unit) and unit.unit_id == element_id:
			return true
		if unit.fusion and definitions.get(unit.unit_id, {}).get("elements", []).has(element_id):
			return true
	return false


func _resurrectable_elementals(player: int) -> Dictionary:
	var choices := {}
	for unit: Unit in graveyard + _merged_elementals:
		if unit.owner == player and _is_elemental(unit) and not choices.has(unit.unit_id) 				and not _element_present(player, unit.unit_id):
			choices[unit.unit_id] = unit
	return choices


func _can_cast_elemental_resurrection(archmage: Unit, require_activation: bool) -> Dictionary:
	if not units.has(archmage) or not archmage.abilities.has("heart_of_elements"):
		return {"ok": false, "reason": "действие только для Архимага"}
	if winner > 0 or not pending_attack.is_empty():
		return {"ok": false, "reason": "возрождение сейчас недоступно"}
	if not archmage.activated and not require_activation:
		return can_activate(archmage)
	return can_act(archmage)


func _elemental_resurrection_cell(archmage: Unit, at: Vector2i) -> bool:
	return board.distance(archmage.coord, at) == 1 and board.is_passable(at) 		and unit_at(at) == null and not has_cocoon(at)


func elemental_resurrection(archmage: Unit) -> Dictionary:
	if not _can_cast_elemental_resurrection(archmage, false)["ok"]:
		return {}
	var choices := _resurrectable_elementals(archmage.owner)
	if choices.is_empty():
		return {}
	var cells := []
	for cell in board.neighbors(archmage.coord):
		if _elemental_resurrection_cell(archmage, cell):
			cells.append([cell.x, cell.y])
	if cells.is_empty():
		return {}
	var options := []
	for element: Unit in choices.values():
		options.append({"id": element.unit_id, "name": element.name_ru})
	return {"options": options, "targets": cells}


## Архимаг: вернуть отсутствующий элемент на соседнюю свободную клетку (ADR-031).
func can_resurrect_elemental(archmage: Unit, at: Vector2i, element_id: String = "",
		require_activation: bool = true) -> Dictionary:
	var verdict := _can_cast_elemental_resurrection(archmage, require_activation)
	if not verdict["ok"]:
		return verdict
	if not _elemental_resurrection_cell(archmage, at):
		return {"ok": false, "reason": "выберите соседнюю свободную клетку"}
	var choices := _resurrectable_elementals(archmage.owner)
	if choices.is_empty() or (not element_id.is_empty() and not choices.has(element_id)):
		return {"ok": false, "reason": "выбранный элемент уже на поле или недоступен"}
	return {"ok": true, "reason": ""}


func resurrect_elemental(archmage: Unit, at: Vector2i, element_id: String = "",
		activate_if_needed: bool = false) -> Dictionary:
	var verdict := can_resurrect_elemental(archmage, at, element_id, not activate_if_needed)
	if not verdict["ok"]:
		return verdict
	var choices := _resurrectable_elementals(archmage.owner)
	var target: Unit = choices.values()[0] if element_id.is_empty() else choices[element_id]
	if not archmage.activated:
		activate(archmage)
	graveyard.erase(target)
	_merged_elementals.erase(target)
	target.coord = at
	target.reset_turn_state()
	target.wounded = false
	target.shield = false
	target.armor_boost = 0
	target.no_wound = true
	units.append(target)
	archmage.acted = true
	return {"ok": true, "reason": "%s возвращается на поле." % target.name_ru}


## Погибшие фигуры игрока — кандидаты на воскрешение.
func graveyard_of(player: int) -> Array[Unit]:
	var result: Array[Unit] = []
	for unit in graveyard:
		if unit.owner == player:
			result.append(unit)
	return result


## Зарегистрировать призываемых фигур (id -> данные). Зовётся при расстановке.
func register_summonables(player: int, defs: Dictionary) -> void:
	summon_defs[player] = defs


## Зарегистрировать слияния Эфиральда (id -> данные).
func register_fusions(player: int, defs: Dictionary) -> void:
	fusion_defs[player] = defs


## Цена призыва/воскрешения по классу: пешка 2, командир 3. Король — нельзя
## (проверяется раньше).
func spell_cost(kind: String) -> int:
	return ESSENCE_SUMMON_PAWN if kind == "pawn" else ESSENCE_SUMMON_COMMANDER


## Допустима ли клетка для призыва/воскрешения: соседняя с заклинателем, в поле,
## проходима и свободна.
func _valid_spawn_cell(caster: Unit, at: Vector2i) -> Dictionary:
	if not board.has_cell(at):
		return {"ok": false, "reason": "клетка за пределами поля"}
	if board.distance(caster.coord, at) != 1:
		return {"ok": false, "reason": "призыв только на соседнюю клетку"}
	if not board.is_passable(at):
		return {"ok": false, "reason": "клетка непроходима"}
	if unit_at(at) != null or has_cocoon(at):
		return {"ok": false, "reason": "клетка занята"}
	return {"ok": true, "reason": ""}


## Призыв существа (патч 7): 2 эссенции — пешка, 3 — командир, на соседнюю клетку.
func can_summon(caster: Unit, unit_id: String, at: Vector2i) -> Dictionary:
	var verdict := can_act(caster)
	if not verdict["ok"]:
		return verdict
	var defs: Dictionary = summon_defs.get(caster.owner, {})
	if not defs.has(unit_id):
		return {"ok": false, "reason": "нет такой призываемой фигуры: %s" % unit_id}
	var kind := str(defs[unit_id].get("kind", "pawn"))
	if kind == "king":
		return {"ok": false, "reason": "короля призвать нельзя"}
	var cost := spell_cost(kind)
	if essence_of(caster.owner) < cost:
		return {"ok": false, "reason": "не хватает эссенции: нужно %d, есть %d" % [cost, essence_of(caster.owner)]}
	return _valid_spawn_cell(caster, at)


func summon(caster: Unit, unit_id: String, at: Vector2i) -> Dictionary:
	var verdict := can_summon(caster, unit_id, at)
	if not verdict["ok"]:
		return verdict
	var def: Dictionary = summon_defs[caster.owner][unit_id]
	var cost := spell_cost(str(def.get("kind", "pawn")))
	spend_essence(caster.owner, cost)
	var unit := add_unit_from_data(caster.owner, at, def)
	unit.no_wound = true
	caster.acted = true
	return {"ok": true, "reason": "%s призван на поле (эссенции: %d)" % [str(def.get("name", unit_id)), cost]}


## Воскрешение уничтоженной пешки/командира (патч 7): 2/3 эссенции, на соседнюю
## клетку, раненым. Короля воскресить нельзя.
func can_resurrect(caster: Unit, target: Unit, at: Vector2i) -> Dictionary:
	var verdict := can_act(caster)
	if not verdict["ok"]:
		return verdict
	if target == null or not graveyard.has(target):
		return {"ok": false, "reason": "нет такой погибшей фигуры"}
	if target.owner != caster.owner:
		return {"ok": false, "reason": "воскрешать можно только свою фигуру"}
	if target.kind == "king":
		return {"ok": false, "reason": "короля воскресить нельзя"}
	var cost := spell_cost(target.kind)
	if essence_of(caster.owner) < cost:
		return {"ok": false, "reason": "не хватает эссенции: нужно %d, есть %d" % [cost, essence_of(caster.owner)]}
	return _valid_spawn_cell(caster, at)


func resurrect(caster: Unit, target: Unit, at: Vector2i) -> Dictionary:
	var verdict := can_resurrect(caster, target, at)
	if not verdict["ok"]:
		return verdict
	var cost := spell_cost(target.kind)
	spend_essence(caster.owner, cost)
	graveyard.erase(target)
	target.coord = at
	target.reset_turn_state()
	target.wounded = true
	target.no_wound = false
	units.append(target)
	caster.acted = true
	return {"ok": true, "reason": "%s воскрешён раненым (эссенции: %d)" % [target.name_ru, cost]}


## Уничтожение заклинанием (патч 7): 4 эссенции — любая чужая пешка/командир.
## Эссенция за это убийство не начисляется; победное очко — начисляется.
func can_slay(caster: Unit, target: Unit) -> Dictionary:
	var verdict := can_act(caster)
	if not verdict["ok"]:
		return verdict
	if target == null or not units.has(target):
		return {"ok": false, "reason": "нет такой фигуры на поле"}
	if target.owner == caster.owner:
		return {"ok": false, "reason": "своих заклинанием не уничтожают"}
	if target.kind == "king":
		return {"ok": false, "reason": "короля уничтожить заклинанием нельзя"}
	if essence_of(caster.owner) < ESSENCE_SLAY:
		return {"ok": false, "reason": "не хватает эссенции: нужно %d, есть %d" % [ESSENCE_SLAY, essence_of(caster.owner)]}
	return {"ok": true, "reason": ""}


func slay(caster: Unit, target: Unit) -> Dictionary:
	var verdict := can_slay(caster, target)
	if not verdict["ok"]:
		return verdict
	spend_essence(caster.owner, ESSENCE_SLAY)
	var reason := "заклинание уничтожило %s" % target.name_ru
	if _destroy_unit(target, caster.owner, false) != null:
		reason += ". Кокон создал здоровую копию"
	caster.acted = true
	return {"ok": true, "reason": reason}


func necromancer_spells(caster: Unit) -> Array[Dictionary]:
	var spells: Array[Dictionary] = []
	var summons: Dictionary = summon_defs.get(caster.owner, {})
	for id in summons:
		var definition: Dictionary = summons[id]
		spells.append({"type": "summon", "unit_id": id,
			"label": "Призыв: %s" % definition["name"], "cost": spell_cost(str(definition["kind"]))})
	for unit in graveyard:
		if unit.owner == caster.owner and unit.kind != "king":
			var figure_name := unit.name_ru if not unit.name_ru.is_empty() else "фигура"
			spells.append({"type": "resurrect", "unit": unit,
				"label": "Воскрешение: %s" % figure_name, "cost": spell_cost(unit.kind)})
	spells.append({"type": "slay", "label": "Уничтожить фигуру", "cost": ESSENCE_SLAY})
	for spell in spells:
		spell["targets"] = necromancer_targets(caster, spell)
		spell["available"] = not spell["targets"].is_empty()
	return spells


func necromancer_targets(caster: Unit, spell: Dictionary) -> Array[Vector2i]:
	var targets: Array[Vector2i] = []
	if spell["type"] == "slay":
		for target in units:
			if can_slay(caster, target)["ok"]:
				targets.append(target.coord)
		return targets

	for coord in board.neighbors(caster.coord):
		var verdict: Dictionary
		if spell["type"] == "summon":
			verdict = can_summon(caster, spell["unit_id"], coord)
		else:
			verdict = can_resurrect(caster, spell["unit"], coord)
		if verdict["ok"]:
			targets.append(coord)
	return targets


func attackable_targets(unit: Unit, extra_range: int = 0) -> Array[Unit]:
	var result: Array[Unit] = []
	if unit.owner != current_player or unit.turn_finished or unit.attacked or unit.acted or not unit.activated:
		return result
	for other in units:
		if can_attack(unit, other, extra_range)["ok"]:
			result.append(other)
	return result


# --- Реакция укрепления (ADR-002) -------------------------------------------

## Кто обязан ответить на остановку moved на соседней клетке: противники,
## стоящие на клетке укрепления и умеющие атаковать.
func fort_reactors_to(moved: Unit) -> Array[Unit]:
	var result: Array[Unit] = []
	if moved == null or not units.has(moved):
		return result
	for unit in units:
		if unit.owner == moved.owner or not unit.can_attack:
			continue
		if board.terrain_at(unit.coord) != Board.TERRAIN_FORT:
			continue
		if board.distance(unit.coord, moved.coord) != 1:
			continue
		result.append(unit)
	return result


## Отработать реакции после остановки: каждое укрепление бьёт один раз,
## бесплатно — без расхода активации и атаки, в чужой ход тоже. Цель могла
## погибнуть от предыдущей реакции: тогда следующие уже не бьют.
func _resolve_fort_reactions(moved: Unit) -> Array[Dictionary]:
	last_fort_reactions.clear()
	_fort_reactors = fort_reactors_to(moved)
	_fort_mover = moved
	_continue_fort_reactions()
	return last_fort_reactions


func _continue_fort_reactions() -> void:
	while pending_attack.is_empty() and not _fort_reactors.is_empty() and units.has(_fort_mover):
		var reactor: Unit = _fort_reactors.pop_front()
		if not units.has(reactor):
			continue
		if _queue_crystal_reaction(reactor, _fort_mover, "fort"):
			return
		var blow := _strike(reactor, _fort_mover)
		_record_fort_reaction(blow, reactor, _fort_mover)
	if _fort_reactors.is_empty() or not units.has(_fort_mover):
		_fort_reactors.clear()
		_fort_mover = null


func _record_fort_reaction(blow: Dictionary, attacker: Unit, defender: Unit) -> void:
	last_fort_reactions.append(blow.merged({"attacker": attacker, "defender": defender}))


# --- Флаг фракции ------------------------------------------------------------

## Поставить флаг игрока на клетку (обычно — на клетку «флаг» из карты).
func add_flag(owner: int, coord: Vector2i) -> void:
	board.set_terrain(coord, Board.TERRAIN_FLAG)
	flags[coord] = owner


func has_flag(coord: Vector2i) -> bool:
	return flags.has(coord)


func flag_owner(coord: Vector2i) -> int:
	return int(flags.get(coord, 0))


func flag_of(owner: int) -> Vector2i:
	for coord in flags.keys():
		if int(flags[coord]) == owner:
			return coord
	return Vector2i.ZERO


## Канон: флаг — препятствие с особым условием уничтожения, атакуется как
## обычная цель с соседней клетки, но только активированной фигурой.
func can_attack_flag(attacker: Unit, coord: Vector2i, require_activation: bool = true) -> Dictionary:
	if not flags.has(coord):
		return {"ok": false, "reason": "здесь нет флага"}
	var turn := _can_use_unit(attacker)
	if not turn["ok"]:
		return turn
	if require_activation and not attacker.activated:
		return {"ok": false, "reason": "фигура не активирована: она может только двигаться"}
	if not attacker.can_attack:
		return {"ok": false, "reason": "эта фигура не может атаковать"}
	if attacker.attacked:
		return {"ok": false, "reason": "эта фигура уже атаковала"}
	if attacker.acted and not attacker.abilities.has("heart_of_elements"):
		return {"ok": false, "reason": "эта фигура уже потратила действие"}
	if flag_owner(coord) == attacker.owner:
		return {"ok": false, "reason": "свой флаг не атакуют"}
	if board.distance(attacker.coord, coord) != 1:
		return {"ok": false, "reason": "атака только по соседней клетке"}
	return {"ok": true, "reason": ""}


## Бросок по флагу: нужна 4, Королю — 3–4. Бонусы урона и способности
## не участвуют: канон прямо говорит, что они не влияют на условие.
## Возвращает {destroyed, roll, reason}.
func attack_flag(attacker: Unit, coord: Vector2i) -> Dictionary:
	var verdict := can_attack_flag(attacker, coord)
	if not verdict["ok"]:
		return {"destroyed": false, "roll": 0, "reason": verdict["reason"]}

	attacker.attacked = true
	var roll: int = dice.d4()
	var need: int = 3 if attacker.is_king() else 4
	if roll < need:
		return {"destroyed": false, "roll": roll,
			"reason": "бросок %d — флаг устоял (нужно %d)" % [roll, need]}

	_remove_flag(coord)
	var owner_id := attacker.owner
	_add_score(owner_id, FLAG_POINTS)
	return {"destroyed": true, "roll": roll,
		"reason": "бросок %d — флаг уничтожен (+%d очка)" % [roll, FLAG_POINTS]}


## Убранный флаг освобождает клетку: ASSUMPTION, канон об этом молчит,
## вопрос владельцу записан в docs/memory/errors.md.
func _remove_flag(coord: Vector2i) -> void:
	flags.erase(coord)
	board.set_terrain(coord, Board.TERRAIN_GRASS)


func _remove_flag_of(owner_id: int) -> void:
	for coord in flags.keys():
		if int(flags[coord]) == owner_id:
			_remove_flag(coord)
			return


func has_artifact_effect(player: int) -> bool:
	return artifact_effects.has(player)


func resolve_ethereald_artifact_at_start() -> void:
	if board.artifact_position == null or not factions.values().has("elemental"):
		return
	board.artifact_position = null
	for player in range(1, player_count + 1):
		if factions.get(player) != "elemental":
			artifact_effects.append(player)


func can_attack_artifact(attacker: Unit, coord: Vector2i, require_activation: bool = true) -> Dictionary:
	if not board.has_artifact(coord):
		return {"ok": false, "reason": "здесь нет Артефакта"}
	if round_number < 2:
		return {"ok": false, "reason": "Артефакт можно атаковать с первой ночи"}
	if round_number >= 5:
		return {"ok": false, "reason": "Артефакт уже сработал"}
	var verdict := _can_spend_attack(attacker, require_activation)
	if not verdict["ok"]:
		return verdict
	var distance := board.distance(attacker.coord, coord)
	if distance < 1 or distance > attack_range(attacker):
		return {"ok": false, "reason": "Артефакт вне дальности атаки"}
	return {"ok": true, "reason": ""}


func attack_artifact(attacker: Unit, coord: Vector2i) -> Dictionary:
	var verdict := can_attack_artifact(attacker, coord)
	if not verdict["ok"]:
		return {"destroyed": false, "roll": 0, "reason": verdict["reason"]}
	attacker.attacked = true
	var roll := dice.d4()
	var need := 3 if attacker.is_king() else 4
	if roll < need:
		return {"destroyed": false, "roll": roll, "reason": "Бросок %d. Артефакт устоял (нужно %d)." % [roll, need]}
	board.artifact_position = null
	artifact_effects.append(attacker.owner)
	return {"destroyed": true, "roll": roll, "reason": "Бросок %d. Игрок %d захватил Артефакт." % [roll, attacker.owner]}


func _release_artifact() -> void:
	if board.artifact_position == null or round_number != 5 or not is_day:
		return
	board.artifact_position = null
	for player in range(1, player_count + 1):
		artifact_effects.append(player)


# --- Очки и ход -------------------------------------------------------------

## +1 за каждую свою фигуру на ключевой точке.
func collect_points(player: int) -> int:
	var gained := 0
	for unit in units:
		if unit.owner == player and board.terrain_at(unit.coord) == Board.TERRAIN_KEY:
			gained += 1
	_add_score(player, gained)
	return gained


## Условие победы (канон): 8 очков каждый за себя, 16 — команда. Победа сразу.
func win_points() -> int:
	return WIN_POINTS_FFA


func check_winner() -> int:
	if winner != 0:
		return winner
	for player in scores.keys():
		if int(scores[player]) >= win_points():
			winner = player
			return winner
	return 0


## Начисление очков с проверкой победы.
func _add_score(player: int, amount: int) -> void:
	scores[player] = int(scores.get(player, 0)) + amount
	check_winner()


func begin_turn() -> void:
	_acting_unit = null
	_removed_activations.clear()
	_shield_used_this_turn = false
	for unit in units:
		unit.reset_turn_state()
	extra_activations[current_player] = 0
	essence_at_turn_start = essence_of(current_player)
	points_collected_last = collect_points(current_player)


func end_turn() -> void:
	if winner != 0 or starting_fusion_player != 0:
		return
	if bool(urn_active.get(current_player, false)):
		essence[current_player] = essence_at_turn_start
		urn_active[current_player] = false
	pending_attack.clear()
	current_player = (current_player % player_count) + 1
	if current_player == 1:
		turn_number += 1
		round_number += 1
		is_day = not is_day
		_release_artifact()
	begin_turn()


func units_of(player: int) -> Array[Unit]:
	var result: Array[Unit] = []
	for unit in units:
		if unit.owner == player:
			result.append(unit)
	return result


## Итог партии для экрана победы: строки статистики (очки, живые, могила).
func victory_summary() -> Array[String]:
	var lines: Array[String] = []
	if winner != 0:
		lines.append("Победил игрок %d!" % winner)
	for player in scores.keys():
		var alive := units_of(player).size()
		var dead := 0
		for g in graveyard:
			if g.owner == player:
				dead += 1
		lines.append("Игрок %d: %d очков, %d живых, %d в могиле" % [player, int(scores[player]), alive, dead])
	return lines


## Автосохранение (каркас): сбрасывает ключевое состояние партии в файл.
## Полный сброс (террейн, ресурсы, коконы) — отдельным шагом.
func save_state(path: String) -> void:
	var cf := ConfigFile.new()
	cf.set_value("game", "current_player", current_player)
	cf.set_value("game", "turn_number", turn_number)
	cf.set_value("game", "round_number", round_number)
	cf.set_value("game", "is_day", is_day)
	cf.set_value("game", "winner", winner)
	cf.set_value("game", "scores", scores)
	var unit_list: Array = []
	for u in units:
		unit_list.append({"owner": u.owner, "q": u.coord.x, "r": u.coord.y,
			"id": u.unit_id, "kind": u.kind, "wounded": u.wounded})
	cf.set_value("game", "units", unit_list)
	cf.save(path)

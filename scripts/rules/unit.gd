extends RefCounted
class_name Unit

## Фигура. Числа из карты персонажа: урон, передвижение, броня.
## Одна жизнь: второе ранение — гибель.

var owner: int
var coord: Vector2i
var name_ru: String = ""
## Идентификатор из фракционного листа (нужен для слияний Эфиральда).
var unit_id: String = ""
var kind: String = "pawn"      # king / commander / pawn
var move: int = 2
var mp_left: int = 2           # остаток передвижения в текущем ходу
var damage: int = 0            # бонус к урону (прибавляется к D4)
var armor: int = 0             # бонус к защите (прибавляется к D4)
var range: int = 1             # дальность атаки в клетках; 1 — только соседняя
var can_attack: bool = true
var water_walk: bool = false
var abilities: Array[String] = []
## Текст способности с карты персонажа — для подсказки в интерфейсе.
var ability_text: String = ""
## Эфиральд: элементаль (участвует в слиянии) и слияние (уже слит).
var elemental: bool = false
var fusion: bool = false

var wounded: bool = false
## Разовое усиление брони (биомасса, ADR-015): +1 к защите в ответ на атаку.
## Прибавляется к защите и сбрасывается после броска.
var armor_boost: int = 0
## Магический щит Эфиральда: +2 к броне для следующей защиты (одноразово).
var shield: bool = false
## Фигура потратила своё «действие»: атака ИЛИ особое действие (ADR-012).
var acted: bool = false
## Призываемые фигуры не имеют механики ранения (патч 7): проигрыш в защите —
## сразу гибель, без монеты и состояния «ранена».
var no_wound: bool = false

# Состояние в рамках текущего хода игрока
var activated: bool = false
var moved: bool = false
var attacked: bool = false
var turn_finished: bool = false
## Рокировка (люди): фигура уже рокировалась в этот ход (раз за ход).
var castled: bool = false
var magnet_pull_used: bool = false
var castle_damage_bonus: int = 0
var essence_surged: bool = false


func _init(owner_id: int, at: Vector2i, can_walk_water: bool = false) -> void:
	owner = owner_id
	coord = at
	water_walk = can_walk_water


## Собрать фигуру из записи фракционного листа.
static func from_data(owner_id: int, at: Vector2i, data: Dictionary) -> Unit:
	var unit := Unit.new(owner_id, at, bool(data.get("water_walk", false)))
	unit.name_ru = str(data.get("name", ""))
	unit.unit_id = str(data.get("id", ""))
	unit.kind = str(data.get("kind", "pawn"))
	unit.move = int(data.get("move", 2))
	unit.mp_left = unit.move
	unit.damage = int(data.get("damage", 0))
	unit.armor = int(data.get("armor", 0))
	unit.range = int(data.get("range", 1))
	unit.can_attack = bool(data.get("can_attack", true))
	unit.no_wound = bool(data.get("no_wound", false))
	unit.elemental = bool(data.get("elemental", false))
	unit.fusion = bool(data.get("fusion", false))
	unit.ability_text = str(data.get("text", ""))
	for ability in data.get("abilities", []):
		unit.abilities.append(str(ability))
	return unit


func traits() -> Dictionary:
	var ww: bool = water_walk or abilities.has("air_phase") or abilities.has("storm")
	return {"water_walk": ww}


func is_king() -> bool:
	return kind == "king"


func configure(kind_name: String, move_value: int, damage_bonus: int, armor_bonus: int) -> Unit:
	kind = kind_name
	move = move_value
	mp_left = move_value
	damage = damage_bonus
	armor = armor_bonus
	return self


func with_ability(ability: String) -> Unit:
	abilities.append(ability)
	return self


func copy_unwounded(at: Vector2i) -> Unit:
	var replica := Unit.new(owner, at, water_walk).configure(kind, move, damage, armor)
	replica.name_ru = name_ru
	replica.unit_id = unit_id
	replica.range = range
	replica.can_attack = can_attack
	replica.abilities.assign(abilities)
	replica.ability_text = ability_text
	replica.elemental = elemental
	replica.fusion = fusion
	replica.no_wound = no_wound
	return replica


func reset_turn_state() -> void:
	activated = false
	moved = false
	attacked = false
	acted = false
	turn_finished = false
	castled = false
	magnet_pull_used = false
	castle_damage_bonus = 0
	essence_surged = false
	mp_left = move

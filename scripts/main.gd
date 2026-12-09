extends Node2D

@onready var grid: HexGrid = $HexGrid
@onready var hint: Label = $UI/Hint
@onready var hud: Hud = $UI/Hud
@onready var match_result: Control = $UI/MatchResult


func _ready() -> void:
	grid.status.connect(_on_status)
	hud.bind(grid)
	%ReturnToMenu.pressed.connect(_return_to_menu)
	if grid.can_choose_starting_fusion():
		hint.text = "Выберите двух своих базовых элементалей или начните матч без слияния."
	elif grid.starting_fusion_player() != 0:
		hint.text = "Эфиральд выбирает слияние перед первым ходом."
	elif grid.client != null:
		hint.text = "Выберите свою фигуру. Пустая клетка — движение, фигура соперника — атака."
	else:
		hint.text = "Клик по фигуре — выбрать. Под полем: передвижение, атака, действие. Пробел — передать ход."
	if "--shot" in OS.get_cmdline_user_args():
		_take_screenshot()


func _on_status(text: String) -> void:
	hint.text = text


func _process(_delta: float) -> void:
	var winner := grid.match_winner()
	if winner == 0:
		return

	set_process(false)
	grid.set_process_unhandled_input(false)
	var scores: Dictionary
	var player_count: int
	if grid.client != null:
		GameConfig.forget_browser_match()
		scores = grid.client.state.get("scores", {})
		player_count = scores.size()
	else:
		scores = grid.game.scores
		player_count = grid.game.player_count

	var lines := PackedStringArray()
	for player in range(1, player_count + 1):
		var score := int(scores.get(player, scores.get(str(player), 0)))
		lines.append("Игрок %d   ·   %d" % [player, score])

	%ResultTitle.text = "Победил игрок %d" % winner
	if grid.client != null and grid.client.seat == winner:
		%ResultTitle.text = "Вы победили"
	%ResultScores.text = "\n".join(lines)
	hint.hide()
	hud.hide()
	match_result.show()
	%ReturnToMenu.grab_focus()


func _return_to_menu() -> void:
	if grid.client != null and grid.client.ws != null:
		grid.client.ws.close()
	GameConfig.client = null
	GameConfig.online = false
	get_tree().change_scene_to_file.call_deferred("res://scenes/menu.tscn")


## Отладочный снимок окна: godot --path . -- --shot [--map=4ffa]
func _take_screenshot() -> void:
	for unit in grid.game.units:
		if unit.owner == grid.game.current_player:
			grid.select_unit(unit)
			grid.choose_action("attack")
			hud.show_tooltip_at(unit, grid.position + grid.hex_to_pixel(unit.coord) + Vector2(70.0, -40.0))
			break
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	var path := ProjectSettings.globalize_path("res://screenshot.png")
	var error := image.save_png(path)
	print("SCREENSHOT: ", path, " err=", error)
	get_tree().quit()

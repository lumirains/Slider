## 战斗核心规则专项校验（无头）：
## 1. 低速未达阈值撞击：不击杀、触发 CombatFx 弹反并施加推开速度
## 2. 达速（>= 420 px/s）撞击：致命击杀
## 3. 粉球 OVERDRIVE：低速无视阈值，照样致命击杀
## 4. 金球 SUPER_DASH：3.0x 极速激光横穿 + 扫掠判定零穿模 + 撞墙提前急停
extends SceneTree

class StubInput extends InputSource:
	var dir: Vector2 = Vector2.ZERO
	var dash_once: bool = false

	func get_movement_direction() -> Vector2:
		return dir

	func wants_dash() -> bool:
		if dash_once:
			dash_once = false
			return true
		return false


var _player_scene: PackedScene
var _world: Node2D
var _failures: Array[String] = []


func _initialize() -> void:
	_player_scene = load("res://scene/player/player.tscn")
	_world = Node2D.new()
	root.add_child(_world)
	call_deferred("_run_all")


func _make_player(id: int, pos: Vector2) -> Player:
	var p := _player_scene.instantiate() as Player
	p.player_id = id
	p.global_position = pos
	var inp := StubInput.new()
	p.input_source = inp
	p.add_child(inp)
	_world.add_child(p)
	return p


func _clear_world() -> void:
	for c in _world.get_children():
		_world.remove_child(c)
		c.free()


func _step_frames(n: int) -> void:
	for _i in range(n):
		await physics_frame


func _assert(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)
		push_error("FAIL: " + msg)


func _run_all() -> void:
	await _test_low_speed_deflect()
	await _test_high_speed_kill()
	await _test_overdrive_ignores_speed()
	await _test_super_dash_swept_kill_and_wall()
	await _test_dash_recover_and_one_shot_miss()
	await _test_super_dash_reset_on_kill_and_cap()

	_clear_world()
	if _failures.is_empty():
		print("combat_rules_check: ALL 6 SCENARIOS PASSED")
		quit(0)
	else:
		print("combat_rules_check: FAILED (%d)" % _failures.size())
		quit(1)


func _test_low_speed_deflect() -> void:
	_clear_world()
	var a := _make_player(1, Vector2(200.0, 300.0))
	var b := _make_player(2, Vector2(246.0, 300.0))
	a.velocity_component.velocity = Vector2(180.0, 0.0)
	await _step_frames(4)
	_assert(not b.is_dead(), "low-speed contact must NOT kill opponent")
	var fx_count := 0
	for c in _world.get_children():
		if c is CombatFx:
			fx_count += 1
	_assert(fx_count >= 1, "low-speed contact must spawn deflect CombatFx")
	_assert(a.velocity_component.velocity.x < 120.0, "low-speed attacker should be pushed back on deflect")


func _test_high_speed_kill() -> void:
	_clear_world()
	var a := _make_player(1, Vector2(200.0, 300.0))
	var b := _make_player(2, Vector2(252.0, 300.0))
	a.velocity_component.velocity = Vector2(560.0, 0.0)
	(a.input_source as StubInput).dir = Vector2.RIGHT
	await _step_frames(4)
	_assert(b.is_dead(), "high-speed (>= 420 px/s) contact must kill opponent")


func _test_overdrive_ignores_speed() -> void:
	_clear_world()
	var a := _make_player(1, Vector2(200.0, 300.0))
	var b := _make_player(2, Vector2(246.0, 300.0))
	a.apply_buff(Powerup.Type.OVERDRIVE, 6.0)
	a.velocity_component.velocity = Vector2(120.0, 0.0)
	(a.input_source as StubInput).dir = Vector2.RIGHT
	await _step_frames(4)
	_assert(b.is_dead(), "OVERDRIVE buff must kill even below speed threshold")


func _test_super_dash_swept_kill_and_wall() -> void:
	_clear_world()
	# 加一堵右墙在 x = 900，测试超长横穿 + 途中高速扫掠必杀 + 撞墙提前急停
	var wall := StaticBody2D.new()
	var cs := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = Vector2(40.0, 600.0)
	cs.shape = rect
	wall.global_position = Vector2(720.0, 300.0)
	wall.add_child(cs)
	_world.add_child(wall)

	var a := _make_player(1, Vector2(200.0, 300.0))
	# 把目标放在高速横穿路径上，测试 2400 px/s 单帧 40px 步进不穿模
	var b := _make_player(2, Vector2(460.0, 314.0))
	a.apply_buff(Powerup.Type.SUPER_DASH, 6.0)
	var inp := a.input_source as StubInput
	inp.dir = Vector2.RIGHT
	inp.dash_once = true

	var wall_hit_events := [0]
	a.super_dash_event.connect(func(ev: String, _at: Vector2):
		if ev == "wall_hit":
			wall_hit_events[0] += 1
	)

	await _step_frames(22)
	_assert(b.is_dead(), "SUPER_DASH 3.0x swept capsule must kill off-axis target without tunneling")
	_assert(a.global_position.x > 650.0, "SUPER_DASH must travel across arena up to wall")
	_assert(wall_hit_events[0] >= 1, "SUPER_DASH hitting wall must emit wall_hit event and stop early")


func _test_dash_recover_and_one_shot_miss() -> void:
	_clear_world()
	var a := _make_player(1, Vector2(200.0, 300.0))
	a.apply_buff(Powerup.Type.SUPER_DASH, 6.0)
	# 金球不限时：等待若干物理帧后依然保持满格待发（ratio == 1.0）
	await _step_frames(15)
	_assert(a.has_buff(Powerup.Type.SUPER_DASH) and is_equal_approx(a.get_buff_ratio(Powerup.Type.SUPER_DASH), 1.0),
			"SUPER_DASH buff must not expire before dashing")
	var inp := a.input_source as StubInput
	inp.dir = Vector2.RIGHT
	inp.dash_once = true

	# 第 2 帧处于 BOOST 期：无敌、致命，且一次性金球已被消费
	await _step_frames(2)
	_assert(a.is_invulnerable(), "Dash BOOST phase must be invulnerable")
	_assert(a.is_lethal(), "Dash BOOST phase must be lethal")
	_assert(not a.has_buff(Powerup.Type.SUPER_DASH), "One-shot SUPER_DASH must consume buff on launch")

	# 第 20 帧（0.33s）已进入 0.24s RECOVER 过热破绽期：不无敌、不致命
	await _step_frames(18)
	_assert(not a.is_invulnerable(), "Dash RECOVER phase must NOT be invulnerable")
	_assert(not a.is_lethal(), "Dash RECOVER phase must NOT be lethal")

	# 收尾完全结束后，空冲必须进入常规 2.0s 冷却（而非短冷却）
	await _step_frames(20)
	_assert(a.get_dash_cooldown_left() > 1.5, "Missed SUPER_DASH must enter normal 2.0s cooldown")


func _test_super_dash_reset_on_kill_and_cap() -> void:
	_clear_world()
	var a := _make_player(1, Vector2(180.0, 300.0))
	var b := _make_player(2, Vector2(420.0, 300.0))
	a.apply_buff(Powerup.Type.SUPER_DASH, 6.0)
	var inp := a.input_source as StubInput
	inp.dir = Vector2.RIGHT
	inp.dash_once = true

	# 冲刺中途击杀 b -> 立刻返还金球（reset on kill）
	await _step_frames(12)
	_assert(b.is_dead(), "SUPER_DASH must kill target on path")
	_assert(a.has_buff(Powerup.Type.SUPER_DASH), "SUPER_DASH kill must reset and restore gold buff")

	# 敏捷收尾（0.06s）+ 短间隔（0.12s）后立刻可以连斩下一发，冷却远小于 1.0s
	await _step_frames(20)
	_assert(a.get_dash_cooldown_left() <= 0.05, "SUPER_DASH kill reset must finish recover + short CD quickly")

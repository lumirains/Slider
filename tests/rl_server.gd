## 无头 RL 训练服务器（SceneTree 脚本，通过本地 TCP JSON 协议与 Python Gymnasium 同步步进）：
##   Godot --headless --path . --script res://tests/rl_server.gd -- --port=5555 --opponent=circle
##
## 负责：
## - 复用真实 player.tscn 与 1280x720 四壁碰撞箱，无 UI/慢放/复活等待/磁盘日志
## - 1v1 一血结束一回合，支持 reset(seed, opponent, difficulty) 与 step(action)
## - 每步推进固定 N 物理帧（默认 3 帧 = 50ms，与 AiInput 节拍一致），delta 恒为 1/60
##
## 协议（每行一个 JSON，UTF-8，以 \n 结尾）：
## - 请求: {"cmd":"reset","seed":42,"opponent":"circle","difficulty":"normal"}
## - 请求: {"cmd":"step","action":0}
## - 请求: {"cmd":"close"}
## - 响应: {"obs":[...20 floats...],"reward":0.0,"terminated":false,"truncated":false,"info":{...}}
extends SceneTree

const ARENA_SIZE := Vector2(1280.0, 720.0)
const AI_ARENA_MARGIN: float = 48.0
const SPAWN_RANDOM_RADIUS: float = 120.0
const SIM_TICKS_PER_SECOND: int = 1200
const SIM_TIME_SCALE: float = 20.0

var _port: int = 5555
var _opponent_mode: String = "circle"
var _difficulty_name: String = "normal"
var _step_frames: int = 3
var _max_steps: int = 300
var _use_steering: bool = true
var _enable_powerups: bool = false
var _pool_dir: String = ""
## 与 AiDifficulty 默认 reaction_delay=0.18 对齐，消除训练与 main.tscn 的延迟分布漂移。
var _reaction_delay: float = 0.18
var _snapshots: Array[AiSnapshot] = []

var _server := TCPServer.new()
var _client: StreamPeerTCP = null
var _recv_buf: String = ""

var _world: Node2D = null
var _players_container: Node2D = null
var _powerup_spawner: PowerupSpawner = null
var _rl_player: Player = null
var _opp_player: Player = null
var _rl_input: RlDirectInput = null
var _rl_perception := AiPerception.new()
var _flight_controller := AiFlightController.new()
var _rng := RandomNumberGenerator.new()
var _orbit_phase: float = 0.0

var _engine_ready: bool = false
var _stepping: bool = false
var _physics_steps_left: int = 0
var _episode_steps: int = 0
var _sim_time: float = 0.0
var _prev_dist: float = 0.0
var _last_action_id: int = 0
var _rl_was_dashing: bool = false
var _rl_prev_buff_mask: int = 0
var _rl_killed_opp: bool = false
var _opp_killed_rl: bool = false


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--port="):
			_port = int(arg.trim_prefix("--port="))
		elif arg.begins_with("--opponent="):
			_opponent_mode = arg.trim_prefix("--opponent=").to_lower()
		elif arg.begins_with("--difficulty="):
			_difficulty_name = arg.trim_prefix("--difficulty=").to_lower()
		elif arg.begins_with("--step-frames="):
			_step_frames = maxi(int(arg.trim_prefix("--step-frames=")), 1)
		elif arg.begins_with("--max-steps="):
			_max_steps = maxi(int(arg.trim_prefix("--max-steps=")), 10)
		elif arg == "--raw-thrust":
			_use_steering = false
		elif arg == "--powerups":
			_enable_powerups = true
		elif arg.begins_with("--pool-dir="):
			_pool_dir = arg.trim_prefix("--pool-dir=")
		elif arg.begins_with("--reaction-delay="):
			_reaction_delay = maxf(float(arg.trim_prefix("--reaction-delay=")), 0.0)


func _setup_engine_once() -> void:
	_engine_ready = true
	Engine.max_fps = 0
	OS.low_processor_usage_mode_sleep_usec = 0
	Engine.physics_ticks_per_second = SIM_TICKS_PER_SECOND
	Engine.max_physics_steps_per_frame = _step_frames
	Engine.time_scale = SIM_TIME_SCALE
	paused = true

	_build_static_world()
	var err := _server.listen(_port, "127.0.0.1")
	if err != OK:
		push_error("rl_server: 监听端口 %d 失败 (err=%d)" % [_port, err])
		quit(1)
		return
	print("RL-SERVER READY port=%d opponent=%s difficulty=%s step_frames=%d" % [
		_port, _opponent_mode, _difficulty_name, _step_frames
	])


func _build_static_world() -> void:
	_world = Node2D.new()
	_world.name = "RlWorld"
	root.add_child(_world)

	var border := StaticBody2D.new()
	border.name = "Border"
	border.collision_layer = 1
	border.collision_mask = 0
	_world.add_child(border)

	# 与 scene/ui/back_ground.tscn 完全一致的 1280x720 四面墙碰撞箱
	var walls := [
		[Vector2(640.0, 8.0), Vector2(1280.0, 16.0)],
		[Vector2(640.0, 712.0), Vector2(1280.0, 16.0)],
		[Vector2(1272.0, 360.0), Vector2(16.0, 688.0)],
		[Vector2(8.0, 360.0), Vector2(16.0, 688.0)],
	]
	for w in walls:
		var cs := CollisionShape2D.new()
		var rect := RectangleShape2D.new()
		rect.size = w[1]
		cs.shape = rect
		cs.position = w[0]
		border.add_child(cs)

	_players_container = Node2D.new()
	_players_container.name = "Players"
	_world.add_child(_players_container)

	_powerup_spawner = PowerupSpawner.new()
	_powerup_spawner.name = "PowerupSpawner"
	_world.add_child(_powerup_spawner)

	# 挂在 Players 之后的 pausable 哨兵节点：确保每次步进在双方 Player 实际跑完
	# 完整 N 个物理帧之后才暂停并结算，避免 SceneTree._physics_process 提前 pause 少跑 1 帧。
	var stepper := StepSentinel.new()
	stepper.name = "StepSentinel"
	stepper.on_tick = _on_world_physics_tick
	_world.add_child(stepper)


func _arena_rect() -> Rect2:
	return Rect2(Vector2.ZERO, ARENA_SIZE).grow(-AI_ARENA_MARGIN)


func _process(_delta: float) -> bool:
	Engine.time_scale = SIM_TIME_SCALE
	if not _engine_ready:
		_setup_engine_once()
		return false

	if _stepping:
		return false

	_poll_network()
	return false


func _on_world_physics_tick(delta: float) -> void:
	if not _stepping:
		return

	_sim_time += delta
	_physics_steps_left -= 1

	var episode_over := _rl_killed_opp or _opp_killed_rl
	if episode_over or _physics_steps_left <= 0:
		_stepping = false
		paused = true
		_finish_step()


func _poll_network() -> void:
	if _client == null:
		if _server.is_connection_available():
			_client = _server.take_connection()
			_client.set_no_delay(true)
			_recv_buf = ""
		else:
			OS.delay_usec(1000)
		return

	_client.poll()
	var st := _client.get_status()
	if st == StreamPeerTCP.STATUS_ERROR or st == StreamPeerTCP.STATUS_NONE:
		_client = null
		_recv_buf = ""
		return

	var avail := _client.get_available_bytes()
	if avail <= 0:
		OS.delay_usec(200)
		return

	_recv_buf += _client.get_utf8_string(avail)
	var nl := _recv_buf.find("\n")
	if nl == -1:
		return

	var line := _recv_buf.substr(0, nl).strip_edges()
	_recv_buf = _recv_buf.substr(nl + 1)
	if line.is_empty():
		return

	var parsed: Variant = JSON.parse_string(line)
	if not (parsed is Dictionary):
		_send_json({"error": "invalid_json"})
		return
	_handle_command(parsed as Dictionary)


func _handle_command(req: Dictionary) -> void:
	var cmd := String(req.get("cmd", ""))
	if cmd == "reset":
		if req.has("opponent"):
			_opponent_mode = String(req["opponent"]).to_lower()
		if req.has("difficulty"):
			_difficulty_name = String(req["difficulty"]).to_lower()
		var seed_val := int(req.get("seed", -1))
		_reset_episode(seed_val)
		var live_snap := _record_snapshot()
		var obs_snap := _delayed_snapshot()
		_prev_dist = live_snap.opponent_distance()
		_send_json({
			"obs": _obs_to_array(AiObsEncoder.encode(obs_snap, _arena_rect())),
			"reward": 0.0,
			"terminated": false,
			"truncated": false,
			"info": {"opponent": _opponent_mode, "difficulty": _difficulty_name},
		})
	elif cmd == "step":
		if not is_instance_valid(_rl_player) or not is_instance_valid(_opp_player):
			_send_json({"error": "not_reset"})
			return
		_last_action_id = int(req.get("action", 0))
		_begin_step(_last_action_id)
	elif cmd == "close":
		_send_json({"ok": true})
		_cleanup_players()
		quit(0)
	else:
		_send_json({"error": "unknown_cmd"})


func _begin_step(action_id: int) -> void:
	# 与 AiInput 一致：大脑决策与飞控均消费同一份延迟快照
	var delayed_snap := _delayed_snapshot()
	var action := AiObsEncoder.decode_action(action_id, delayed_snap, _use_steering)
	var thrust := action.move_direction
	if action.use_steering:
		thrust = _flight_controller.compute_thrust(
				delayed_snap, action.move_direction, _arena_rect(), action.apply_center_pull)
	_rl_was_dashing = _rl_player.is_invulnerable()
	_rl_prev_buff_mask = _rl_player.get_buff_mask()
	_rl_input.set_command(thrust, action.wants_dash)

	_episode_steps += 1
	_physics_steps_left = _step_frames
	_stepping = true
	paused = false


func _finish_step() -> void:
	var live_snap := _record_snapshot()
	var obs_snap := _delayed_snapshot()
	var obs := AiObsEncoder.encode(obs_snap, _arena_rect())

	var terminated := _rl_killed_opp or _opp_killed_rl
	var truncated := (not terminated) and (_episode_steps >= _max_steps)

	var reward := -0.005
	if _rl_killed_opp:
		reward += 10.0
	elif _opp_killed_rl:
		reward -= 10.0
	else:
		# 空放冲刺惩罚（从非无敌态触发冲刺但未击杀），抑制 600px 远开局乱交冲刺
		var started_dash := (not _rl_was_dashing) and live_snap.self_is_invulnerable
		if started_dash:
			reward -= 0.35

		# 拾取增益球给予轻量正反馈（引导网络探索吃球收益，仍由击杀 ±10 主导）
		if _enable_powerups and is_instance_valid(_rl_player):
			var cur_mask := _rl_player.get_buff_mask()
			if (cur_mask & ~_rl_prev_buff_mask) != 0:
				reward += 0.8
			_rl_prev_buff_mask = cur_mask

		var dist := live_snap.opponent_distance()
		var fwd := AiObsEncoder.forward_axis(live_snap)
		var face_align := live_snap.self_facing.dot(fwd)
		if live_snap.self_dash_cooldown <= 0.0:
			reward += 0.01 * maxf(face_align, 0.0)
			if not live_snap.opponent_is_invulnerable:
				reward += clampf(0.002 * (_prev_dist - dist), -0.08, 0.08)
		else:
			if dist < 300.0:
				reward += clampf(0.002 * (dist - _prev_dist), -0.05, 0.05)
		_prev_dist = dist

	var outcome := "none"
	if _rl_killed_opp:
		outcome = "win"
	elif _opp_killed_rl:
		outcome = "lose"
	elif truncated:
		outcome = "timeout"

	_send_json({
		"obs": _obs_to_array(obs),
		"reward": reward,
		"terminated": terminated,
		"truncated": truncated,
		"info": {"outcome": outcome, "steps": _episode_steps},
	})


func _cleanup_players() -> void:
	for child in _players_container.get_children():
		_players_container.remove_child(child)
		child.free()
	if _powerup_spawner != null:
		for orb in _powerup_spawner.get_children():
			_powerup_spawner.remove_child(orb)
			orb.free()
	_rl_player = null
	_opp_player = null
	_rl_input = null


func _reset_episode(seed_val: int) -> void:
	_cleanup_players()
	if seed_val >= 0:
		_rng.seed = seed_val
	else:
		_rng.randomize()

	_episode_steps = 0
	_sim_time = 0.0
	_snapshots.clear()
	_rl_killed_opp = false
	_opp_killed_rl = false
	_rl_was_dashing = false
	_rl_prev_buff_mask = 0
	_orbit_phase = _rng.randf_range(0.0, TAU)

	if _enable_powerups and _powerup_spawner != null:
		_powerup_spawner.start(_arena_rect(), _rng)
		# 60% 概率开局直接带一颗场内增益球，大幅提升单局吃球与增益博弈样本密度
		if _rng.randf() < 0.6:
			_powerup_spawner._spawn_one()

	var player_scene: PackedScene = load("res://scene/player/player.tscn")

	# 1P: RL 智能体（50% 走标准左右开局，50% 全场随机位置+随机初速度模拟中盘缠斗/复活）
	var midfight_spawn := _rng.randf() < 0.5
	var p1_pos := _random_arena_pos() if midfight_spawn else _spawn_pos(1)
	var p2_pos := _random_arena_pos_far_from(p1_pos, 260.0) if midfight_spawn else _spawn_pos(2)

	_rl_input = RlDirectInput.new()
	_rl_player = player_scene.instantiate() as Player
	_rl_player.player_id = 1
	_rl_player.global_position = p1_pos
	_rl_player.input_source = _rl_input
	_rl_player.add_child(_rl_input)
	_rl_player.hit_landed.connect(_on_player_hit)
	_players_container.add_child(_rl_player)

	# 2P: 对手（circle 绕圈靶 / rule 规则 AI）
	var opp_input: InputSource = _make_opponent_input()
	_opp_player = player_scene.instantiate() as Player
	_opp_player.player_id = 2
	_opp_player.global_position = p2_pos
	_opp_player.input_source = opp_input
	_opp_player.add_child(opp_input)
	_opp_player.hit_landed.connect(_on_player_hit)
	_players_container.add_child(_opp_player)

	if midfight_spawn:
		_apply_random_velocity(_rl_player)
		_apply_random_velocity(_opp_player)

	if opp_input is OrbitTargetInput:
		(opp_input as OrbitTargetInput).puppet = _opp_player

	_rl_perception.set_up(_rl_player, _players_container,
			_powerup_spawner if _enable_powerups else null)


func _record_snapshot() -> AiSnapshot:
	var snap := _rl_perception.build_snapshot(_sim_time)
	_snapshots.append(snap)
	while _snapshots.size() > AiInput.SNAPSHOT_BUFFER_LIMIT:
		_snapshots.remove_at(0)
	return snap


func _delayed_snapshot() -> AiSnapshot:
	if _snapshots.is_empty():
		return _record_snapshot()
	if _reaction_delay <= 0.0:
		return _snapshots[_snapshots.size() - 1]
	var deadline := _sim_time - _reaction_delay
	for i in range(_snapshots.size() - 1, -1, -1):
		if _snapshots[i].time <= deadline:
			return _snapshots[i]
	return _snapshots[0]


func _on_player_hit(killer_id: int, victim: Node2D) -> void:
	if not (victim is Player):
		return
	if killer_id == 1 and victim == _opp_player:
		_rl_killed_opp = true
	elif killer_id == 2 and victim == _rl_player:
		_opp_killed_rl = true


func _spawn_pos(player_id: int) -> Vector2:
	var x_ratio := 0.25 if player_id == 1 else 0.75
	var center := Vector2(ARENA_SIZE.x * x_ratio, ARENA_SIZE.y * 0.5)
	var angle := _rng.randf_range(0.0, TAU)
	var r := sqrt(_rng.randf()) * SPAWN_RANDOM_RADIUS
	var pos := center + Vector2.from_angle(angle) * r
	var safe := _arena_rect()
	return pos.clamp(safe.position, safe.end)


func _random_arena_pos() -> Vector2:
	var safe := _arena_rect().grow(-60.0)
	return Vector2(
		_rng.randf_range(safe.position.x, safe.end.x),
		_rng.randf_range(safe.position.y, safe.end.y),
	)


func _random_arena_pos_far_from(other: Vector2, min_dist: float) -> Vector2:
	for _i in range(12):
		var p := _random_arena_pos()
		if p.distance_to(other) >= min_dist:
			return p
	return _random_arena_pos()


func _apply_random_velocity(p: Player) -> void:
	var speed := _rng.randf_range(150.0, 650.0)
	var v := Vector2.from_angle(_rng.randf_range(0.0, TAU)) * speed
	p.velocity_component.velocity = v
	p.velocity = v


func _make_opponent_input() -> InputSource:
	if _opponent_mode == "circle":
		var mover := OrbitTargetInput.new()
		mover.phase = _orbit_phase
		mover.direction = 1.0 if _rng.randf() < 0.5 else -1.0
		return mover

	var ai_input := AiInput.new()
	ai_input.players_container = _players_container
	ai_input.powerups_container = _powerup_spawner if _enable_powerups else null
	ai_input.arena = _arena_rect()
	ai_input.rng = _rng
	ai_input.decision_log = null

	if _opponent_mode == "selfplay":
		var pool := _list_pool_weights()
		# 80% 抽历史模型池自博弈，20% 混打 RuleBrain(mixed) 锚定策略防退化
		if not pool.is_empty() and _rng.randf() < 0.8:
			var chosen := pool[_rng.randi_range(0, pool.size() - 1)]
			var rl_opp := RlBrain.new(chosen)
			rl_opp.use_steering = _use_steering
			ai_input.brain = rl_opp
			var d := AiDifficulty.new()
			d.reaction_delay = _reaction_delay
			ai_input.difficulty = d
			return ai_input
		ai_input.difficulty = _make_difficulty("mixed")
		return ai_input

	ai_input.difficulty = _make_difficulty(_difficulty_name)
	return ai_input


func _list_pool_weights() -> Array[String]:
	var files: Array[String] = []
	if _pool_dir.is_empty():
		return files
	var dir := DirAccess.open(_pool_dir)
	if dir == null:
		return files
	dir.list_dir_begin()
	var fname := dir.get_next()
	while not fname.is_empty():
		if not dir.current_is_dir() and fname.ends_with(".json"):
			files.append(_pool_dir.path_join(fname))
		fname = dir.get_next()
	dir.list_dir_end()
	files.sort()
	return files


func _make_difficulty(diff_name: String) -> AiDifficulty:
	if diff_name == "mixed":
		var pool := ["normal", "hard", "rusher", "counter", "skirmisher"]
		diff_name = pool[_rng.randi_range(0, pool.size() - 1)]
	match diff_name:
		"easy":
			return AiDifficulty.make_easy()
		"hard":
			return AiDifficulty.make_hard()
		"rusher":
			return AiDifficulty.make_rusher()
		"counter":
			return AiDifficulty.make_counter()
		"skirmisher":
			return AiDifficulty.make_skirmisher()
		_:
			return AiDifficulty.make_normal()


func _send_json(payload: Dictionary) -> void:
	if _client == null:
		return
	var text := JSON.stringify(payload) + "\n"
	_client.put_data(text.to_utf8_buffer())


func _obs_to_array(obs: PackedFloat32Array) -> Array[float]:
	var arr: Array[float] = []
	arr.resize(obs.size())
	for i in range(obs.size()):
		arr[i] = obs[i]
	return arr


## RL 智能体直驱输入源：由 rl_server 每步注入推力与一次性冲刺意愿。
class RlDirectInput extends InputSource:
	var _thrust: Vector2 = Vector2.ZERO
	var _dash_pending: bool = false

	func set_command(thrust: Vector2, dash: bool) -> void:
		_thrust = thrust
		if dash:
			_dash_pending = true

	func get_movement_direction() -> Vector2:
		return _thrust

	func wants_dash() -> bool:
		var w := _dash_pending
		_dash_pending = false
		return w


## 阶段 1 课程用绕圈靶：沿场地中心半径 220px 圆周匀速滑行，不冲刺。
class OrbitTargetInput extends InputSource:
	const CENTER := Vector2(640.0, 360.0)
	const RADIUS: float = 220.0
	const ANGULAR_SPEED: float = 1.6

	var puppet: Player = null
	var phase: float = 0.0
	var direction: float = 1.0

	func _physics_process(delta: float) -> void:
		phase += ANGULAR_SPEED * direction * delta

	func get_movement_direction() -> Vector2:
		if puppet == null or not is_instance_valid(puppet):
			return Vector2.ZERO
		var target := CENTER + Vector2(cos(phase), sin(phase)) * RADIUS
		var to_target := target - puppet.global_position
		return to_target.normalized() if to_target.length() > 4.0 else Vector2.ZERO


## 物理步哨兵：作为 _world 最后一个 pausable 子节点，在所有 Player 跑完本物理帧后触发。
class StepSentinel extends Node:
	var on_tick: Callable

	func _physics_process(delta: float) -> void:
		if on_tick.is_valid():
			on_tick.call(delta)

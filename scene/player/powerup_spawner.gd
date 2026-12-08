## 场地增益球生成器：按固定物理节拍在安全区内刷出随机增益球（同 seed 可复现）。
class_name PowerupSpawner
extends Node2D

const POWERUP_SCENE := preload("res://scene/player/powerup.tscn")

const INITIAL_DELAY: float = 2.5
const SPAWN_INTERVAL: float = 3.8
const MAX_ACTIVE_POWERUPS: int = 4
const SPAWN_MARGIN: float = 110.0

## 加权增益池（20 份）：金球 SUPER_DASH 50%、粉球 OVERDRIVE 35%、青球 SHIELD 15%。
const BUFF_POOL: Array[int] = [
	Powerup.Type.SUPER_DASH,
	Powerup.Type.SUPER_DASH,
	Powerup.Type.SUPER_DASH,
	Powerup.Type.SUPER_DASH,
	Powerup.Type.SUPER_DASH,
	Powerup.Type.SUPER_DASH,
	Powerup.Type.SUPER_DASH,
	Powerup.Type.SUPER_DASH,
	Powerup.Type.SUPER_DASH,
	Powerup.Type.SUPER_DASH,
	Powerup.Type.OVERDRIVE,
	Powerup.Type.OVERDRIVE,
	Powerup.Type.OVERDRIVE,
	Powerup.Type.OVERDRIVE,
	Powerup.Type.OVERDRIVE,
	Powerup.Type.OVERDRIVE,
	Powerup.Type.OVERDRIVE,
	Powerup.Type.SHIELD,
	Powerup.Type.SHIELD,
	Powerup.Type.SHIELD,
]

var arena: Rect2 = Rect2()
var rng: RandomNumberGenerator = null

var _timer: float = INITIAL_DELAY
var _active: bool = false


func start(p_arena: Rect2, p_rng: RandomNumberGenerator) -> void:
	arena = p_arena
	rng = p_rng
	_timer = INITIAL_DELAY
	_active = true


func _physics_process(delta: float) -> void:
	if not _active or rng == null or arena.size == Vector2.ZERO:
		return

	if _active_count() >= MAX_ACTIVE_POWERUPS:
		return

	_timer -= delta
	if _timer <= 0.0:
		_spawn_one()
		_timer = SPAWN_INTERVAL


func _active_count() -> int:
	var n := 0
	for child in get_children():
		if child is Powerup and is_instance_valid(child):
			n += 1
	return n


func _spawn_one() -> void:
	var safe := arena.grow(-SPAWN_MARGIN)
	if safe.size.x <= 40.0 or safe.size.y <= 40.0:
		safe = arena

	var orb: Powerup = POWERUP_SCENE.instantiate()
	orb.buff_type = BUFF_POOL[rng.randi_range(0, BUFF_POOL.size() - 1)]
	orb.global_position = Vector2(
		rng.randf_range(safe.position.x, safe.end.x),
		rng.randf_range(safe.position.y, safe.end.y),
	)
	add_child(orb)

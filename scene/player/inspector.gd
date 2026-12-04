## 头部判定区：只负责回答"撞到了谁"，不负责扣分，也不负责决定谁死。
##
## 为什么单独拆出来：判定用的是头顶那个小圆圈，而不是身体。
## 两个人只有"头"能造成伤害，身体相撞是安全的，规则全在这个小圆上。
##
## 碰撞层（在 player.tscn 里配置）：
## - collision_layer = 0：它只检测别人，不会被别人检测到
## - collision_mask  = 6：只关心第 2 层（玩家）和第 3 层（敌人）
##
## 以前这里是直接 get_tree().get_first_node_in_group("main") 反查场景根节点
## 去加分的。那种写法有三个问题：查找靠字符串、子节点反过来知道父节点、
## 没法单独测试。现在只往上发一个信号，分数由 Main 决定。
extends Area2D

## 撞到东西时发出。body 可能是敌人（StaticBody2D）或对手（CharacterBody2D）。
signal hit(body: Node2D)


func _ready() -> void:
	body_entered.connect(_on_body_entered)


func _on_body_entered(body: Node2D) -> void:
	hit.emit(body)

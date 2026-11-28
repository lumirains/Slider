# slider
A small-scale, two-player game.

> **Oops, a critical malfunction detected.**

- Warp engine ignition failed...  
- Steering assistance offline...  
- Braking system down...  
- Energy shield severely damaged...  
- …………  

> **Power spike reboot successful.**  
> **Radar array coming online.**

Well, take note—while our **power spike** is incredibly tough, nearly indestructible, our **main body is extremely fragile** without the energy shield. Fortunately, it seems our opponent is facing the same issue. Perhaps we can use our spike to crash into their main body and destroy them…

---

## 🎮 Game Modes

The game features two modes: **Timed Mode** and **Pure Mode**.

### ⏱ Timed Mode

Players can set a match duration. Within the time limit, both players must collect as many **energy orbs** as possible to earn points.  
Destroying the opponent grants extra points, but they will **respawn after a short delay**.  
The winner is determined by the **final score**.

### ⚔️ Pure Mode

There is **no time limit**, and **no energy orbs** spawn on the map.  
The only goal is to **destroy the opponent in a head-to-head battle**.

---

## 🧩 Game Features

- Small-scale **two-player game** (also playable in **single-player mode**)
- **Best experienced with a game controller**
- Will be **open-sourced on GitHub**
- Released under the **MIT License**（见 `LICENSE`，第三方素材许可见 `CREDITS.md`）

---

## 🚀 Are you ready for a head-on collision showdown?

---

**本项目在 https://ozmandes.itch.io/slider 同步更新**

**本游戏使用Godot游戏引擎并使用GDscript语言制作，所有游戏素材仅采用Godot引擎原生粒子系统与Shader制作**

**更多Shader可以参考 https://godotshaders.com/**

---

## 读代码的话，从这里开始

这个项目不大（15 个脚本，约 1200 行，其中近一半是注释），结构是刻意做得可以顺着读的。建议顺序：

1. `Scene/UI/main_menu.tscn` + `main_menu.gd` — 最薄的入口，看一次"点按钮 → 切场景"是怎么完成的
2. `Scene/main.tscn` — 先只看场景树，不看脚本，弄清谁是谁的孩子
3. `Scene/main.gd` — 对局编排：谁在什么时候被创建、分数在哪里算、死亡到复活走哪条路
4. `Scene/Player/player.tscn` — 一个实体由哪些节点组成（VelocityComponent / Visual / Inspector 各管一段）
5. `Scene/Player/player.gd` → `velocity_component.gd` — 看实体如何把运动交给组件
6. `Scene/Player/inspector.gd` — 头部判定区，只上报"撞到了谁"
7. 剩下三个组件 — 到这一步应该能预判它们的内容了

几个值得注意的设计决定（代码里都有注释说明原因）：

- **位移只在 `_physics_process` 推进。** 渲染帧只做头部朝向这类纯表现，否则 60Hz 和 144Hz 手感会不一样。
- **世界挂在 `CanvasLayer` 下面。** 死亡推镜是缩放这个画布层实现的，等于没有摄像机。想加镜头跟随时需要把玩家移出画布层并引入 `Camera2D`，文件头有说明。
- **分数只在 `main.gd` 算。** 碰撞检测（`inspector`）只上报撞到了谁，玩家自己不知道分值。
- **玩家实体不读输入。** 移动方向和冲刺意愿由 `main.gd` 注入的 `InputSource` 回答（人类玩家是 `HumanInput`），以后接 AI 只是换一个输入源。
- **复活计时器一人一个。** 共用一个的话，后死的人会重置先死的人的倒计时。

运行方式：用 Godot 4.7 打开本目录直接运行。导出 Web 需要在导出预设里新建一个 Web 预设（当前仓库只带了 Windows 预设）。

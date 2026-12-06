# Slider

A fast-paced, zero-gravity 2D ship-ramming arcade game — built with **pure Godot particles, shaders, and procedural vector drawing** (zero hand-drawn art assets).

![Slider Gameplay](docs/media/gameplay.gif)

> **Oops, a critical malfunction detected.**
>
> - Warp engine ignition failed...
> - Steering assistance offline...
> - Braking system down...
> - Energy shield severely damaged...
>
> **Power spike reboot successful. Radar array coming online.**
>
> Your **power spike (head)** is indestructible and lethal on contact, while your **main body** is completely exposed. Use zero-G momentum and invulnerable dashes to ram rivals before they ram you.

---

## 🎮 Game Modes & Features

- **Pure Mouse Arcade Controls**: Smooth cursor-follow thrust + **LMB / RMB** for an **invulnerable Dash** (`2.0s` cooldown) with a rotating 4-point star cursor & charge ring.
- **3 Single-Player / Spectator Modes**:
  - **Human vs AI (1v1)** — classic duel against the state-machine AI.
  - **Human vs N AI (2–8 ships)** — chaotic arena brawl with customizable ship count.
  - **AI Brawl (2–8 ships)** — watch golden-ratio neon AI ships fight & contest powerups.
- **Multi-Buff Powerups**: Pick up stackable arena orbs for **Super Dash** (gold), **Shield** (cyan), and **Overdrive** (magenta) — rendered with concentric ship rings and fused shader effects on the bottom tug-of-war HUD.
- **Zero Hand-Drawn Assets**: Every ship, explosion, powerup, CRT scanline, respawn beacon, and neon HUD bar is driven by `GPUParticles2D`, custom `.gdshader` files, and `_draw()`.
- **Customizable Ship Color & Live Option Demo**: Pick your ship's neon hue in the Option menu with real-time particle preview; AI colors automatically offset by the golden ratio (`0.618`) so ships never clash.
- **Play Anywhere**: Slimmed Windows single-file `.exe` and WebGL 2 browser build (also mirrored on [itch.io](https://ozmandes.itch.io/slider)).

![Option Live Demo & Color Picker](docs/media/option_demo.png)

---

## 🕹️ Controls

| Input | Action |
| :--- | :--- |
| **Mouse Move** | Steer ship toward the 4-point star cursor |
| **LMB / RMB** | Dash (grants brief invulnerability) |
| **Space** | Pause / Resume |
| **Esc** | Back / Return to Menu |
| **F3** | Toggle AI debug perception overlay |

---

## 🛠️ Run & Build

- **Engine**: Godot **4.7.2** (pure GDScript, MIT License; third-party credits in [CREDITS.md](CREDITS.md)).
- **Desktop**: Open this folder in Godot 4.7.2 and run (`Forward Plus`).
- **Web**: Single-branch multi-platform setup — `project.godot` automatically switches Web exports to `Compatibility` (WebGL 2).
- **Headless Checks**:
  ```bash
  godot --headless --path . --script res://tests/script_check.gd
  godot --headless --path . --script res://tests/ai_smoke.gd
  godot --headless --path . --script res://tests/music_check.gd
  godot --headless --path . --script res://tests/ai_bench.gd -- --games=5
  ```

---

## 📂 Code Walkthrough

结构刻意保持扁平清晰，推荐按以下顺序阅读：

1. `scene/ui/main_menu.tscn` + `main_menu.gd` — 最薄入口：按钮回调与场景切换。
2. `scene/main.tscn` + `main.gd` — 对局编排：生成玩家与 AI、管理比分/增益球/复活信标与镜头反馈。
3. `scene/player/player.tscn` + `player.gd` — 飞船实体：物理帧位移、冲刺无敌、多层增益与黄金角粒子配色。
4. `scene/player/velocity_component.gd` & `inspector.gd` — 零重力惯性运动与船头判定上报。
5. `scene/ai/` — 解耦的 AI 模块（`ai_perception.gd` → `ai_snapshot.gd` → `ai_brain_base.gd` / `rule_brain.gd` → `ai_flight_controller.gd`），已为后续 RL 训练预留接口。
6. `scene/ui/` & `assets/shader/` — 底部拔河进度条 HUD（`hud_buff_bar.gdshader`）、CRT 后处理（`crt_moniter.gdshader`）、Option 动态演练面板（`controls_guide.gd`）。

# AGENTS.md — Slider 项目交接与开发约定

> 面向新开会话的 Agent 快速上手手册。用户的个人编码偏好、能力边界与协作方式见上级目录 `D:\Projects\GodotProjects\WORKING_WITH_ME.md`。

## 1. 项目概览与硬约束
- **项目**：`Slider` — Godot **4.7.2**（纯 GDScript，`1280×720`）2D 零重力飞船撞击街机游戏，纯鼠标操控，支持 `Human vs AI (1v1)`、`Human vs N AI`、`AI Brawl (2–8)`。
- **核心铁律**：
  1. **纯 GDScript**：不引入 C#/.NET、ONNX Runtime 或第三方插件。RL 推理必须导出为轻量 JSON 权重，由纯 GDScript `RlBrain extends AiBrainBase` 执行。
  2. **零手绘美术素材**：所有画面由 `GPUParticles2D`、`.gdshader` 与 `_draw()` 构成。
  3. **保留兼容项**：不动 `scene/player/enemy.tscn` / `enemy.gd`；保持 `assets/audio/*.mp3` 原文件名不变。
  4. **物理确定性**：位移、冲刺、冷却与判定严格在 `_physics_process` 推进，保证同 `match_seed` 可复现。

## 2. 分支与发布状态
- `main`：稳定可发布分支（`v0.4.0` 已合入 RL 纯 GDScript 推理、高速狗斗速度阈值、扫掠判定与一闪金球机制，并发布至 GitHub Releases 与 `lumirains.itch.io/slider`）。
- `feat/rl-playground`：RL 训练与实验分支（持续探索新模型/课程时在此开发，验证达标后再合回 `main`）。
- 跨项目 2D/3D 模板裁剪工具独立存放在 `D:\Tools\GodotEngine\TemplateBuilder`（`lumirains/GodotTemplateBuilder`）。

## 3. 本机工具与常用命令
- **Godot 4.7.2 控制台**：`D:\Tools\GodotEngine\4.7.2\Godot_v4.7.2-stable_win64_console.exe`
- **Python / GPU**：`D:\Tools\Anaconda`（本机配备 **NVIDIA RTX 3090**，支持 CUDA 加速训练）
- **无头校验套件**（改动脚本后必跑）：
  ```powershell
  $godot = "D:\Tools\GodotEngine\4.7.2\Godot_v4.7.2-stable_win64_console.exe"
  & $godot --headless --path . --script res://tests/script_check.gd
  & $godot --headless --path . --script res://tests/combat_rules_check.gd
  & $godot --headless --path . --script res://tests/ai_smoke.gd
  & $godot --headless --path . --script res://tests/music_check.gd
  & $godot --headless --path . --script res://tests/ai_bench.gd -- --games=5
  ```
- **导出命令**：`--headless --path . --export-release "Windows Desktop" "..\Games\Slider.exe"` 或 `"Web" "..\Games\SliderWeb\index.html"`（均已配好 `2d_minimal` 精简模板）。

## 4. 关键玩法机制与 AI 架构（v0.4.0 基准）
- **最新战斗规则**（`scene/player/player.gd`、`combat_fx.gd`）：
  - 巡航极速 `1100 px/s`（`accel = 0.85`），常规移动需达 **`360 px/s`** 进入致命态（共享纯白破风粒子指示），低速撞击或撞无敌触发弹反火花 + 法向轻推；
  - 物理帧状态机冲刺 + 连续路径扫掠（Swept Capsule）判定杜绝高速穿模；仅 `BOOST` 提速期无敌，`RECOVER` 收尾期解除无敌形成反杀破绽；复活附带 `1.5s` 重生无敌保护；
  - 3 种可叠加增益球（场上上限 4 颗，金 40% / 粉 40% / 青 20%）：`SUPER_DASH`（金，无限时一次性 `3.0x` 宽幅激光列车，冲刺击杀重置充能最多 3 次，空冲吃 `0.24s/0.30s` 过热破绽）、`OVERDRIVE`（粉，提速且无视速度阈值）、`SHIELD`（青，`4.0s` 无敌）；
  - 碰撞箱区分：人类宽容判定（头 `14.0` / 身 `5.5`），**AI 之间严格对称（头 `11.5` / 身 `8.0`）**；边界墙厚 `200px` 防穿墙。
- **现有 AI 管道**（`scene/ai/`）：
  `AiInput` → `AiPerception` → `AiSnapshot` → `AiBrainBase`（`RuleBrain` / `RlBrain`，ModeChoose 一键切换）→ `AiAction` → `AiFlightController`。
  `RlBrain` 使用纯 GDScript 推理 24 维相对观测 `64×64 tanh` MLP（[ppo_policy.json](file:///d:/Projects/GodotProjects/Slider/scene/ai/weights/ppo_policy.json)，静态权重缓存），含真空期/安全近球 `RL_ORB` 抢球与一次性超级激光 `±24°` 防误触保险栓。

## 5. RL 阶段交接目标（详见 `docs/AI_REFACTOR_AND_RL_PLAN.md` §4–§6）
1. **检查训练环境**：核实 `D:\Tools\Anaconda` 中的 Python、PyTorch CUDA（RTX 3090）、`gymnasium` 与 `stable-baselines3`。
2. **解耦无头仿真环境**：抽离无 UI、无渲染、无 `Engine.time_scale` 慢放的高速 `ArenaWorld`（评估解除 `BENCH_MAX_PHYSICS_STEPS_PER_FRAME = 1` 以拉满训练吞吐）。
3. **搭建 GDScript ↔ Python TCP Bridge**：设计相对坐标系观测向量（相对位姿/速度、双方冲刺冷却与无敌态、最近增益球、四壁距离）与连续/离散动作映射。
4. **三阶段课程训练**：静止/随机靶 → 击败 `RuleBrain` → 历史模型池自博弈。
5. **纯 GDScript 推理落地与验收**：导出轻量 JSON MLP 权重，实现 `scene/ai/rl_brain.gd`（`RlBrain extends AiBrainBase`），在 `tests/ai_bench.gd` 中与 `RuleBrain` 跑批量对局验证胜率与观感。

## 6. Godot 4 实测避坑清单
- `ShaderMaterial.get_shader_parameter()` 对未在 `.tscn` 覆写的 uniform 返回 `null`，读取必做类型兜底。
- `ParticleProcessMaterial` 最终颜色为 `color * color_ramp`，换色需旋转 `color_ramp` 色相并保持 `color = Color.WHITE`。
- `ModeChoose` 在 `_ready()` 中设置 `get_tree().paused = true`，脚本化启动 `main.tscn` 移除面板时务必显式恢复 `get_tree().paused = false`。
- WebGL 2（Compatibility 渲染器）**不支持** `GPUParticles2D` 的 `trail_enabled = true`。
- 新增/移动 `class_name` 脚本后需先运行 `--headless --import --quit` 刷新类缓存；引用 Autoload 的脚本请用 `tests/script_check.gd` 而非 `--check-only`。

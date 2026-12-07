# AGENTS.md — Slider 项目交接与开发约定

> 面向新开会话的 Agent 快速上手手册。用户的个人编码偏好、能力边界与协作方式见上级目录 `D:\Projects\GodotProjects\TASTE.md`。

## 1. 项目概览与硬约束
- **项目**：`Slider` — Godot **4.7.2**（纯 GDScript，`1280×720`）2D 零重力飞船撞击街机游戏，纯鼠标操控，支持 `Human vs AI (1v1)`、`Human vs N AI`、`AI Brawl (2–8)`。
- **核心铁律**：
  1. **纯 GDScript**：不引入 C#/.NET、ONNX Runtime 或第三方插件。RL 推理必须导出为轻量 JSON 权重，由纯 GDScript `RlBrain extends AiBrainBase` 执行。
  2. **零手绘美术素材**：所有画面由 `GPUParticles2D`、`.gdshader` 与 `_draw()` 构成。
  3. **保留兼容项**：不动 `scene/player/enemy.tscn` / `enemy.gd`；保持 `assets/audio/*.mp3` 原文件名不变。
  4. **物理确定性**：位移、冲刺、冷却与判定严格在 `_physics_process` 推进，保证同 `match_seed` 可复现。

## 2. 分支与发布状态
- `main`：稳定可发布分支（`v0.3.0` 已发布至 GitHub Releases 与 `lumirains.itch.io/slider`，切勿直接往 `main` 推实验性 RL 代码）。
- `feat/rl-playground`：**当前分支**，专用于无头仿真解耦、Python RL 训练管线与 `RlBrain` 落地；待跑赢 `RuleBrain` 基准后再合回 `main`。
- 跨项目 2D/3D 模板裁剪工具独立存放在 `D:\Tools\GodotEngine\TemplateBuilder`（`lumirains/GodotTemplateBuilder`）。

## 3. 本机工具与常用命令
- **Godot 4.7.2 控制台**：`D:\Tools\GodotEngine\4.7.2\Godot_v4.7.2-stable_win64_console.exe`
- **Python / GPU**：`D:\Tools\Anaconda`（本机配备 **NVIDIA RTX 3090**，支持 CUDA 加速训练）
- **无头校验套件**（改动脚本后必跑）：
  ```powershell
  $godot = "D:\Tools\GodotEngine\4.7.2\Godot_v4.7.2-stable_win64_console.exe"
  & $godot --headless --path . --script res://tests/script_check.gd
  & $godot --headless --path . --script res://tests/ai_smoke.gd
  & $godot --headless --path . --script res://tests/music_check.gd
  & $godot --headless --path . --script res://tests/ai_bench.gd -- --games=5
  ```
- **导出命令**：`--headless --path . --export-release "Windows Desktop" "..\Games\Slider.exe"` 或 `"Web" "..\Games\SliderWeb\index.html"`（均已配好 `2d_minimal` 精简模板）。

## 4. 关键玩法机制与 AI 架构（RL 对齐基准）
- **最新战斗规则**（`scene/player/player.gd`）：
  - 存活船头碰撞即致命；冲刺（`2.0s` CD）及护盾期间**无敌**；
  - 3 种可同时叠加的场地增益球（`scene/player/powerup.gd`）：`SUPER_DASH`（金，0.55s CD / 2.5x 冲刺）、`SHIELD`（青，无敌）、`OVERDRIVE`（粉，1.22x 极速 / 1.50x 加速度）；
  - 碰撞箱区分：人类宽容判定（头 `14.0` / 身 `5.5`），**AI 之间严格对称（头 `11.5` / 身 `8.0`）**。
- **现有 AI 管道**（`scene/ai/`）：
  `AiInput` → `AiPerception` → `AiSnapshot`（含自身/对手位姿速度、冲刺冷却、最近增益球）→ `AiBrainBase`（当前实现为 `RuleBrain`）→ `AiAction` → `AiFlightController`。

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

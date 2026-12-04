# Slider 项目代码审查报告（含二轮复审）

- **初审日期**：2026-12-03（早）
- **复审日期**：2026-12-03（晚，基线 commit `5c61bc8`）
- **项目路径**：`D:\Projects\GodotProjects\Slider`
- **操作性质**：只读审查，仅产出文档，未修改任何源码
- **关联文档**：AI 敌人地基拆分、目标朝向飞控层与 RL 设计见 `docs/AI_REFACTOR_AND_RL_PLAN.md`

---

## 一、二轮复审结论（commit `536193a` → `5c61bc8`）

这一轮改动（4 个提交）完成了绝大部分初审高优先级修复，同时把玩法和架构推上了一个新台阶：

### 已闭环的重点改动
- **战斗核心升级**：改为“仅冲刺期间致命（`is_lethal()`）+ 1.4 秒冲刺冷却虚弱期（加速 0.5x / 极速 0.8x）+ GPU 粒子密度与流速实时表现冷却”，博弈深度显著提升。
- **可插拔大脑架构落地**：新增 `AiAction`、`AiBrainBase`、`RuleBrain`，实装惯性速度补偿 Steering、2.0x 冲刺提前量、125° 绕侧切角、`DISENGAGE` 冷却拉距、骗招与相位错开、微弱向心牵引。
- **新增模式**：`AI_VS_AI`（看海模式）与 `AI_BRAWL`（6 人多性格大乱斗 + 霓虹配色 + 镜头抖动 + F3 击杀榜），并让 `tests/ai_bench.gd` 直接走原生 `Opponent.AI_VS_AI`。
- **高优 Bug 清理**：头部判定已移入 `_physics_process`；双杀推镜与慢放 Tween 由 `Main` 统一持有并 `kill()`；`OptionMenu` 状态同步与 ESC 键位已修；`SceneLoader` 防重入锁已加；`ForeGround`（CRT）提升为全局 Autoload 消除了 4 处重复；BGM 改为 Fisher-Yates 每轮洗牌且跨轮不连播；3 首新曲 `.mp3.import` 已生成。

---

## 二、当前仍需处理的问题（按优先级）

### 1. 高优先级（新发现的逻辑与边界风险）

1. **游戏内 `create_timer` 误传 `process_always = true`，暂停期间计时器仍继续走**
   - **位置**：`Scene/main.gd` 第 379 行（混战复活 `create_timer(BRAWL_RESPAWN_DELAY, true, true)`）、`Scene/Player/player.gd` 第 172 / 179 / 255 行（冲刺两段计时与尸体 0.4s 释放）。
   - **后果**：在 `AI_BRAWL` 中按 Space/ESC 暂停后，死亡 AI 会在暂停界面中继续倒计时并凭空刷出；冲刺或死亡瞬间暂停，暂停期间冲刺阶段与尸体释放也会跑完。
   - **建议**：游戏内逻辑计时器统一改为 `create_timer(duration, false, true)`（暂停时冻结，保持物理相位确定性）。

2. **6 人混战切换目标时，静止新目标会继承上一个对手的朝向**
   - **位置**：`Scene/Player/ai_perception.gd` 第 99 行（`_observe_opponent`）与第 135 行（`_find_opponent`）。
   - **原因**：`AI_BRAWL` 每拍可能切换锁定的对手，但 `_observe_opponent()` 仅在 `velocity.length() > FACING_MIN_SPEED` 时更新 `_last_opponent_facing`。若新切换的对手刚好速度为 0，会沿用上一个对手的朝向。
   - **建议**：在 `Player` 上提供只读方法 `get_facing() -> Vector2`（直接返回 `_last_facing`），`AiPerception` 直接读取，既消除混战串台，也避免两处重复用速度反推朝向。

### 2. 中优先级（设计确认与健壮性）

3. **冲刺急刹收尾期（`0.08s`）仍具致命判定**
   - **位置**：`Scene/Player/player.gd` 第 172–186 行、第 201 行。
   - **现状**：`dash()` 前 `0.12s` 为 2.0x 爆发，后 `0.08s` 为 0.2x 急刹收尾，但整段 `0.20s` 内 `_is_dashing` 均为 `true`，导致 `is_lethal()` 在几乎停住的收尾期也返回 `true`。
   - **建议**：若刻意保留“收尾宽容窗”，补一句注释明确意图；若只希望高速爆发期致命，拆分 `_is_lethal_window` 在 `0.12s` 结束时关闭。

4. **`main.gd` 的 `_add_score()` 协程缺少实例有效性检查**
   - **位置**：`Scene/main.gd` 第 313–318 行。
   - **建议**：`await get_tree().create_timer(SCORE_POP_DURATION).timeout` 后加 `if not is_instance_valid(self) or not is_instance_valid(label): return`。

### 3. 低优先级（减法扫尾与开源发布准备）

5. **清理移除 `Enemy` / 计时模式后的残留文件与死节点**
   - **孤儿文件**：`Scene/Player/enemy.gd`、`Scene/Player/enemy.tscn`、`assets/Shader/enemy_border.gdshader`（及 `.uid`）已无任何场景引用；`project.godot` 中的 `2d_physics/layer_3="Enemy"` 与 `player.tscn` 里 `Inspector` 的 `collision_mask = 6`（含第 3 层）可缩减为 `2`。
   - **场景死节点**：`Scene/main.tscn` 仍挂着已无脚本引用的 `GameOver`（含 `GameOverText` 和 `Firework` `GPUParticles2D`）。
   - **AI 残留字段**：`ai_input.gd` / `ai_perception.gd` / `ai_snapshot.gd` 中的 `enemies_container` 与 `pickup_*` 字段可彻底移除。

6. **过时注释、拼写与开源文档同步**
   - `tests/ai_bench.gd` 文件头仍写着“头部朝向在渲染帧更新……所以 `BENCH_MAX_PHYSICS_STEPS_PER_FRAME := 1`”（现头部已在物理帧更新，未来做 RL 无头训练可放开物理步预算提速）。
   - `ai_difficulty.gd` 注释仍写“感知节拍 0.1 秒”与“影响 `COLLECT` 进入阈值”。
   - `assets/Shader/crt_moniter.gdshader` 与 `fore_ground.tscn` 的 `CRTMoniter` 拼写仍为 `moniter`。
   - `logs/` 已积累 500 份决策日志；根目录 `.zcode/` 开源前建议加入 `.gitignore` 并移出仓库。
   - `README.md` 需同步更新：4 种模式、冲刺致命+冷却机制、可插拔大脑架构、键位说明与 Godot 版本标注（当前 `project.godot` 为 `4.7`）。

---

## 三、早期原版代码质量评估（排除近期 AI 改造与重构）

对照 Git 历史中 2025-12-06 的原始提交 `007e960`（共 13 个原始 `.gd` 脚本）：

- **亮点**：很早就有组件拆分意识（`VelocityComponent` / `EnemyComponent` / `TimeComponent` / `Inspecter`）；游戏手感打磨扎实（指数阻尼 `1 - exp(-a*dt)`、两段冲刺、慢放推镜、转场挂 `root`、出生保护）；会用 `%UniqueName`、`call_deferred` 和 `set_input_as_handled()`。
- **早期短板**：物理帧与渲染帧混用（`player.gd` 在 `_process` 中移动）；数据建模偏随意（`player_id: bool`、模式双轨表示、静音状态不同步）；跨节点反向耦合与全局组查找；双人共用复活计时器、死亡未防重入、转场代码复制四份及多处拼写错误。
- **结论**：作为早期独立作品完成度很高、骨架方向正确；经过 2026-11-27 与 2026-12-03 两轮系统重构后，上述绝大多数历史债务已被彻底消化。

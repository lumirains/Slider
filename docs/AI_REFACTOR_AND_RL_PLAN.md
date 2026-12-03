# Slider AI 敌人修改意见与可插拔大脑架构方案

- **编写日期**：2026-12-03
- **适用方向**：后续移除 `Enemy` 单位与计时模式，聚焦**纯 1v1 零重力飞船搏斗**，并抽象出“行为逻辑接口 + 可插拔大脑（规则状态机 / 强化学习）”，最终面向初学者开源学习。
- **关联文档**：项目主体代码审查见 `docs/CODE_REVIEW_2026-12-03.md`

---

## 一、现有 AI 逻辑诊断（为什么架构工整，但实战容易空转）

现有 AI 代码（`Scene/Player/ai_*.gd`）的工程分层非常清晰：感知（`AiPerception`）→ 快照（`AiSnapshot`）→ 决策（`AiBrain`）→ 行动（`AiInput`），外加难度参数组（`AiDifficulty`）、F3 调试视图（`AiDebugOverlay`）与决策日志（`AiDecisionLog`）。

但结合 `tests/ai_bench.gd` 的实测记录与源码推导，**当前 AI 在纯 1v1 搏斗中存在 4 个核心实战短板和 3 个代码级漏洞**：

### 1. 四个核心实战短板

1. **缺少惯性补偿，只会“指着目标点飞”（最致命）**
   - `velocity_component.gd` 中 `acceleration = 1.0`、`max_speed = 800`，飞船惯性极大（急转弯或掉头需要 1 秒以上甩掉旧速度）。
   - `ai_brain.gd` 第 269 行直接输出 `(target - self_position).normalized()`，完全不抵消自身当前的侧向漂移速度。结果 AI 在大惯性下持续画大椭圆过冲，速度方向（即头部攻击方向）极难稳定对准对手身体。
   - **优化**：把单纯的 Seek 改为**带侧向速度抵消的制导（Velocity-Matching / PD Steering）**——优先抵消垂直于目标连线的侧向速度分量，让 AI 学会“甩尾刹漂”并快速把船头掰正。

2. **`STRAFE` 90° 切线绕圈与 `CHARGE` 12° 对准角天然矛盾**
   - `_strafe_point()` 取的是对手周边 240px 的 **90° 切线点**。在惯性下，AI 的速度方向会长期保持在圆的切线上（与指向对手的连线接近 90°）。
   - 而进入 `CHARGE` 要求速度方向与接触点夹角 $\le 12^\circ$（`CHARGE_HALF_ANGLE = PI / 15.0`）。切线 90° 几乎不可能自然落进 12° 窗口，导致一旦双方进入绕圈对峙就再也打不出击杀。
   - **优化**：将 `STRAFE` 改为**绕侧切角（Flank / Cut-in）**——瞄准对手侧翼或背后（`opponent_position - opponent_facing * offset`）避开对方锋芒，绕出角度后主动向内切入，把速度矢量拉向对手身体。

3. **提前量速度基准算错 + 延迟叠加导致冲刺打空**
   - `_compute_contact_point()` 用 `opponent_distance() / self_max_speed` 估算到达时间，但**冲刺速度是 `2.0 * max_speed`（1600 px/s）**，不是 `800 px/s`。按 800 算出的提前量比冲刺实际飞行时间大了一倍，冲刺总是打在对手身前太远的位置。
   - 叠加 `reaction_delay`（默认 0.18s）+ 6 帧感知节拍（0.1s）+ 每拍 ±6° 随机误差，冲刺判定滞后约 0.23 秒（对手已位移 180+ px）。
   - **优化**：区分“巡航追击提前量（用 `max_speed`）”和“冲刺瞄准提前量（用 `max_speed * 2.0`）”；适当放宽 `CHARGE` 对准半角（如 18°～22°）。

4. **攻防几何意识不足（不懂“头撞身”与破绽追击）**
   - `in_opponent_dash_path` 仅在对手速度 $\ge 900$ 或距离 $\le 140$ px 时触发，对手以 750 px/s 稳稳对准 AI 逼近时 AI 毫无闪避意识。
   - 冲刺仅持续 `0.2s`，但 `RECOVER` 强制撤退 `0.6s`，即便对手背对自己露出破绽也不会追击。
   - **优化**：威胁判定引入“对手头部距离 + 相对接近速度（closing speed）”；缩短强制 `RECOVER` 时长，冲刺结束后按双方朝向优势动态决定继续压迫或拉开。

### 2. 三个代码级细节漏洞

5. **`CHARGE` 状态名存实亡（死代码）**
   - `_reconsider_hunt()` 通过 `_is_dash_opportunity(snap)` 进入 `CHARGE`，紧接着同一拍的 `_act()` -> `_try_fire_dash(snap)` 用同一份 `snap` 再次判定必然通过，当场发射并切到 `RECOVER`。`MIN_DWELL[CHARGE] = 0.15` 和 `CHARGE_GIVE_UP_TIME = 0.3` 永远不会生效。
   - **修复**：若需要“短暂蓄力/锁头前摇”（提升人类玩家读招体验），应在进入 `CHARGE` 的下一拍才允许发射；若“对准即冲”，则删掉多余常量简化状态机。
6. **靠墙与角落行为退化**
   - `_clamp_into_arena()` 仅把目标点夹回矩形内，高速逼近墙面时不会提前沿墙切向拐弯，容易撞墙失速；`EVADE` 在角落两侧出界时也会继续贴墙。
   - **修复**：引入边缘排斥/切向滑墙修正力，角落闪避优先向场地中心方向偏折。
7. **击杀对手后 5.2 秒空窗期原地发呆**
   - 对手死亡后 AI 会停在“最后目击点”不动。去掉 `Enemy` 捡分后，这段时间应主动巡航回场地中线/中心区域占据先手并保持基础航速。

---

## 二、移除 `Enemy` 与计时模式后的减法清单

聚焦纯 1v1 搏斗后，可优先清理以下冗余模块，让代码更短、规则更纯：

- **可移除文件**：`Scene/Player/enemy.gd` / `.tscn`、`Scene/Player/enemy_component.gd` / `.tscn`、`Scene/game_mode.gd`、`assets/Shader/enemy_border.gdshader`（以及 `TimeComponent` 中的倒计时分支，仅保留正计时或按回合计分）。
- **AI 模块瘦身**：
  - `ai_brain.gd`：删除 `State.COLLECT`、`PICKUP_ABANDON_DISTANCE`、`is_timed_mode`、`_try_collect()`；
  - `ai_perception.gd`：删除 `_enemies_container`、`_nearest_pickup()`；
  - `ai_snapshot.gd`：删除 `has_pickup`、`pickup_position`、`pickup_distance`；
  - `ai_input.gd`：删除 `enemies_container`、`is_timed_mode` 注入字段；
  - `ai_difficulty.gd`：重定义 `aggression` 为纯 1v1 进攻倾向（绕侧半径、冲刺果断度、闪避敏感度）。
- **顺手补齐 UI 入口**：`ModeChoose` 移除模式与时长选项后，可改为“双人本地 vs 单人 AI”+“AI 难度（Easy / Normal / Hard）”或“大脑类型（规则状态机 / RL 模型）”选择（目前 `AiDifficulty` 写好了三档预设但 UI 上没有入口）。

---

## 三、核心架构设计：行为逻辑接口 + 可插拔大脑（FSM / RL）

你已经有了 `InputSource`（`Player` 只认它）和 `AiPerception` / `AiSnapshot`（世界观测只读层），**只需要在 `AiInput` 和具体决策之间抽一层极薄的大脑接口 `AiBrainBase`（或 `AiPolicy`）**，就能无缝切换“规则状态机大脑”和“强化学习大脑”，同时共享同一套物理、感知、调试可视化与 `ai_bench` 压测框架。

### 1. 分层数据流

```text
世界节点 (Players, Arena)
        │
        ▼
  AiPerception          ← 唯一接触场景节点的地方，输出只读 AiSnapshot
        │
        ▼
    AiInput             ← 统一负责：感知节拍、反应延迟回放、决策日志、调试转发
        │  注入任意大脑实现（AiBrainBase）
        ├──────────────────────────────┐
        ▼                              ▼
  RuleBrain (FSM)               RlBrain (PPO / MLP)
  状态机 + 惯性制导              相对观测编码 → 神经网络推理
        │                              │
        └──────────────┬───────────────┘
                       ▼
                   AiAction
          (move_dir: Vector2, dash: bool)
                       │
                       ▼
                  Player 实体
        （物理帧统一消费，复用现有 dash()）
```

### 2. 极简接口契约（遵循 `TASTE.md`：明确、无黑盒）

- **`AiAction`（纯数据，继承 `RefCounted`）**
  - `move_direction: Vector2`（归一化或摇杆力度向量）
  - `wants_dash: bool`（本拍是否触发冲刺）
  - 可选调试字段：`state_label: String`、`target_point: Vector2`、`contact_point: Vector2`（让 `AiDebugOverlay` 不管插的是 FSM 还是 RL 都能照常按 F3 显示）。
- **`AiBrainBase`（大脑抽象基类，继承 `RefCounted`）**
  - `reset(arena: Rect2, rng: RandomNumberGenerator) -> void`
  - `decide(snap: AiSnapshot, dt: float) -> AiAction`
  - `get_debug_info() -> Dictionary`（可选，供 F3 展示状态名或动作置信度）
- **职责边界**：
  - 大脑**绝不接触场景树节点**，只吃 `AiSnapshot` 吐 `AiAction`；
  - 这样同一个 `AiInput` 只需要换一个 `brain` 实例，就能实现“规则 AI vs 人类”、“RL AI vs 人类”、“规则 AI vs RL AI（在 `ai_bench.gd` 自动打 100 局出胜率报告）”。

---

## 四、强化学习（RL）接入可行性分析与防踩坑指南

你直觉很准：**这个场景用纯端到端 RL 确实有一定难度，但完全可行，而且非常适合做成开源教学亮点。**

### 1. 难点在哪里（为什么直接套 PPO 容易“原地转圈”）
1. **移动即瞄准的强耦合**：头部朝向完全由速度矢量决定，加上大惯性，随机探索阶段很难碰巧完成“加速 → 甩尾对准 → 冲刺命中”这一连串动作，稀疏奖励（仅击杀 +10）下几乎学不出有效策略。
2. **混合动作空间**：连续 2D 移动 + 离散冲刺，纯连续策略不容易学好冲刺触发点。
3. **非平稳自博弈**：直接让两个未训练的 RL 互相打，容易陷入互不靠近的退化均衡。

### 2. 让 RL 真正训出来的四个关键设计

1. **观测必须用“相对坐标系”（约 12～14 维向量，归一化到 `[-1, 1]`）**
   - 绝不喂绝对坐标 `(x, y)`，否则换个角落就认不出来。
   - 推荐观测向量：
     - 相对位置 `(opponent_pos - self_pos) / arena_diag`（2 维）
     - 自身速度 `self_vel / max_speed`（2 维）
     - 对手相对速度 `(opponent_vel - self_vel) / max_speed`（2 维）
     - 自身朝向与“指向对手连线”的 `cos / sin`（2 维）
     - 对手朝向与“指向我连线”的 `cos / sin`（2 维，决定对方是否在瞄准我）
     - 到上下左右四面墙的归一化距离（4 维）
     - 可选：是否正在冲刺 / 冲刺冷却状态（1 维）
2. **动作空间先离散化（或采用“分层 RL”）**
   - **方案 A（端到端离散，最稳）**：`Discrete(18)` = （8 个方向 + 静止）×（不冲刺 / 冲刺），每 3～4 个物理帧决策一次（`action_repeat = 3~4`）。
   - **方案 B（分层 RL，更容易训出高手感）**：底层用你写好的“惯性速度补偿 Steering”执行移动，RL 大脑只需要在离散战术意图里做选择（如：直追 / 左绕侧 / 右绕侧 / 急刹拉距 / 冲刺 / 垂直闪避）。这样既好玩又收敛极快，还能直接和纯规则状态机做对比实验。
3. **课程学习（Curriculum）+ 轻量奖励塑形**
   - **阶段 1**：打静止靶 / 慢速绕圈靶（复用 `tests/ai_smoke.gd` 的 `CircleMover`）→ 先学会“把头对准并撞死目标”。
   - **阶段 2**：打不同难度的 `RuleBrain`（Easy → Normal → Hard）→ 学会闪避与绕侧。
   - **阶段 3**：历史模型池自博弈（Self-Play + 混入规则 AI 防遗忘）。
   - **奖励设计**：击杀 `+10.0`、被杀 `-10.0`；每步微小塑形（如船头对准对手且在有效距离内 `+0.01`，撞墙或长时间速度过低 `-0.01`，时间衰减 `-0.002` 逼迫主动进攻）。
4. **训练与开源部署解耦（推荐零依赖部署方案）**
   - **训练期**：写一个约 150 行的 GDScript ↔ Python TCP 桥接（接入 `Gymnasium` + `Stable-Baselines3 PPO`），直接复用 `ai_bench.gd` 的无头高速步进（注意先将 `player.gd` 的头部判定区移入 `_physics_process`，即可解除 `max_physics_steps_per_frame = 1` 限制，无头训练速度可再提数倍）。
   - **部署期**：小规模 MLP（例如 `14 → 64 → 64 → 18`，`tanh` 激活）训练完成后，**将权重导出为纯 JSON 文件**，在 `RlBrain` 里用 ~30 行纯 GDScript 矩阵乘实现前向推理。
   - **巨大优势**：不引入 C#/.NET 插件、不破坏 Web 导出、**初学者克隆仓库后无需安装 Python/PyTorch/ONNX，打开 Godot 就能直接和训好的 RL 大脑对战**，同时还能看到训练脚本与对比数据。

---

## 五、推荐实施顺序

1. **第一步（前置清理）**：先把 `player.gd` 的头部判定区移入 `_physics_process`，并清理项目高优先级 Bug，移除 `Enemy` 与计时模式。
2. **第二步（抽象接口）**：抽出 `AiAction` + `AiBrainBase`，把现有 `AiBrain` 改名为 `RuleBrain` 接上接口，确认 `tests/ai_smoke.gd` 与 `tests/ai_bench.gd` 全绿。
3. **第三步（打磨规则大脑基线）**：落地“惯性速度抵消 + 绕侧切角 + 冲刺 2x 提前量 + 修复 `CHARGE`”，用 `ai_bench.gd` 验收 100 局 3 杀完赛率显著提升。
4. **第四步（接入 RL 大脑）**：基于同一个 `AiBrainBase` 接口接入 `RlBrain` 与 Python 训练桥，完成“规则大脑 vs RL 大脑”的 100 局胜率对照实验并把推理权重以 JSON 形式合入仓库。


---

## 六、补充设计：差异化性格（人格池）与多智能体破对称

在纯 1v1 镜像对局（AI vs AI 看海模式、以及未来的 RL 自博弈训练）中，如果双方共享完全同构的策略与参数，很容易陷入**“对称锁相（Phase-Locking）”**——同时出剑、同时冷却、动作复读。

除了在 `RuleBrain` 内部加入感知相位错开、停留时间抖动、出剑距离浮动和正面骗冲刺外，后续在 **看海模式与 RL 训练期** 建议引入**差异化性格 / 风格池（Persona Pool）**：

1. **规则 AI 差异化性格预设（基于 `AiDifficulty` 扩展）**
   - **激进压迫型（Rusher）**：高 `aggression`、高 `dash_trigger_distance`、低骗招概率，倾向持续逼近抢先手。
   - **稳健反打型（Counter / Baiter）**：低 `aggression`、高骗招概率、偏好绕侧切角，诱导对手先交冲刺后再抓冷却虚弱期反杀。
   - **游击拉扯型（Skirmisher）**：更敏感的 `DISENGAGE` 拉距阈值，强调大范围换位与中远距切入。
2. **对 RL 训练的直接价值**
   - **防策略过拟合与退化均衡**：如果 RL 只和同一套默认 `RuleBrain` 对打，容易学出只针对该固定阈值的“逃课招”。让训练环境每局随机抽选不同性格的 `RuleBrain` 陪练，再混入历史 RL 快照池（Fictitious Self-Play），能逼迫 RL 学出真正通用的博弈直觉（拉扯、骗冲刺、抓冷却）。
   - **推理期破对称**：RL vs RL 看海模式中，可通过不同温度系数（`temperature`）采样动作，或让 1P/2P 加载不同训练阶段/不同奖励权重的权重文件（如“进攻型 RL” vs “防守反击型 RL”），保证观战体验的丰富度。

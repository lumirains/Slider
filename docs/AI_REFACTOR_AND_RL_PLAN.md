# Slider AI 地基拆分、目标朝向飞控层与强化学习设计方案

- **编写日期**：2026-12-03（二轮深度设计，基于 commit `5c61bc8`）
- **核心议题**：
  1. 现有 `AiBrainBase` / `RuleBrain` 中“目标点”与“地基拆分”的合理性评估
  2. 为什么**地基应接收“目标朝向（期望运动方向）”而非“目标点”**
  3. 兼顾规则 AI（保留目标点）与强化学习（相对极坐标动作空间 + 飞控辅助）的统一架构

---

## 一、核心问题回答：地基用“目标点”合适吗？改成“目标朝向”更好吗？

**结论非常明确：你的直觉完全正确——地基不应该接收“目标点”，应该接收“目标朝向（期望运动方向 `desired_dir`）”！**

### 1. 为什么“目标点 `(x, y)`”不适合作为地基接口？

- **对 RL 来说动作空间太大且不具备平移不变性**：场地是 `1280×720` 的连续平面。如果让 RL 输出目标点 `(x, y)`，离散化时网格粗了瞄不准、细了动作数动辄几百上千极难收敛；输出连续坐标又强依赖绝对位置，左上角学到的走位换到右下角无法复用。
- **对当前规则 AI 来说，目标点的“距离”在底层其实已经被扔掉了**：看 `rule_brain.gd` 第 378 行的 `_steer_toward(snap, goal)`：
  ```gdscript
  var to_goal := goal - snap.self_position
  if to_goal.length() <= ARRIVE_THRESHOLD:
      return Vector2.ZERO
  var desired_vel := to_goal.normalized() * snap.self_max_speed
  var steer := desired_vel - snap.self_velocity * STEER_VELOCITY_CANCEL
  ```
  真正进入惯性补偿公式的，本来就只有**单位方向 `to_goal.normalized()`**（以及是否停车的零向量），目标点的具体距离根本没参与控制计算！

### 2. 改成“目标朝向”后，架构会怎么分层？（经典两层飞控架构）

借鉴机器人/无人机控制的**“决策层（Brain）+ 飞控层（Flight Controller / Steering）”**分离：

```text
                       AiSnapshot (只读世界快照)
                                  │
                 ┌────────────────┴────────────────┐
                 ▼                                 ▼
         RuleBrain (状态机)                 RlBrain (神经网络策略)
  内部照常算 _target_point（F3 可画）      输出相对对手的离散朝向角
  出口转成 desired_dir: Vector2            旋转还原成 desired_dir: Vector2
                 │                                 │
                 └────────────────┬────────────────┘
                                  ▼
                             AiIntent / AiAction
              (desired_dir: Vector2, wants_dash: bool, use_steering: bool)
                                  │
                                  ▼
                    AiFlightController（共享地基飞控）
            ① 惯性侧向速度抵消（desired_vel - vel * k）
            ② 边界防撞 / 微弱向心牵引（非冲刺时生效）
            ③ 翻译成底层推力 move_direction -> Player
```

**这样拆分有三个立竿见影的好处：**
1. **`RuleBrain` 零损失、反而更纯粹**：规则 AI 内部照旧保留 `_target_point`（绕侧点、预测接触点、撤退点、巡航点）和 F3 调试画圈，只负责“战术上我想往哪个方向飞”，不用在 `RuleBrain` 里自己写物理惯性补偿和防撞墙。
2. **`RlBrain` 收敛难度断崖式下降**：地基飞控帮 RL 搞定了最反直觉的物理脏活（`acceleration = 1.0` 下的惯性刹漂与防贴墙），RL 只需要专心学**高阶博弈**（什么时候逼近、什么时候侧闪、什么时候骗冲刺、什么时候抓冷却反杀）。
3. **支持“裸推力 vs 带飞控”对照实验**：只要 `AiAction` 带一个 `use_steering: bool = true` 开关，未来你甚至可以对比“不带飞控的端到端 RL”和“带飞控的 RL”在 `ai_bench.gd` 上的收敛速度与胜率——这对开源教学极有价值。

---

## 二、更好的想法：给 RL 用“相对对手极坐标朝向”编码

如果只是让 RL 输出“世界坐标的 8 个方向（东/南/西/北/四斜向）”，它虽然能跑，但网络必须把“向右闪避”、“向上闪避”、“向左下闪避”分别学 8 遍。

**对 Slider 这种 360° 无重力对称战场，更好的动作编码是「相对对手连线的极坐标朝向」：**

以 **“自己 → 对手”的单位向量 `to_opp`** 为 `0°` 基准轴，把方向离散成 **9 种语义清晰的相对意图**：

| 动作编号 | 相对 `to_opp` 夹角 | 战术含义（与场地绝对方位无关） |
|---|---|---|
| `0` | `0°`（正前） | 直追 / 对准对手身体准备冲刺 |
| `1` / `7` | `+30°` / `-30°` | 小角度切入 / 修正提前量 |
| `2` / `6` | `+75°` / `-75°` | 中距绕侧（Flank），避开正面危险锥 |
| `3` / `5` | `+120°` / `-120°` | 垂直偏后闪避（Evade），躲开对方冲刺线 |
| `4` | `180°`（正后） | 冷却虚弱期全力拉距撤退（Disengage） |
| `8` | 零向量 | 刹停 / 原地稳住速度 |

再与 `{不冲刺, 冲刺}` 组合，整个动作空间只有 **`Discrete(18)`**！

**还原成地基输入只需要一行代码：**
```gdscript
# RlBrain 内部：把神经网络输出的离散索引还原成世界空间 desired_dir
var to_opp := (snap.opponent_position - snap.self_position).normalized()
var desired_dir := Vector2.ZERO if dir_idx == 8 else to_opp.rotated(RELATIVE_ANGLES[dir_idx])
```

**为什么这比世界 8 方向强得多？**
- **天然旋转不变性**：不管对手在东边还是西南边，动作 `0` 永远是逼近、动作 `3/5` 永远是垂直闪避、动作 `4` 永远是冷却撤退，样本效率直接提升 **4～8 倍**。
- **直接对齐你刚做的“冲刺致命 + 冷却虚弱”机制**：网络很快就能学到“对方冷却时选动作 `0/1` 压迫 + 冲刺，自己冷却时选动作 `4/3/5` 拉扯”。

---

## 三、配套观测空间（给 `RlBrain` 的 15 维相对观测向量）

为了与相对动作完全匹配，观测向量也全部转换到**以 `to_opp` 为正前方的局部坐标系**（所有数值归一化到 `[-1, 1]`）：

1. **双方距离**（1 维）：`clamp(dist / 800.0, 0.0, 1.0)`
2. **自身速度在局部坐标下的投影**（2 维）：`forward_speed / 800.0`、`lateral_speed / 800.0`（直接告诉网络“我正以多快速度冲向对手，以及侧漂有多严重”）
3. **对手速度在局部坐标下的投影**（2 维）：`opp_forward / 800.0`、`opp_lateral / 800.0`
4. **自身船头朝向相对 `to_opp` 的 `cos / sin`**（2 维）：`cos == 1` 表示船头正对对手，随时可冲刺
5. **对手船头朝向相对 `to_self` 的 `cos / sin`**（2 维）：`cos == 1` 表示对手正瞄着自己
6. **战斗状态（你新加的核心博弈机制）**（4 维）：
   - `self_dash_cooldown / 1.4`
   - `1.0 if self_is_lethal else 0.0`
   - `opponent_dash_cooldown / 1.4`
   - `1.0 if opponent_is_lethal else 0.0`
7. **边界安全感（局部视角下“前进/右侧”距离墙的余量，或四面墙归一化距离）**（2～4 维）

这套观测只有 **15～17 维**，一个极小的 MLP（`16 → 64 → 64 → 18`）就能轻松吃透，单步推理耗时不到 0.05 毫秒。

---

## 四、训练与开源零依赖部署路线

### 1. 课程学习（防止前期稀疏奖励学不动）
- **阶段 1（瞄准与冲刺基础）**：打 `tests/ai_smoke.gd` 里的绕圈靶（`CircleMover`）→ 学会甩头对准并一击毙命。
- **阶段 2（对抗立回）**：打 `RuleBrain`（Easy → Normal → Hard / Rusher / Counter / Skirmisher）→ 学会骗冲刺、躲冲刺、抓 1.4 秒冷却反杀。
- **阶段 3（自博弈精进）**：历史模型池自博弈（80% 抽历史检查点 + 20% 混打 `RuleBrain` 防止策略退化）。

### 2. 奖励塑形（Reward Shaping）
- **终局/事件奖励**：击杀 `+10.0`、被击杀 `-10.0`、空放冲刺进入 1.4s 冷却且未命中 `-0.3`（防止乱按冲刺）。
- **轻量引导（仅前期或小权重）**：船头对准对手且自身冲刺就绪 `+0.005/step`；自己冷却虚弱期拉开安全距离 `+0.003/step`；时间衰减 `-0.002/step`（防止双方龟缩拖时间）。

### 3. 零依赖开源部署（强烈推荐）
- **训练端**：Python（`Gymnasium` + `Stable-Baselines3 PPO`）通过轻量本地 TCP Socket 连接无头 Godot 进程（`--headless`）。由于你已经把头部判定移入 `_physics_process`，可以把 `max_physics_steps_per_frame` 从 `1` 放开到 `16~32`，无头采样速度可再提数倍。
- **推理端**：训练完成后把两层 `64` 节点的权重导出为纯 JSON 文件（约 30~50 KB），`RlBrain` 用 ~35 行纯 GDScript 做矩阵乘 + `tanh` + `argmax` 即可前向推理。
- **开源收益**：不需要切 C#/.NET 版 Godot，不破坏 Web 导出，**初学者克隆仓库后不装 Python 也能直接在游戏里选择和训好的 RL 大脑对战**。

---

## 五、最小改造步骤建议（暂不动代码，留作行动蓝图）

1. **抽离飞控层 `AiFlightController`（或 `AiSteering`）**：把 `RuleBrain._steer_toward()` 里的惯性速度补偿和微弱向心牵引搬到 `AiInput`（或独立 `RefCounted` 工具类）中；`AiAction` 的 `move_direction` 语义明确为**“大脑期望朝向 `desired_dir`”**，外加 `use_steering: bool = true`。
2. **精简 `RuleBrain`**：`RuleBrain` 保留内部 `_target_point` 与 F3 调试点，出口只输出 `desired_dir = (target - self_pos).normalized()`；同时修复上份审查里的 `process_always = false` 与 `Player.get_facing()`。
3. **补齐 RL 桥与 `RlBrain`**：先实现 `AiObsEncoder`（16 维相对观测）和 `RlBrain`（支持“在线 Socket 模式”与“离线 JSON 权重推理模式”双模式），跑通“规则大脑 vs RL 大脑”的 100 局 `ai_bench` 对照测试。

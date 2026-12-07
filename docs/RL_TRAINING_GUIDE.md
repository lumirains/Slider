# Slider 强化学习（RL）从零落地实战与踩坑复盘

> 本文面向想真正弄懂“如何给 Godot 2D 动作游戏接入强化学习并做到零依赖离线部署”的开发者，完整记录 `Slider` 从 0 到在真实对局中全线击穿规则 AI（Normal 70%–90%、Hard 80%）的架构设计、训练管线与 7 个真实踩过的坑。

---

## 一、为什么这套架构 3 分钟就能训出强 AI？

很多游戏接 RL 训不动，核心原因不是算法不够强，而是**状态空间和动作空间没有利用游戏的几何对称性**。`Slider` 做了三处关键设计，把样本效率直接提升了 5–10 倍：

### 1. 决策层与飞控层分离（`RlBrain` + `AiFlightController`）
- `Slider` 的飞船加速度只有 `1.0`，惯性极大。如果让神经网络直接输出原始推力，它要花几十万步才能学会“提前反向刹漂”。
- 因此我们让 `RlBrain` 与 `RuleBrain` 共用同一套底层飞控 [ai_flight_controller.gd](file:///d:/Projects/GodotProjects/Slider/scene/ai/ai_flight_controller.gd)（自动抵消侧向滑行速度 + 轻柔回中牵引），神经网络只需要专心学**高阶立回**（追击、绕侧、骗冲刺、抓 2 秒冷却反杀、吃增益球）。

### 2. 相对极坐标观测与动作（平移 + 旋转不变性）
所有观测与动作统一由 [ai_obs_encoder.gd](file:///d:/Projects/GodotProjects/Slider/scene/ai/ai_obs_encoder.gd) 定义，以 **“自己 → 对手”的单位向量 `fwd`** 为正前方、`right = (-fwd.y, fwd.x)` 为右方建立局部坐标系：

- **20 维相对观测（全部归一化到约 `[-1, 1]`）**：
  - `[0]`：双方距离（`/ 800`）
  - `[1..4]`：自身与对手速度在局部坐标下的 `(fwd, right)` 投影（`/ 800`）
  - `[5..8]`：双方船头朝向相对连线的 `(cos, sin)`（`cos = 1` 表示正对目标）
  - `[9..12]`：双方冲刺冷却比例（`/ 2.0s`）与无敌状态（冲刺 / 护盾 / 重生保护）
  - `[13..16]`：自身到场地四面墙的归一化余量
  - `[17..19]`：最近增益球存在标志与相对坐标（关闭增益球时填 `0`）
- **18 个离散动作 `Discrete(18)`**：
  - `9` 个相对朝向（`0° / ±30° / ±75° / ±120° / 180° / 刹停`）× `2`（是否触发冲刺）。
  - 好处：**无论对手在东边还是西南边，动作 `0` 永远是直追、动作 `4` 永远是冷却撤退**，不需要把同一套战术在 8 个绝对方向上学 8 遍。

### 3. 轻量网络 + 纯 GDScript 离线推理
- 网络只有两层 64 神经元的全连接 MLP：`20 → 64 (tanh) → 64 (tanh) → 18`，总参数量约 **6,400**。
- 训练完成后用 [export_weights.py](file:///d:/Projects/GodotProjects/Slider/rl/export_weights.py) 导出为约 **133 KB** 的纯 JSON 权重（[ppo_policy.json](file:///d:/Projects/GodotProjects/Slider/scene/ai/weights/ppo_policy.json)），由 [rl_brain.gd](file:///d:/Projects/GodotProjects/Slider/scene/ai/rl_brain.gd) 用纯 GDScript 矩阵乘执行推理（单次约 `0.05–0.15ms`，每 3 物理帧才算一次），**无需 Python、C#/.NET 或插件，桌面端与 Web 端均可直接运行**。

---

## 二、训练管线与三阶段课程设计

### 1. 为什么不直接拿 `main.tscn` 训练？
真实对局场景 `main.tscn` 包含 UI、HUD、5.2 秒复活等待、死亡慢放 `Engine.time_scale` 和每局写磁盘的决策日志，拿来直接训练极慢且状态难重置。
因此我们单独编写了轻量无头服务器 [tests/rl_server.gd](file:///d:/Projects/GodotProjects/Slider/tests/rl_server.gd)：
- 复用真实 `player.tscn` 与 1280×720 四壁碰撞箱，保证物理 100% 与游戏一致；
- **1v1 一血结束一回合**，无 UI、无慢放、无复活等待；
- 通过本地 TCP 换行 JSON 协议与 Python [slider_env.py](file:///d:/Projects/GodotProjects/Slider/rl/slider_env.py) 同步通信；
- `Engine.physics_ticks_per_second = 1200` + `Engine.time_scale = 20.0`（保证 `delta` 恒为 `1/60`），单 Godot 进程实测 **~290–300 RL-steps/s**（15× 实时），用 `SubprocVecEnv` 开 6 进程并发可达 **~1,500 RL-steps/s**，30 万步仅需约 3.5–4 分钟。

### 2. 三阶段课程学习（Curriculum Learning）
直接从零打 `RuleBrain(Hard)` 会因为前期几乎杀不到人（奖励极稀疏）而学不动，因此拆成循序渐进的四步：

| 阶段 | 对手配置 | 训练目标 | 典型步数 |
| :--- | :--- | :--- | :--- |
| **Stage 1** | `circle`（绕圈靶） | 学会基础转向、甩头对准与冲刺击杀 | 24k 步（~25s） |
| **Stage 2a** | `rule (mixed)`，关增益球 | 对阵 5 种规则性格（`normal/hard/rusher/counter/skirmisher`）+ 中盘域随机化，练出扎实立回 | 300k–600k 步 |
| **Stage 2b** | `rule (mixed)`，开增益球 | 激活 `obs[17..19]`，学会争夺与应对 `SUPER_DASH / SHIELD / OVERDRIVE` | 300k 步 |
| **Stage 3** | `selfplay`（80% 历史池 + 20% 规则锚点） | 每 50k 步向 `rl/checkpoints/pool/` 导出新一代 JSON 权重，互相博弈突破规则 AI 天花板，并用 20% 规则 AI 防止策略遗忘 | 300k 步 |

### 3. 奖励函数设计（简单且由终局主导）
- **终局奖励**：击杀 `+10.0`，被击杀 `-10.0`（绝对主导，防止刷分不杀人）；
- **防龟缩与防乱冲**：每步 `-0.005` 时间惩罚；空放冲刺（触发冲刺但未击杀）`-0.35`；
- **轻量塑形**：冷却就绪时船头对准对手 `+0.01 * cos`、缩短距离给微弱正向引导；冷却期被贴脸时拉距给微弱正向引导；开启增益球时拾取增益球 `+0.8`。

---

## 三、实战中踩过的 7 个真实大坑（最值钱的部分）

强化学习工程落地里，**90% 的时间不是在调超参，而是在抓训练环境与真实环境之间的隐蔽差异（Sim-to-Real Gap）**。以下是本项目完整踩过、定位并修掉的 7 个坑：

### 坑 1：`pip install stable-baselines3` 静默把 CUDA PyTorch 覆盖成 CPU 版
- **现象**：环境已有 `torch 2.7.1+cu118`（RTX 3090），执行 `pip install stable-baselines3` 时最新版 `2.9.2` 要求 `torch>=2.8`，pip 自动从 PyPI 拉了 126MB 的 CPU-only `torch 2.15` 覆盖原版。
- **解法**：锁定 `stable-baselines3==2.7.0`（要求 `torch>=2.3`），完整保留本地 CUDA PyTorch。
- **补充经验**：对 `64×64` 这种极小 MLP，SB3 在 CPU 上反倒比 CUDA 更快（省掉了每个小 batch 的 PCIe 拷贝开销），`--device cpu` 是更优默认。

### 坑 2：权重导出校验报错 `max_err = 2.907`（刚好等于 $\ln 18$）
- **现象**：导出 JSON 后校验 PyTorch 与 NumPy 输出，发现每个元素都差了同一个常数 `~2.907`。
- **原因**：`policy.get_distribution(obs).distribution.logits` 在 PyTorch `Categorical` 里存的是 **`log_softmax(raw_logits)`**，而 `action_net` 输出的是未归一化的 `raw_logits`（18 个均匀动作的 $\ln 18 \approx 2.890$）。
- **解法**：校验时直接取 `policy.action_net(policy.mlp_extractor.forward_actor(features))`，最终 PyTorch、NumPy、GDScript 三端误差压到 **`3e-6` 量级**。

### 坑 3：Sim-to-Real 落差 #1 — 训练 0ms 延迟 vs 真实对局 180ms 延迟
- **现象**：训练服里对 `RuleBrain(Normal)` 胜率飙到 **100%**，但放进真实 `ai_bench` 只打了个 **`8 : 12`（40%）**。
- **原因**：`main.tscn` 里 `AiInput` 默认带 `reaction_delay = 0.18s`（约 11 帧前的快照），高速飞船 0.18s 内位移可达 **144px**！0ms 训出来的策略冲刺时机全慢半拍。
- **解法**：在 [rl_server.gd](file:///d:/Projects/GodotProjects/Slider/tests/rl_server.gd) 补上与 `AiInput` 同款的 **180ms 快照延迟队列**，让网络原生学会带延迟的提前量预测；重训后真实对局胜率立刻从 **40% → 65%**。

### 坑 4：单对手过拟合（灾难性遗忘）
- **现象**：从 `Normal` 切到只打 `Hard` 续训 250k 步后，对 `Hard` 赢到 **65%**，但回头打 `Normal` 反而从 65% 暴跌回 **35%**。
- **原因**：`Hard` 极度激进（`aggression=0.8`），网络特化成了专门反制猛冲的策略，忘了怎么打偏保守的 `Normal`。
- **解法**：在训练服加入 `--difficulty mixed`，每局从 `normal / hard / rusher / counter / skirmisher` 5 种性格中随机抽对手，彻底消除单对手过拟合。

### 坑 5：未训练的输入槽位在真实对局里注入随机噪声
- **现象**：关闭增益球训练时 `obs[17..19]` 恒为 `0`，但真实 `ai_bench` 开局 4 秒后刷出增益球，这 3 维突然变成非零值，导致 `RlBrain` 4 秒后动作发疯。
- **原因**：训练全程输入为 0 的特征，对应的第一层权重 `W[:, 17:20]` 梯度恒为 0，**永远停留在随机初始化状态**！一旦推理时喂入非零值，就会把随机噪声直接乘进隐藏层。
- **解法**：在 JSON 权重头写入 `"use_powerups": false/true`，[rl_brain.gd](file:///d:/Projects/GodotProjects/Slider/scene/ai/rl_brain.gd) 在 `use_powerups == false` 时强制将 `obs[17..19]` 清零。仅修这一处、零重训就把 `Normal` 胜率从 45% 拉到 60%、`Counter` 从 30% 拉到 45%。

### 坑 6：`SceneTree._physics_process` 跑在子节点之前导致“少跑 1 帧 + 时钟快 1.5 倍”
- **现象**：用 `SceneTree._physics_process` 计数 3 个物理帧后设 `paused = true`，结果在日志里发现冲刺冷却每步只降 `0.0167`（2 帧）而不是 `0.025`（3 帧）！
- **原因**：Godot 中 `SceneTree._physics_process` 先于树内节点执行。第 3 步计数归零时就把 `paused = true` 设上了，导致所有 `Player` 跳过了第 3 帧！结果训练服实际以 **30Hz（2 帧）** 决策，且 `_sim_time` 比真实物理快 **1.5 倍**，把 `0.18s` 延迟偷偷压缩成了 `0.12s`。
- **解法**：在 `_world` 最末尾挂载一个普通的 `pausable` 子节点 `StepSentinel`，由它在所有 `Player` 真正执行完本物理帧后再递减步数并暂停。

### 坑 7：开局第 0 帧猛冲逃课（Opening Cheese）
- **现象**：训练服里 `deterministic=True` 竟然打出 **120 / 120（100%）**，但放进真实 1 杀局却只有 ~55%。二分排查抓到日志实锤：`g=1 win=P2 ticks=29 p1_cd=1.77 p2_inv=true`——RL 第 0 帧就从 625px 外盲目交冲刺！
- **原因**：训练服每局都固定左右静止出生且 RL 永远在第 0 帧抢先出手，网络学出了一套“第 0 帧冲刺偷死还没起步的规则 AI”的脆弱套路；进了真实对局，只要 `AiInput` 随机相位晚 1–2 帧，或进入复活后的高速中盘缠斗，提前交完冲刺的 RL 就会被 `Hard` 直接反杀。
- **解法**：在 [rl_server.gd](file:///d:/Projects/GodotProjects/Slider/tests/rl_server.gd) 引入**域随机化**（50% 标准静止开局 + 50% 全场随机位置与 150–650 px/s 随机初速度），并把空放冲刺惩罚从 `-0.15` 提到 `-0.35`，从零重训。虽然训练胜率从“虚假的 98%”降到了“真实的 77%”，但真实 `ai_bench` 全线暴涨到：**Normal 90%、Rusher 75%、Counter 75%、Hard 65%（开启增益球后 Hard 进一步升至 80%）**！

---

## 四、常用复现与迭代命令速查

```powershell
$py = "D:\Tools\Anaconda\envs\slider_rl\python.exe"
$godot = "D:\Tools\GodotEngine\4.7.2\Godot_v4.7.2-stable_win64_console.exe"

# 1. 环境与 TCP 通信冒烟（单进程吞吐检查）
& $py rl/smoke_test.py

# 2. Stage 2：对阵 5 性格规则池（开启增益球）
& $py rl/train_ppo.py --opponent rule --difficulty mixed --powerups `
  --timesteps 300000 --n-envs 6 `
  --save rl/checkpoints/ppo_stage2_powerups `
  --export scene/ai/weights/ppo_policy.json

# 3. Stage 3：历史模型池自博弈（80% 历史池 + 20% 规则锚点，每 50k 步入池一代）
& $py rl/train_ppo.py --opponent selfplay --powerups `
  --timesteps 300000 --n-envs 6 --snapshot-every 50000 `
  --load rl/checkpoints/ppo_stage2_powerups.zip `
  --save rl/checkpoints/ppo_stage3_selfplay `
  --export scene/ai/weights/ppo_policy.json

# 4. 真实 main.tscn 批量对照验收（可换 normal / hard / rusher / counter）
& $godot --headless --path . --script res://tests/ai_bench.gd -- --games=20 --p1=rl --p2-diff=hard
```

> **后续调优心法**：如果某次改动后“训练胜率很高但真实 `ai_bench` 很低”，不要急着加网络层数或拉长训练步数——先像本文坑 3/5/6/7 一样，把训练服与真实对局的**物理步长、反应延迟、初始状态分布、特征掩码**逐项对齐，通常一针见血。

# Slider 项目代码审查报告

- **审查日期**：2026-12-03
- **项目路径**：`D:\Projects\GodotProjects\Slider`
- **审查范围**：全量 GDScript（`Scene/`、`tests/`）、核心场景配置（`.tscn`）、全部 Shader（`assets/Shader/`）、`project.godot` 及早期原版基线（Git commit `007e960`）
- **关联文档**：AI 敌人专项审查、纯 1v1 瘦身与可插拔大脑（状态机 / 强化学习）方案见 `docs/AI_REFACTOR_AND_RL_PLAN.md`

---

## 一、总体评价

当前版本的工程骨架非常清晰：`InputSource` 契约解耦、物理帧与渲染帧分离、确定性 `match_rng` 注入、无头自动化测试（`script_check` / `music_check` / `ai_smoke` / `ai_bench`）、全量自写 MIT Shader 与 BGM、以及强调“为什么这么设计”的中文文件头注释，都已经远超一般小型开源项目。

以下列出除 AI 决策逻辑外，项目主体代码与开源准备中实际存在的问题。

---

## 二、当前代码问题清单（不含 AI 逻辑专项）

### 1. 高优先级（明确 Bug / 竞态 / 异常路径）

1. **`Enemy` 出生 1 秒内死亡会重新开启碰撞**（`Scene/Player/enemy.gd`）
   - `_ready()` 在 `await get_tree().create_timer(SPAWN_GRACE_TIME).timeout` 之后直接执行 `call_deferred("_enable_collision")`，未检查 `_is_dying` 或 `is_instance_valid(self)`。
   - 若敌人在出生后 1 秒内因结算（`_on_gameover()`）或其他路径进入消散流程，1 秒后会把正在淡出的敌人碰撞体重新打开，玩家撞上仍会得分。
   - **修复**：在 `await` 后检查 `if not is_instance_valid(self) or _is_dying: return`，并在 `_enable_collision()` 开头加 `if _is_dying: return`。（注：若后续移除 `Enemy` 单位，此文件可直接删除。）

2. **`OptionMenu` 静音/全屏状态未同步 + ESC 快捷键错位**（`Scene/UI/option_menu.gd`、`Scene/UI/option_menu.tscn`、`project.godot`）
   - **状态双轨**：用本地变量 `var _is_muted := false` 另存静音状态，`_ready()` 未读取 `MusicPlayer.stream_paused` 与 `DisplayServer.window_get_mode()` 初始化按钮文本。静音后返回主菜单再打开选项面板，按钮会重置为 `"Normal Audio"`，再次点击状态反转。
   - **按键错位**：`_input()` 注释写“吃掉这次 ESC”，但代码监听的是 `pause`（在 `project.godot` 中 `pause` 绑定的是 **Space**，**ESC** 绑定的是 `exit`），导致在选项面板按 ESC 关不掉，按空格才会关。
   - **修复**：删掉 `_is_muted`，`_ready()` 直接以 `MusicPlayer.stream_paused` 与当前窗口模式作为唯一事实来源刷新按钮文字；`_input()` 改为响应 `exit`（或同时支持 `exit` / `pause`）。

3. **限时模式时长可减到 `0:00`，导致开局 1 秒即 Game Over**（`Scene/UI/mode_choose.gd`、`Scene/UI/time_component.gd`）
   - `_on_minus_pressed()` 使用 `maxi(0, _duration - TIME_STEP)` 允许将时长减至 `0`。
   - 开局调用 `count_down.start(0)` 时，Godot 4 的 `Timer.start(0)` 会回退为节点默认 `wait_time`（默认为 `1.0` 秒），表现为选择 `0:00` 却跑 1 秒即结算。
   - **修复**：下限改为 `maxi(TIME_STEP, _duration - TIME_STEP)`。（注：若后续移除计时模式，此逻辑一并移除。）

4. **转场 `await SceneLoader.cover()` 期间缺少防重入保护**（`main_menu.gd`、`mode_choose.gd`、`option_menu.gd`、`scene_loader.gd`）
   - `cover()` 渐入耗时 0.3 秒，期间按钮未禁用、也无转场锁：主菜单连点 `Option` 会叠出多个 `OptionMenu` 与多层遮罩；`ModeChoose` 连点 `Start` 会多次发出 `mode_selected`，导致重复播种、建多份日志并多次重绑输入源；`OptionMenu` 连点 `Back` 会叠多层遮罩。
   - **修复**：在 `SceneLoader` 增加 `_is_transitioning` 守卫，或在按钮回调入口禁用按钮/加一次性锁。

5. **3 首新增 BGM 缺少 `.mp3.import` 导入文件**（`Scene/UI/music_player.gd`、`assets/`）
   - `PLAYLIST` 中的 `Orbital Glide.mp3`、`Zero-G Duel.mp3`、`Deep Space Drift.mp3` 尚未生成 `.mp3.import`。未在编辑器打开或执行 `--import` 前，无头测试 `tests/music_check.gd` 或直接导出会加载失败。

6. **双杀与结算期间的 Tween / 复活计时器竞态**（`Scene/main.gd`、`Scene/Player/player.gd`）
   - 两名玩家在 0.4 秒内先后死亡时，两份 `Player.die()` 会并发改写全局 `Engine.time_scale`，两次 `die_effect()` 也会并发抢占 `back_ground.scale` / `offset`。
   - 限时模式 `_on_game_over()` 未停止 `respawn_timer_1 / 2`，`_on_player_die()` 协程醒来后未判断 `_is_game_over` 仍可能调用 `add_player()`。
   - **修复**：在 `main.gd` 中统一持有镜头/慢放 Tween（新起前 `kill()` 旧 Tween）；结算时停掉复活计时器并在 `add_player()` 前检查 `_is_game_over`。

### 2. 中优先级（物理一致性 / Shader 细节）

7. **头部伤害判定区仍在渲染帧 `_process` 更新**（`Scene/Player/player.gd`、`Scene/Player/player.tscn`）
   - `player.gd` 注释称 `head.position / rotation` 是“纯表现”，但 `player.tscn` 中伤害判定区 `Inspector`（`Area2D`）是 `Head` 的子节点。这意味着物理碰撞盒位置是在渲染帧更新的，导致 60Hz 与 144Hz 判定存在细微差异，也是 `tests/ai_bench.gd` 被迫将 `max_physics_steps_per_frame` 锁死为 `1` 的根源。
   - **修复**：把 `head.position` / `head.rotation` 的更新移入 `_physics_process()`。

8. **限时模式计时器未对齐物理相位**（`enemy.gd`、`enemy.tscn`、`enemy_component.tscn`、`time_component.tscn`）
   - 玩家冲刺、死亡慢放、复活计时已对齐物理相位，但敌人与限时模式相关计时器仍走渲染帧（IDLE）。若决定移除计时模式和 `Enemy`，此项自动消失。

9. **Shader 细节与命名规范**（`assets/Shader/`、`Scene/UI/fore_ground.tscn`）
   - **拼写错误**：`crt_moniter.gdshader` 及 `fore_ground.tscn` 节点名 `CRTMoniter`（应为 `monitor`）；`option_menu.tscn` 初始文本 `"FullScreen"` 与脚本 `"Fullscreen"` 大小写不一致。
   - **坐标混用**：`crt_moniter.gdshader` 第 94 行 `roll_shift` 使用 `1.0 - UV.x`，而上方 `overlay = true` 时采样的是 `base_uv = SCREEN_UV`，建议统一为 `1.0 - base_uv.x`。
   - **动态循环上限**：`in_game_background.gdshader` 第 37 行 `for (int i = 0; i < steps; i++)` 直接以 uniform 为循环边界，建议加常量硬上限 + `break` 以兼容 Compatibility/WebGL。
   - **转场性能**：`change_scene.gdshader` 单像素约 50+ 次 `simplex_noise` 采样，1280×720 独显无压力，4K 或核显设备上需留意帧率。

### 3. 低优先级（解耦、整洁度与开源收尾）

10. **`EnemyComponent` 通过 `%TimeComponent` 隐式耦合兄弟节点**（`Scene/Player/enemy_component.gd` 第 36 行）：跨场景唯一名抓取 `Main` 下的兄弟节点，无法独立实例化测试。（若移除 `Enemy` 则直接删除。）
11. **零散清理项**：
    - `tests/ai_smoke.gd` 第 52 行 `var _next_sample_at := 0` 未使用；
    - `Scene/opponent.gd` 第 17 行注释仍称 `ai_input.gd` 是“桩”，已过时；
    - `Scene/main.gd` 第 51–53 行 `@onready` 节点变量缺少静态类型标注；
    - `Scene/main.gd` 对局中按 ESC（`exit`）直接退回主菜单，无确认也未先唤出暂停菜单，容易误触；
    - `logs/` 目录已积累 311 份 `ai_decisions_*.log`（已 `.gitignore`），可按需清理。
12. **开源面向初学者的收尾清单**：
    - **Godot 版本**：`project.godot` 当前标记为 `4.7`（开发/预览版），建议确认是否降回稳定版或在 `README.md` 醒目标注版本要求；
    - **隐藏过程目录**：根目录的 `.zcode/` 为个人 AI 工作流过程文件，开源前建议加入 `.gitignore` 并移出仓库；
    - **同步 `README.md`**：更新脚本数量、补全 AI 模块与 `tests/` 的阅读路线、补上键位操作说明与实机截图/GIF；
    - **素材收尾**：完成 `CREDITS.md` / `docs/ROADMAP.md` 第 0 节中残留的图标替换、ID3 清理与实机 Shader 复看。

---

## 三、早期原版代码质量评估（排除近期 AI 改造与 AI 对手逻辑）

对照 Git 历史中 2025-12-06 的原始提交 `007e960`（共 13 个原始 `.gd` 脚本，位于 2026-11-27 重构之前），可以客观评估早期版本的代码质量：**玩法直觉与组件拆分意识高于一般初学者，但工程边界、数据建模与引擎底层时序还停留在“先让它跑起来”的初中级原型阶段。**

### 做得好的地方
- **组件化直觉很早就对了**：主动拆出 `VelocityComponent`、`EnemyComponent`、`TimeComponent`、`Inspecter`，没有把所有代码堆进巨型脚本。
- **游戏手感（Game Feel）打磨扎实**：惯性运动用了帧率无关的指数阻尼 `1 - exp(-a * dt)`；冲刺做了 2.0x 爆发 + 0.2x 收尾；死亡配了 `Engine.time_scale` 慢放与推镜；转场遮罩挂到 `root` 防切场景闪白；敌人有 1 秒出生保护与 2 倍速粒子消散。
- **熟悉 Godot 4 实用特性**：会用 `%UniqueName`、`call_deferred` 处理物理回调、`set_input_as_handled()` 防弹窗按键穿透。

### 明显短板
- **物理帧与渲染帧混用**：原版 `player.gd` 把加速与 `move_and_slide()` 全放进 `_process()`，`velocity_component.gd` 直接取 `get_process_delta_time()`。
- **数据建模偏随意、同一概念双轨**：`player_id: bool` 表示 1P/2P；模式同时维护 `select_mode: String` 与 `game_mode: bool`；`OptionMenu` 本地 `mute_flag` 与 `MusicPlayer.stream_paused` 脱节。
- **跨节点耦合与全局查找**：`inspecter.gd` 反调 `owner.show_hit()` 和 `get_tree().get_first_node_in_group("main")`；`mode_choose.gd` 直接 `owner.mode.emit(...)`；`enemy_component.gd` 既按组查找又跨场景抓 `%TimeComponent`。
- **边界与并发安全欠缺**：双人共用一个 `respawn_timer`；`player.die()` 未防重入且未关碰撞层；静止按冲刺原地僵直 0.2 秒；转场代码在 4 处复制粘贴；`await` 协程普遍缺少防重入与状态检查。
- **命名与细节偏糙**：`inspecter.gd`、`enemy_scence_instance`、`Windowe`、`crt_moniter.gdshader`，以及 `enemy.gd` 挂在 `StaticBody2D` 上却写 `extends Node2D`。

### 历史对照结论
当前审查出的 6 个高优先级问题中有 4 条（`Enemy` 出生保护竞态、`OptionMenu` 状态双轨与 ESC 错位、`ModeChoose` 0 秒下限、转场缺少防重入）以及“头部判定区在 `_process` 更新”，均是从 2025 年原版遗留至今的老问题；而 2026-11-27 的重构已经清掉了最致命的结构债（物理帧混用、双人共用复活计时器、全局组查找、转场重复代码）。

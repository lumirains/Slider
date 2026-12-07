# Slider

一款快节奏、零重力的 2D 飞船撞击街机游戏——**零手绘美术素材**，全部画面由 **Godot 原生粒子系统（`GPUParticles2D`）、自定义 Shader 与程序化矢量绘图（`_draw()`）** 构成。

![Slider 实机演示](docs/media/gameplay.gif)

> **警告：检测到严重系统故障。**
>
> - 曲率引擎点火失败……
> - 转向辅助离线……
> - 制动系统彻底损毁……
> - 能量护盾严重受损……
>
> **撞角（Power Spike）重启成功。雷达阵列上线。**
>
> 你的**船头撞角**几乎坚不可摧且触之即毁，而失去护盾的**主船身**则极度脆弱。利用零重力惯性与冲刺无敌帧，在对手撞碎你之前抢先终结他们。

---

## 🎮 核心玩法与特色

- **纯鼠标极简街机操控**：鼠标移动牵引飞船，**左键 / 右键**触发带**短暂无敌帧**的高速冲刺（`2.0s` 冷却），搭配旋转四芒星自定义光标、冷却充能环与就绪回弹动效。
- **三种单人 / 观战模式（支持 2–8 船混战）**：
  - **Human vs AI（1v1）**：与状态机 AI 正面对决。
  - **Human vs N AI**：自定义参战人数的多人混战。
  - **AI Brawl**：全 AI 霓虹混战看海模式。
- **多增益叠加系统**：拾取场地增益球可同时叠加 **Super Dash（超频冲刺·金）**、**Shield（护盾无敌·青）** 与 **Overdrive（暴走超频·粉）**——船身显示多层同心倒计时光环，底部拔河进度条同步融合多重 Shader 特效与火花喷发。
- **纯粒子与 Shader 视觉**：飞船、命中爆裂、增益球、CRT 扫描线与死亡故障反馈、复活信标、底部能量拔河条全部由代码、粒子与 Shader 驱动，无任何手绘贴图。
- **实时选色与黄金角配色**：在 Option 菜单的动态演练面板中可自由切换 8 种玩家霓虹配色并实时预览；所有 AI 在玩家色相基础上按黄金比例角（`0.618`）自动错开，永不撞色。
- **多端畅玩**：提供经自定义纯 2D 模板瘦身的 **Windows 单文件 EXE** 与 **WebGL 2 浏览器版**（同步发布于 [itch.io](https://lumirains.itch.io/slider)）。

![Option 动态演练与选色面板](docs/media/option_demo.png)

---

## 🕹️ 操作说明

| 按键 | 功能 |
| :--- | :--- |
| **移动鼠标** | 朝四芒星光标方向加速转向 |
| **鼠标左键 / 右键** | 冲刺（冲刺期间无敌） |
| **Space** | 暂停 / 继续 |
| **Esc** | 返回上一级 / 主菜单 |
| **F3** | 开关 AI 感知与目标点调试叠加层 |

---

## 🛠️ 运行与测试

- **引擎版本**：Godot **4.7.2**（纯 GDScript，MIT 协议；第三方字体与音乐许可见 [CREDITS.md](CREDITS.md)）。
- **本地运行**：使用 Godot 4.7.2 打开本项目直接运行（桌面端默认 `Forward Plus`，Web 导出自动切换为 `Compatibility / WebGL 2`）。
- **无头自动化校验**：
  ```bash
  godot --headless --path . --script res://tests/script_check.gd
  godot --headless --path . --script res://tests/ai_smoke.gd
  godot --headless --path . --script res://tests/music_check.gd
  godot --headless --path . --script res://tests/ai_bench.gd -- --games=5
  ```

---

## 📂 代码导读

项目结构刻意保持扁平清晰，建议按以下顺序阅读：

1. `scene/ui/main_menu.tscn` + `main_menu.gd` — 最薄入口：按钮回调与场景切换。
2. `scene/main.tscn` + `main.gd` — 对局编排：生成玩家与 AI、管理比分、增益球、复活信标与镜头反馈。
3. `scene/player/player.tscn` + `player.gd` — 飞船实体：物理帧位移、冲刺无敌、多层增益、宽容判定与黄金角粒子配色。
4. `scene/player/velocity_component.gd` & `inspector.gd` — 零重力惯性运动与船头命中上报。
5. `scene/ai/` — 解耦的 AI 架构（`ai_perception.gd` → `ai_snapshot.gd` → `ai_brain_base.gd` / `rule_brain.gd` → `ai_flight_controller.gd`），已为后续 RL 训练预留接口。
6. `scene/ui/` & `assets/shader/` — 底部拔河 HUD（`hud_buff_bar.gdshader`）、CRT 后处理（`crt_moniter.gdshader`）与 Option 动态演练面板（`controls_guide.gd`）。

# CREDITS

各素材的来源与许可记录。代码与自写素材以 `LICENSE`（MIT）授权，第三方素材按各自许可授权。
每个 shader 文件头部也有一行式的来源/许可/修改说明。

**挂起说明：shader 相关条目为挂起状态**——重写的两个（border / enemy_border）等用户复看，原版的三个（change_scene：Balatro 移植未获授权；in_game_background：Shadertoy 默认 CC BY-NC-SA；scan_line：来源不可考）有未清偿授权或许可不明问题。在此之前任何人（包括 AI）不要改动 `assets/Shader/` 下的任何文件。

| 文件 | 来源 | 作者 | 许可 | 是否修改 |
|---|---|---|---|---|
| `assets/Shader/border.gdshader` | 自写（原版来源不可考，已重写） | Haoyu Cao | MIT（随本仓库） | —— |
| `assets/Shader/change_scene.gdshader` | Balatro 源码移植（[playbalatro.com](https://www.playbalatro.com)），原样保留 | LocalThunk（Balatro） | **未获授权**——仓库挂 MIT 期间的已知未清偿项，处理方式挂起 | 仅加三行文件头注释 |
| `assets/Shader/in_game_background.gdshader` | [Shadertoy mtfBRr](https://www.shadertoy.com/view/mtfBRr) 移植，原样保留 | Leon Denise | **CC BY-NC-SA 3.0**（Shadertoy 默认，作者未另标；与 MIT 冲突，定案挂起） | 仅加三行文件头注释 |
| `assets/Shader/scan_line.gdshader` | 原版保留（来源不可考，溯源失败） | 不明 | **未明**——仓库挂 MIT 期间的已知未清偿项，处理方式挂起 | 仅加三行文件头注释 |
| `assets/Shader/enemy_border.gdshader` | 自写（原版来源不可考，已重写） | Haoyu Cao | MIT（随本仓库） | —— |
| `assets/Shader/crt_moniter.gdshader` | [godotshaders.com/shader/VHS-and-CRT-monitor-effect](https://godotshaders.com/shader/VHS-and-CRT-monitor-effect) | godotshaders 社区 | CC0 | 未修改 |
| `assets/fonts/Kaph-Regular.ttf` | [Kaph](https://github.com/GGBotNet) | GGBotNet | SIL OFL 1.1（全文见 `assets/fonts/OFL.txt`） | 未修改 |
| `assets/Circuit Duel.mp3` | 自制，AI 生成（生成工具与日期待补） | Haoyu Cao | MIT（随本仓库） | 清除了 ID3 元数据标签 |
| `assets/Silent Standoff.mp3` | 自制，AI 生成（生成工具与日期待补） | Haoyu Cao | MIT（随本仓库） | 清除了 ID3 元数据标签（含内嵌封面流） |
| `assets/Systems Online.mp3` | 自制，AI 生成（生成工具与日期待补） | Haoyu Cao | MIT（随本仓库） | 清除了 ID3 元数据标签（含内嵌封面流） |
| `assets/cover.png` | 自己的对局截图（待确认） | Haoyu Cao | MIT（随本仓库） | —— |
| `assets/option_ui.png` | 自制的操作说明图（待确认） | Haoyu Cao | MIT（随本仓库） | —— |
| `icon.svg` | Godot 引擎自带默认图标（待替换为自制图标） | Godot Engine 社区 | MIT（随 Godot 源码） | 未修改 |

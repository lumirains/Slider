# Shader 重写交接说明（给 Antigravity）

- **日期**：2026-12-02（第三轮实机调优已同步）
- **背景**：为使项目能够干净地以 MIT 协议开源，用户已解除此前 `assets/Shader/` 的挂起限制，本次将 4 个非自写 shader 全部重写为原创 MIT 实现，并根据实机预览反馈完成了多轮视觉修正。
- **注意**：`TASTE.md` 目前仍处于早期草稿阶段，用户明确表示现阶段仅作参考，无需强行按其条款做大范围重构。

---

## 一、本次修改的文件清单

### 1. `assets/Shader/in_game_background.gdshader`（完全重写，MIT）
- **原状态**：移植自 Shadertoy `mtfBRr`（Leon Denise，CC BY-NC-SA 3.0，与 MIT 冲突）。
- **改动内容**：
  - 最终版采用 **无晶格、$C^\infty$ 连续的三方向 120° 对称谐波域扭曲场**（`tri_wave` + `smooth_contour_field`），基础频率从 `2.0` 起步、幅值对齐原版量级，既彻底消除了第一版晶格噪声的拼接缝，也解决了第二版层次过于单调的问题。
  - 保留原有的等高线色带分层（`fract(field * layers)` + `shades` 阶梯高光）与深蓝紫缓慢流动观感。
- **接口兼容性**：完整保留全部 9 个 uniform（`R`、`scale`、`speed`、`direction`、`distortion`、`layers`、`shades`、`steps`、`tint`）。

### 2. `assets/Shader/scan_line.gdshader` + 四个场景参数（已验收通过，MIT）
- **原状态**：来源不可考、许可不明。
- **改动内容**：
  - 重写为原创斜向扫光高光带（`render_mode blend_premul_alpha`），基于 2D 旋转投影、Chebyshev 边缘权重衰减与 `pow(1.0 - smoothstep(...), 1.8)` 柔边曲线。
  - 根据实机反馈（原参数偏亮偏快），在 `back_ground.tscn`、`main_menu.tscn`、`mode_choose.tscn`、`option_menu.tscn` 四个场景及 shader 默认值中同步下调了亮度与速度：`Brightness: 3.0 -> 1.6`、`Speed: 0.4 -> 0.18`、`Alpha: 0.6 -> 0.28`。
- **接口兼容性**：完整保留全部 10 个 uniform。

### 3. `assets/Shader/crt_moniter.gdshader` + `Scene/UI/fore_ground.tscn`（完全重写并启用可见 CRT 参数，MIT）
- **原状态**：移植自 godotshaders CC0 作品。按用户统一自写 MIT 要求完全重写；且 `fore_ground.tscn` 原先将扫描线、栅格、色散、噪点、滚动畸变全部设为了 0、`warp_amount` 仅 0.1，导致 CRT 效果肉眼几乎不可见。
- **改动内容**：
  - 原创实现全屏 CRT 后处理管线：四次径向桶形畸变、圆角黑框遮罩、柔和暗角、RGB 分离采样/色散、水平扫描线、垂直 RGB 荧光栅格、滚动同步干扰带、雪花噪点与 VHS 退色/对比度微调。
  - 在 `Scene/UI/fore_ground.tscn` 中调出适中均衡的 CRT 质感：`resolution = Vector2(640, 360)`、`scanlines_opacity = 0.14`、`grille_opacity = 0.045`、`aberration = 0.009`、`distort_intensity = 0.0025`、`static_noise_intensity = 0.015`、`warp_amount = 0.20`、`vignette_intensity = 0.32 / opacity = 0.36`、`brightness = 1.13`，同时保持 `pixelate = false` 确保文字锐利。
- **接口兼容性**：完整保留全部 20 个 uniform。

### 4. `assets/Shader/change_scene.gdshader` + `Scene/UI/change_scene.tscn`（完全重写，MIT，已定稿 C1 方案）
- **原状态**：Balatro 源码移植（未获授权），且存在在 `ColorRect` 上读取 `TEXTURE_PIXEL_SIZE (1×1)` 导致发糊与 16:9 拉伸的问题。
- **改动内容**：
  - 按用户最终选定的 **C1 方案** 1:1 写成原创 MIT shader：采用 **2D Simplex 噪声 + 无 sin 哈希**（彻底消除方形晶格分块）与同阶梯度浮雕差分，实现无中心奇点的平滑轨道涡流 + 远景深空雾霭 + 深层紫色闪电（位于中层云气后方，带次表面透射）+ 中层暗红/湖青立体云流 + 前景半透明流丝与锐利亮青色闪电电弧。
  - 已大幅调慢整体流速（`move_speed = 0.18` 且降低闪电内部时间系数），保留 `SCREEN_PIXEL_SIZE` 宽高比自动校正与 `COLOR.a` 透明通道传递（兼容 `change_scene.gd` 的 0.3s 渐入/渐出）。
- **场景文件同步（`Scene/UI/change_scene.tscn`）**：清理了旧版 Balatro 遗留参数，对齐写入 C1 的新 uniform（`move_speed`、`warp_bias`、`lightning_intensity` 及 7 组配色参数），方便在 Inspector 中微调。

### 5. 新增 3 首 BGM 与歌单扩容
- 用户通过 Google Flow Music 新增了 `assets/Zero-G Duel.mp3`、`assets/Orbital Glide.mp3`、`assets/Deep Space Drift.mp3`。
- 已将 `Scene/UI/music_player.gd` 的 `PLAYLIST` 扩容至 6 首（按快慢张力交替排布：`Circuit Duel → Orbital Glide → Zero-G Duel → Systems Online → Deep Space Drift → Silent Standoff`）。
- 已同步更新 `tests/music_check.gd`（断言 `PLAYLIST.size() == 6` 并验证 6 次切歌回绕）。
- 注意：3 首新 MP3 尚未由 Godot 导入生成 `.mp3.import`，请在 Godot 编辑器打开项目或跑一次 `--import` 后再执行 `tests/music_check.gd` 与 `tests/script_check.gd`。

### 6. 文档同步
- `CREDITS.md`、`docs/ROADMAP.md` 已同步更新为最新自写 MIT 状态与 6 首 Google Flow Music 曲目记录。

---

## 二、给 Antigravity 的后续协作提示

1. **请勿还原本次 shader 改动**：`assets/Shader/` 下 6 个文件现已全部为原创 MIT 实现，不要回退到旧版第三方移植代码。
2. **如需继续微调视觉**：
   - `change_scene.gdshader` 可直接在 Inspector 中调 `move_speed`（流速）、`warp_bias`（涡流拉伸感）、`lightning_intensity`（双层闪电亮度）及 `color_*` 配色参数；
   - `scan_line.gdshader` 的速度/亮度参数在 4 个 `.tscn` 场景里已改为 `Speed=0.18 / Brightness=1.6 / Alpha=0.28`，如需单独调整某场景可在对应 `.tscn` 中修改。

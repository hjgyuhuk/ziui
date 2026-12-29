# ziui

[English](README.md) | 中文 | [API 参考文档](doc/API.md) | [动效协议规范](doc/MOTION.md)

基于 Zig `0.17.1` 与 `sokol-zig` 构建的轻量级 GUI 库，采用 **即时模式 API + 持久缓存保留树** 架构（受 Ryan Fleury / RAD Debugger 启发）。

<img width="1284" height="934" alt="image" src="https://github.com/user-attachments/assets/b1a103ad-8cde-4870-ae90-e3e88479bbb1" />

## 核心特性

- **即时模式 API + 持久保留树**（`src/ui_tree.zig`）
  - 扁平节点池 + `free_list` + 开放寻址哈希表（backward-shift 删除，无 tombstone 退化）
  - 两遍 $O(N)$ 布局（`Constraints Down, Sizes Up`），支持 `.pixels`、`.grow` 与 `.fit` 自适应尺寸（自动计算卡片/徽章尺寸与折行文本首帧高度）
  - 每帧仅重写 `u32` 父子/兄弟下标，跨帧保留布局矩形、`hover_t` / `active_t` 阻尼动画、输入框光标与滚动状态、文本宽度测量缓存
  - 帧末自动剪枝未触达节点（零手动生命周期管理），同帧重复 key 自动防护
- **单 Pass 2D 批处理渲染器**（`src/renderer2d.zig`）
  - 基于 `sokol_gfx`（库核心不依赖 `sokol.gl`），内联 Metal MSL / OpenGL GLSL / D3D11 HLSL 着色器
  - 20 字节紧凑顶点（`pos + uv + UBYTE4N`）、`16,000` Quad 容量与 `256` 批次上限，利用图集预留 `2×2` 白块实现无分支片元着色器
  - 内置主题感知的 R8 字形伽马对比度校正（深/浅主题均清晰锐利）、嵌套 Scissor 裁剪栈与 `(view, sampler, R8/RGBA8)` 按需切批
- **统一窗口抽象与 Linux 原生 Wayland 后端**（`src/platform/window.zig`、`src/platform/wayland/`）
  - 核心库与示例仅依赖 `ziui.window` + `sokol_gfx`（macOS / Windows 走 `sokol_app` 适配器；Linux 走自研原生 Wayland + EGL OpenGL 3.3 Core 后端，零 X11 依赖，并在弱 GPU/虚拟机环境下自动回退 `LIBGL_ALWAYS_SOFTWARE=1` 软件渲染）
  - Linux Wayland 协议栈：`xdg-shell`、`zxdg_decoration_manager_v1` 服务端标题栏 + 极简 32px CSD 回退（`windowTitleBar` + 8 方向边缘缩放，兼容 GNOME）、`wp_fractional_scale_v1` + `wp_viewporter` 分数缩放、`wp_cursor_shape_v1`、`wl_data_device_manager` 非阻塞剪贴板、`zwp_text_input_v3` 中文 IME、按键连发定时器、按需 `poll()` + `wl_surface.frame` 帧节流（`eglSwapInterval(0)`），以及单 `EGLContext` 多表面 GLES3/EGL 宿主（`ziui.wayland_multi.MultiSurfaceHost` + `SharedUiResources`/`SurfaceContext` + `pollWithFds`、多表面 IME、`wl_shm` 位图表面与 `renderSurfaceWithOpacity`）
- **共享 `R8` 多字号字体图集、多语言与原生 IME**（`src/font_atlas.zig`、`src/font_backend/`、`src/platform/`）
  - Title / Body / Caption 3 档字号共用单张 `1024×1024` `R8` 纹理，通过 `copy_dst` + 脏行带增量上传，支持运行期跨屏 DPI 自动重建、整数物理像素基线对齐与满图集重置
  - 多语言支持：`##stable_id` 稳定节点 key 解耦、`ctx.setLocale()` 语言感知 CJK 异体字回退（macOS `CoreText` + Linux `Fontconfig` `FC_LANG` / `.ttc` `FC_INDEX`）与零分配 `UiStrings` 内置文案覆盖
  - 原生中文 IME（macOS `NSTextInputClient`、Linux Wayland `zwp_text_input_v3`）与原生文件打开/保存对话框（macOS `NSOpenPanel`/`NSSavePanel`、Linux `xdg-desktop-portal` D-Bus）
- **内置组件与键盘交互**（`src/widgets/`）
  - 容器与布局：`NavShell`（零分配 Header + 可伸缩侧边栏 + 横滑内容区 + TabBar 骨架）、`beginColumn`、`beginRow`、`beginCard`、`beginScrollArea` / `endScrollArea`（独立右侧槽位 + 可拖拽滚动条）、`beginVirtualList` / `endVirtualList`、`beginModal` / `endModal`、`windowTitleBar`（CSD 回退）、`endContainer`、`verticalSplitter`、`horizontalSplitter`、`spacer`、`separator`
  - 展示、导航与诊断：`label`、`labelEllipsis`、`textWrapped`、`section`、`metricRow`、`progressBar`、`spinner`、`badge`、`banner` / `dismissibleBanner`、`navItem` / `navItemWithBadge` / `navItemWithIcon`（`NavIcon`）、`image`（内嵌 `RGBA8` 纹理）、`selectableRow`、`treeNode`、`tableHeader` / `tableRow`、`tooltip`、`showToast`、`perfPanel`、`perfOverlay`
  - 交互与菜单：`button`（支持 `borderless`）、`toggle`、`checkbox`、`radio`、`tabs`、`segmented`、`collapsibleHeader`、`stepperInt`、`slider` / `sliderInt`、`select`（支持 `↑`/`↓` + `Enter`）、`beginMenuBar` / `endMenuBar` / `beginMenu`、`menuButton`、`contextMenu`、`textInput` / `textInputWithPlaceholder` / `searchInput`（UTF-8、鼠标/Shift 选区、`Cmd/Ctrl+A/C/V/X` 剪贴板、`Tab`/`Shift+Tab` 切焦点），以及全局 `beginDisabled` / `endDisabled` 与 `handleListNav`
- **可插拔 2D 动效协议**（`src/motion/`，[doc/MOTION.md](doc/MOTION.md)）
  - 基于 Client ↔ Protocol ↔ Compositor 分层与零分配 `MotionEngine` VTable（`approach`、`evalPose`、`defaultDuration`）；通过 `ctx.motion` 一键热插拔（内置 `ziui.motion.basic`、`ziui.motion.wp` Metro 后端、`ziui.motion.none`、`BasicConfig`/`WpConfig` 或自定义后端），零 `UiNode`/Shader 侵入
- **跟随系统深浅主题**：`setupResources()` 启动时自动跟随系统外观（macOS Dark/Light），并支持通过 `ctx.setThemeMode()` / `ctx.toggleThemeMode()` 随时切换

## 平台支持

| 平台 | 窗口 / 图形后端 | 字体后端 | 中文 IME 与文件对话框 | 状态 |
|---|---|---|---|---|
| macOS | `sokol_app` + Metal | CoreText + CGBitmapContext | `NSTextInputClient` / `NSOpenPanel`+`NSSavePanel` | 已验证 |
| Linux | 原生 Wayland + EGL (OpenGL 3.3 Core & 多表面 GLES3) | FreeType2 + Fontconfig（`FC_LANG` + `.ttc`） | `zwp_text_input_v3` / `xdg-desktop-portal` | 已验证（需 `wayland-client`、`wayland-egl`、`EGL`、`GLESv2`、`xkbcommon`、`freetype`、`fontconfig`） |
| Windows | `sokol_app` + D3D11 | DirectWrite | 预留 | 预留 stub（可交叉编译） |

## 目录结构

```text
├── build.zig / build.zig.zon    # 包配置（导出 ziui 模块，zigimg 为 lazy 示例依赖）
├── src/
│   ├── root.zig                 # 库公开入口
│   ├── ui.zig                   # UiContext 生命周期、交互命中与控件转发
│   ├── ui_tree.zig              # 持久节点池、哈希表、两遍布局与自动剪枝
│   ├── ui_render.zig            # 保留树前序渲染器
│   ├── renderer2d.zig           # 单 Pass 2D 批处理渲染器（MSL / GLSL / HLSL）
│   ├── style.zig                # Color、Theme（Dark/Light）、UiStrings、工具函数
│   ├── input.zig                # InputState、统一 Event 适配与 UTF-8 编辑
│   ├── font_atlas.zig           # 共享 R8 多字号动态图集（DPI 与多语言感知）
│   ├── widgets/                 # 控件目录（layout / display / controls / select / text_input / nav_shell）
│   ├── motion/                  # 2D 动效协议与内置后端（basic / wp / none）
│   ├── font_backend/            # macOS / Linux / Windows 字体后端
│   └── platform/                # 统一窗口层（sokol_app / Linux 原生 Wayland）、IME、文件对话框
└── examples/
    ├── demo.zig                 # GPU Instancing 3D 压测（最高 50 万实例）+ 全组件展示 Demo
    ├── canvas.zig               # 原生 sokol_gfx GPU 实例化 3D 渲染画布（Orbit/Wave/Vortex/Torus）
    ├── image_viewer.zig         # 基于 zigimg 的图片查看器（裁切 + 导出 PNG）
    └── multi_surface.zig        # Linux Wayland 多表面透明 GLES3/EGL 示例
```

## 在其他 Zig 项目中使用

1. 在目标项目的 `build.zig.zon` 中添加 `ziui` 依赖：

```sh
zig fetch --save git+https://github.com/hjgyuhuk/ziui.git
# 或本地路径依赖：.ziui = .{ .path = "../ziui" }
```

2. 在 `build.zig` 中引入模块：

```zig
const dep_ziui = b.dependency("ziui", .{
    .target = target,
    .optimize = optimize,
});
exe.root_module.addImport("ziui", dep_ziui.module("ziui"));
```

3. 最小使用流程：

```zig
const ziui = @import("ziui");
const win = ziui.window;
// init:    sg.setup(.{ .environment = win.environment() }); ui_ctx.setupResources(win.dpiScale());
// event:   ui_ctx.handleEvent(ev);
// frame:
//   ui_ctx.beginFrame(win.width(), win.height(), win.widthf() / dpi, win.heightf() / dpi, dt);
//   ... 调用 ui_ctx.beginMenuBar / beginColumn / navItem / button / searchInput ...
//   ui_ctx.endFrame();
//   sg.beginPass(.{ .action = pass_action, .swapchain = win.swapchain() });
//   ui_ctx.render();
//   sg.endPass();
//   sg.commit();
// cleanup: ui_ctx.shutdownResources(); sg.shutdown();
// main:    win.run(.{ .init_cb = init, .frame_cb = frame, .event_cb = event, .cleanup_cb = cleanup });
```

完整类型、控件签名与按需渲染说明见 [doc/API.md](doc/API.md)。

## 构建与运行示例

要求 Zig `0.17.1`：

```sh
# 运行单元测试
zig build test

# 运行 GPU Instancing 3D 压测（最高 50 万实例）+ 全组件展示 Demo
zig build run

# 运行图片查看器 Demo（支持拖放图片、框选裁切、导出 PNG）
zig build run-viewer
zig build run-viewer -- /path/to/image.png

# 运行 Linux Wayland 多表面透明 GLES3/EGL 示例（仅 Linux）
zig build run-multi

# 发布优化模式运行
zig build run -Doptimize=ReleaseFast
zig build run-viewer -Doptimize=ReleaseFast
```

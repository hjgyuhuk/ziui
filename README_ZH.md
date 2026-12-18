# ziui

[English](README.md) | 中文 | [API 参考文档](doc/API.md)

基于 Zig `0.17.1` 与 `sokol-zig` 构建的轻量级 GUI 库，采用 **即时模式 API + 持久缓存保留树** 架构（受 Ryan Fleury / RAD Debugger 启发）。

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
- **共享 `R8` 多字号字体图集 & 原生 IME**（`src/font_atlas.zig`、`src/font_backend/`、`src/platform/`）
  - Title / Body / Caption 3 档字号共用单张 `1024×1024` `R8` 纹理，通过 `copy_dst` + 脏行带增量上传，支持运行期跨屏 DPI 自动重建与满图集重置
  - macOS 原生 `CoreText`（自动回退中文字体如 PingFang SC）+ `NSTextInputClient` 中文输入法支持（候选框光标定位与 preedit 预编辑串）
  - Linux 原生 `Fontconfig` + `FreeType2`（持久化句柄缓存）
  - Windows 预留 `DirectWrite` 后端接口（可正常交叉编译）
- **内置组件与键盘交互**（`src/widgets/`）
  - 容器与布局：`beginColumn`、`beginRow`、`beginCard`、`beginScrollArea` / `endScrollArea`（独立右侧槽位 + 可拖拽滚动条）、`beginVirtualList` / `endVirtualList`、`beginModal` / `endModal`、`endContainer`、`verticalSplitter`、`horizontalSplitter`、`spacer`、`separator`
  - 展示、表格与诊断：`label`、`labelEllipsis`、`textWrapped`、`section`、`metricRow`、`progressBar`、`badge`、`image`（内嵌 `RGBA8` 纹理）、`selectableRow`、`treeNode`、`tableHeader` / `tableRow`、`tooltip`、`showToast`、`perfPanel`、`perfOverlay`
  - 交互与底座：`button`、`toggle`、`checkbox`、`radio`、`tabs`、`segmented`、`collapsibleHeader`、`stepperInt`、`slider`、`select`（支持 `↑`/`↓` + `Enter`）、`contextMenu`（快捷键、分割线、禁用项）、`textInput`（UTF-8、鼠标/Shift 选区、`Cmd/Ctrl+A/C/V/X` 剪贴板、`Tab`/`Shift+Tab` 切焦点），以及全局 `beginDisabled` / `endDisabled` 与 `handleListNav`
- **跟随系统深浅主题**：`setupResources()` 启动时自动跟随系统外观（macOS Dark/Light），并支持通过 `ctx.setThemeMode()` / `ctx.toggleThemeMode()` 随时切换

## 平台支持

| 平台 | 图形后端 | 字体后端 | 中文 IME | 状态 |
|---|---|---|---|---|
| macOS | Metal | CoreText + CGBitmapContext | `NSTextInputClient` | 已验证 |
| Linux | OpenGL | FreeType2 + Fontconfig | 基础字符输入 | 代码已就绪（需 `libfreetype-dev`、`libfontconfig-dev`） |
| Windows | D3D11 | DirectWrite | 预留 | 预留 stub（可交叉编译） |

## 目录结构

```text
├── build.zig / build.zig.zon    # 包配置（导出 ziui 模块，zigimg 为 lazy 示例依赖）
├── src/
│   ├── root.zig                 # 库公开入口
│   ├── ui.zig                   # UiContext 生命周期、交互命中与控件转发
│   ├── ui_tree.zig              # 持久节点池、哈希表、两遍布局与自动剪枝
│   ├── ui_render.zig            # 保留树前序渲染器
│   ├── renderer2d.zig           # 单 Pass 2D 批处理渲染器（MSL / GLSL / HLSL）
│   ├── style.zig                # Color、Theme（Dark/Light）、工具函数
│   ├── input.zig                # InputState、sokol 事件适配与 UTF-8 编辑
│   ├── font_atlas.zig           # 共享 R8 多字号动态图集
│   ├── widgets/                 # 控件目录（layout / display / controls / select / text_input）
│   ├── font_backend/            # macOS / Linux / Windows 字体后端
│   └── platform/                # 平台适配（macOS IME 与 CAMetalLayer 控制）
└── examples/
    ├── demo.zig                 # GPU Instancing 3D 压测（最高 50 万实例）+ 全组件展示 Demo
    ├── canvas.zig               # 原生 sokol_gfx GPU 实例化 3D 渲染画布（Orbit/Wave/Vortex/Torus）
    └── image_viewer.zig         # 基于 zigimg 的图片查看器（裁切 + 导出 PNG）
```

## 在其他 Zig 项目中使用

1. 在目标项目的 `build.zig.zon` 中添加 `ziui` 依赖：

```sh
zig fetch --save git+https://github.com/<your-org>/ziui.git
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
// init: ui_ctx.setupResources(sapp.dpiScale());
// event: ui_ctx.handleSokolEvent(&ev, sapp.dpiScale());
// frame:
//   ui_ctx.beginFrame(fb_w, fb_h, logical_w, logical_h, dt);
//   ... 调用 ui_ctx.beginColumn / button / slider / textInput ...
//   ui_ctx.endFrame();
//   sg.beginPass(...);
//   ui_ctx.render();
//   sg.endPass();
//   sg.commit();
// cleanup: ui_ctx.shutdownResources();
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

# 发布优化模式运行
zig build run -Doptimize=ReleaseFast
zig build run-viewer -Doptimize=ReleaseFast
```

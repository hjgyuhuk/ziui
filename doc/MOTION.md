# ziui 动效协议与组件动效需求规范

本文档定义 `ziui` 的非侵入式 2D 动效分层架构（Client + Protocol + Compositor）以及框架内全部组件的动效抽象清单，作为 `src/motion/` 实现与后续多风格动效后端（Basic / Reduced Motion / WP / Spring 等）插拔的统一依据。

---

## 1. 分层架构（Client + Protocol + Compositor）

类比 Wayland 的 `Client ↔ Protocol ↔ Compositor` 解耦模型，动效系统分为三层：

1. **Client（内置组件与应用层）**
   - 只描述语义意图（角色、阶段、已过时间、序号、尺寸），不硬编码任何曲线、时长或位移公式。
   - 负责持有生命周期与时间戳（如 `elapsed`、`open_time`），并根据返回的 `pose.done` 触发 `ctx.has_active_anim = true`。
2. **Protocol（`src/motion/protocol.zig`）**
   - 极简、稳定的零分配接口契约：角色枚举、`PoseRequest`、`Pose2D` 与 `MotionEngine` VTable。
   - 纯数学映射，不依赖 `UiTree`、`Renderer2D` 或任何平台模块。
3. **Compositor（`src/motion/basic.zig` 等动效后端）**
   - 实现 `MotionEngine.VTable`，负责具体缓动曲线、时长、位移/缩放/透明度计算。
   - 挂载在 `ctx.motion` 上，支持运行期一键热插拔，切换时核心组件与业务代码零改动。

```
src/
  motion/
    motion.zig      # 统一导出（Protocol 类型 + 内置 Compositor）
    protocol.zig    # Protocol：角色枚举、Pose2D、MotionEngine VTable
    basic.zig       # Compositor：基础动效后端 (basic) + 无动效后端 (none)
    wp.zig          # Compositor：WP / Metro 风格后端 (wp + WpConfig)
```

---

## 2. Protocol 核心抽象

### 2.1 角色与阶段

```zig
/// 连续微交互角色（逐帧追随 0..1 目标态）
pub const MicroRole = enum {
    hover,        // 悬停高亮
    press,        // 按压反馈
    focus,        // 输入框/控件聚焦
    scroll_thumb, // 滚动条滑块高亮与加粗
    toggle,       // 开关/勾选/单选等二态值过渡
};

/// 离散瞬态角色（有明确开始时刻的 2D 入/退场或交错）
pub const MotionRole = enum {
    toast,        // 右下角通知
    popup,        // 下拉菜单 / 右键菜单 / 菜单栏弹层
    modal,        // 模态弹窗
    tooltip,      // 悬停提示
    panel,        // 侧边栏 / 折叠区 / 横幅 / Tab 内容容器
    list_item,    // 列表 / 导航项交错入场（Stagger）
};

pub const Phase = enum { enter, exit };
```

### 2.2 请求、输出与 VTable

```zig
pub const PoseRequest = struct {
    role: MotionRole,
    phase: Phase = .enter,
    elapsed: f32 = 0.0,     // 当前阶段已过时间（秒）
    duration: f32 = 0.0,    // 0 表示采用后端默认时长
    index: u32 = 0,         // 交错项序号（list_item 用）
    size_w: f32 = 0.0,      // 目标逻辑宽
    size_h: f32 = 0.0,      // 目标逻辑高
};

/// 协议唯一输出：纯 2D 轴对齐仿射变换 + 透明度
pub const Pose2D = struct {
    dx: f32 = 0.0,
    dy: f32 = 0.0,
    scale_x: f32 = 1.0,
    scale_y: f32 = 1.0,
    alpha: f32 = 1.0,
    done: bool = true,
};

pub const MotionEngine = struct {
    ptr: ?*anyopaque = null,
    vtable: *const VTable,

    pub const VTable = struct {
        approach: *const fn (ptr: ?*anyopaque, role: MicroRole, cur: f32, target: f32, dt: f32) f32,
        evalPose: *const fn (ptr: ?*anyopaque, req: PoseRequest) Pose2D,
        defaultDuration: *const fn (ptr: ?*anyopaque, role: MotionRole, phase: Phase) f32,
    };
};
```

---

## 3. 各组件动效需求清单

按 `ziui` 全部组件（`layout` / `display` / `controls` / `select` / `text_input`）归类如下。

### 3.1 连续微交互（`MicroRole`）

无需记录开始时间戳，每帧由 `approach(role, cur, target, dt)` 追随目标值，未收敛（`@abs(next - target) >= 0.005`）时自动标活重绘。

| 组件 | 触发态 | 视觉属性 | `MicroRole` | 当前现状 |
|---|---|---|---|---|
| `button` / `menuButton` / `stepperInt` / `windowTitleBar` 关闭键 | 悬停、按下 | 背景色、边框色 | `.hover`, `.press` | `interactWithNode` 对称 `@exp(-18*dt)` |
| `selectableRow` / `tableRow` / `treeNode` / `navItem` / `tableHeader` | 悬停、选中 | 行背景高亮、文字色 | `.hover` | 已有 `hover_t` |
| `beginMenu` 菜单栏触发项 | 悬停 | 背景高亮 | `.hover` | `select.zig` 独立手写 `@exp(-18*dt)` |
| `verticalSplitter` / `horizontalSplitter` | 悬停、拖拽 | 分割线加粗与高亮 | `.hover`, `.press` | 已有 `hover_t` / `active_t` |
| `beginScrollArea` / `beginVirtualList` 滚动条 | 悬停、拖拽 | 滑块宽度（4px→6px）与透明度 | `.scroll_thumb` | 已有 `hover_t` / `active_t` |
| `textInput` / `searchInput` / `select` | 悬停、聚焦 | 边框高亮、背景微提亮、清除键悬停 | `.hover`, `.focus` | 聚焦态目前为瞬切 |

### 3.2 离散弹层与瞬态容器（`MotionRole`）

有明确触发时刻，调用 `evalPose(req)` 消费 `Pose2D`：

| 组件 | 阶段 | 期望 2D 动效 | 消费字段 | `MotionRole` | 接入要点 |
|---|---|---|---|---|---|
| `showToast` (`ToastQueue`) | `enter` / `exit` | 入场滑入淡入；到期淡出 | `dx`, `dy`, `alpha` | `.toast` | 直接用已有 `duration - remaining` 计算 `elapsed`，零新增字段 |
| `select` / `contextMenu` / `beginMenu` / `menuButton` 弹层 | `enter` | 贴近锚点微位移 + 微缩展开 + 淡入 | `dy`, `scale_y`, `alpha` | `.popup` | `UiContext` 记录 `popup_open_time` |
| `beginModal` 模态弹窗 | `enter` | 遮罩淡入 + 弹窗微位移/微缩淡入 | `dy`, `scale_x`, `scale_y`, `alpha` | `.modal` | `UiContext` 记录 `modal_open_time` |
| `tooltip` 悬停提示 | `enter` | 轻量微位移 + 淡入 | `dy`, `alpha` | `.tooltip` | `UiContext` 记录当前 tooltip 出现时刻 |
| `dismissibleBanner` 横幅 | `enter` / `exit` | 出现淡入；关闭收缩淡出 | `dy`, `scale_y`, `alpha` | `.panel` | 由应用层或容器驱动 |
| 侧边栏 / `collapsibleHeader` 折叠区 / Tab 内容区 | `enter` / `exit` | 宽度/高度展开、切页平滑位移淡入 | `dx`, `dy`, `alpha` | `.panel` | 通过 `ctx.evalMotion(req)` 复用同一后端 |
| `selectableRow` / `navItem` / `treeNode` 列表群组 | `enter` | 按 `index` 错落滑入淡入（Stagger） | `dx`, `dy`, `alpha` | `.list_item` | 传入 `req.index` 与切页后 `elapsed` |

### 3.3 控件内部值过渡

只作用于单个几何量，不涉及整块容器变换：

| 组件 | 触发时机 | 视觉变化 | 协议归属 |
|---|---|---|---|
| `toggle` | 开关切换 | 滑块 `knob_x` 左右滑移 + 轨道底色过渡 | `MicroRole.toggle` |
| `checkbox` / `radio` | 勾选 / 选中 | 勾选填充淡入、单选内点微缩弹出 | `MicroRole.toggle` |
| `tabs` / `segmented` / `navItem` 指示条 | 切换激活项 | 底部下划线或左侧色条滑移至新项（2D Continuum） | 应用层/组件插值 `x, w` |
| `collapsibleHeader` / `treeNode` 箭头 | 展开 / 折叠 | 箭头朝向过渡（可选，优先级低） | `MicroRole.toggle` |
| `progressBar` | 进度值跳变 | 填充条平滑追随 `fraction`（可选，压测场景保持瞬时） | 标量追随 |

### 3.4 非协议管理的组件

- **周期性连续动画**：`spinner`（旋转加载指示器）、`textInput` 光标闪烁（`blink_time`）。属于时间周期函数，与动效风格无关，保留在组件自身渲染逻辑中。
- **纯静态组件**：`label`、`labelEllipsis`、`textWrapped`、`section`、`metricRow`、`separator`、`spacer`、`badge`、`image`、`perfPanel`、`perfOverlay`。本身不主动触发动效，仅在作为 `.panel` / `.list_item` 子项时被动跟随父容器。

---

## 4. Compositor 内置后端规划

### 4.1 `motion.basic`（默认基础后端）

- **目标**：与 `ziui` 现有桌面端克制手感平滑衔接、零回归，支持通过配置结构体调整全局倍速（如 `speed_scale`）。
- **曲线**：简洁 `easeOutQuad` / `easeInQuad` + 指数追随 `1 - exp(-rate * dt)`。
- **默认参数参考**：
  - `MicroRole` 追随速率：`hover = 18.0`、`press = 22.0`、`focus = 20.0`、`scroll_thumb = 18.0`、`toggle = 20.0`。
  - `MotionRole` 默认时长：`toast`（enter `0.18s` / exit `0.30s`）、`popup`（enter `0.12s`）、`modal`（enter `0.16s`）、`tooltip`（enter `0.10s`）、`panel` / `list_item`（enter `0.20s` / exit `0.14s`）。

### 4.2 `motion.none`（无障碍 / Reduced Motion 后端）

- `approach` 直接返回 `target`（瞬时到位）。
- `evalPose` 恒返回单位 `Pose2D{}`（`done = true`）。
- `defaultDuration` 恒返回 `0.0`。

### 4.3 `motion.wp`（内置 WP / Metro 风格后端）

- 实现于 `src/motion/wp.zig`，导出 `ziui.motion.wp` 与 `WpConfig{ .speed_scale, .distance_scale, .stagger_step, .max_stagger_index }`。
- 采用纯 `f32` 牛顿迭代三次贝塞尔内核（`wpEaseOut(0.10, 0.90, 0.20, 1.00)`、`wpExpoOut(0.05, 0.92, 0.15, 1.00)`、`wpEaseIn(0.70, 0.00, 0.90, 0.15)`）、非对称微交互速率（入快出稳）、顶边锚点 `popup` 微缩展开与封顶交错延迟。
- 业务层仅需一行切换：

```zig
ctx.motion = ziui.motion.wp; // 或 ziui.motion.basic / ziui.motion.none / 自定义后端
```

---

## 5. 实现与渲染边界约束

1. **纯 2D 轴对齐变换**：`Pose2D` 仅包含平移、2D 缩放与透明度，不引入 3D 透视投影，避免 `Vertex2D` 仿射 UV 扭曲与梯形 Scissor 裁切问题。
2. **Scissor 同步**：消费 `dx / dy / scale_x / scale_y` 时，须在 `pushScissor()` 之前作用于目标 `rect`（或对区间内顶点与对应 `batch.scissor` 同步做 2D 仿射变换）。
3. **零堆分配与按需重绘**：动效求值全程栈上完成；只要 `pose.done == false` 或 `MicroRole` 未收敛即标记 `ctx.has_active_anim = true`，收敛后立即回到零帧刷新空闲态。
4. **不膨胀核心节点**：`UiNode` 维持现有紧凑布局；全局瞬态时间戳（`popup_open_time`、`modal_open_time`、`tooltip_open_time`）放在 `UiContext` 上。

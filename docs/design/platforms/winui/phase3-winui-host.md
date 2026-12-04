# 阶段③ WinUI/Host 优化面（调研与设计）

> 只读调研产出。落地须等架构师 ①父链 epoch（Core→Host）落定后开工，避免同文件冲突。
> 本文档区分「独立可做」与「①落地后才做」两类，并标清与架构师改动的边界。

## 0. 现状：WinUI/Host 侧已具备的高效结构（勿重复造）

经链路走读确认，下列已在库中实现，阶段③不再重做：

1. **热帧快速通道** `MountedElement.presentFrame` / `WinUIElement.presentFrame`：
   当 `changed ⊆ fastDrawingFrameProperties`（opacity/blur/transform）时，直接
   `setOpacity/setBlur/setTransform` 后 return，**绕过 layoutInputs 判定、registry、
   applyProperties、arrangeChildren**。这是动画帧的核心快路，已就位。
2. **`applyFrame` 只走 affected 子树**：`tree.frameMounts` 出 `affected: Set<UInt64>`，
   `applyFrame` 逐节点 `guard affected.contains(mount)`，纯绘制帧抑制 arrangement
   （`drawingFrameProperties` 判定），避免把每 tick 变成 layout update。
   —— `frameMounts` 的父链重建正是架构师 ①epoch 替换点，本侧只消费 `affected`。
3. **布局值缓存** `WinUIElement.cachedLayoutValues` + `resolvedLayoutValues`：
   `layoutItemChanged` 精确失效（含 `coalesces` 合并：新挂载父链不重复排队），
   非全树重算。已具备「失效精确到节点」的雏形，①epoch 落地后可直接复用。
4. **XAML 树扁平化** `applied()` 中 `setLayoutOnly(true)`：纯算术容器
   （Stack/Grid/ZStack 无绘制/裁剪/输入/几何读取）与 Spacer **不建 XAML 视觉节点**，
   其原生后代以累加坐标直挂最近原生面板。这对 WinUI「每个 UIElement 很重」是重大优化。
5. **原生 measure/arrange 由 SOUI 算术接管**：`WinUIView`/控件重写 `measure`/`naturalSize`，
   不依赖 WinUI 自带布局系统的 measure/arrange 递归（更接近 Win32 手动布局）。
6. **Material 提交门控** `present()`：`arranging==0 && measuring==0` 才
   `material_present_if_needed()`，避免同帧重复刷新亚克力。
7. **回收池已存在** `WinUIRecyclePool`：覆盖 labels / dividers / images / paths /
   vStacks / hStacks / grids；`WinUIRegistrations` 的 create 走 `dequeue*`，销毁走 `recycle`。

结论：SOUI 的 WinUI/Host 帧循环**逻辑本身已相当紧凑**。用户所述「几十 Hz」主因更可能落在：
架构师 ①②③（walked node 数、CycleBoard 全循环、StateImage 逐字节转换）这三处算法级瓶颈；
以及本文档第 1、2 节的 WinUI 侧残余项。

## 1. 独立可做（不碰架构师在改的文件，冷启动主因）

### 1.1 交互控件冷建成本 —— 最大冷启动瓶颈（链路二 `makeView`）

`WinUIElement.makeView()` 中，仅 label/divider/image/path/stack/grid 走池；
**button / switch / slider / picker / textField / stepper / progressBar / datePicker /
menuButton / list / lazy* 每次都新建原生 WinUI 控件**。原生控件首实例化会从
XamlControlsResources 展开完整 Control Template（Button 含 Acrylic/Reveal 依赖属性、
视觉状态组），这是 WinUI 特有的重操作，100+ 混合控件场景下占冷启动大头。

修复方向（在 `makeView`/注册工厂产生节点修，非下游跳过）：

- **A. 轻量自定义模板**：为高频控件（Button/Picker/Slider/TextField）提供一份
  最小 Control Template（仅必需的 visual + 状态），绕开默认模板的重依赖，
  在 CSwiftOmniUIWinUI 侧 `XamlReader`/代码加载并 `ApplicationResourceFeatures` 复用，
  **整进程一次性加载**（属「首次也会大量复用」，符合 cache 例外）。
- **B. 池覆盖扩展**：对可安全复用（无状态残留）的控件，仿 `dequeueLabel` 增
  `dequeueButton/dequeueSwitch/...`；不可复用的（持有 handler 闭包捕获、附件视图）
  保持新建，但 `prepareForRecycle` 必须先解绑 handler/清空附件。
- **C. 样式预热**：`WinUIWindow` 首帧前触发一次模板加载，避免首个控件承担全量 JIT。

验收：ColdStartPage 的 `built` 数不变、`describe/apply µs` 首帧显著下降；
外部计时器测 if 切换「100+ 富样式 tile」的墙钟。

### 1.2 `invalidateMeasurements` 的 `Set<ObjectIdentifier>` 分配

`WinUIElement+Properties.invalidateMeasurements` 每次数组化祖先时新建
`Set<ObjectIdentifier> invalidated` 去重，且走「逻辑祖先链 + placingLayout 原生祖先链」双链。
- 改：去重集合换成定长小数组（祖先深度通常 <64）线性 `contains`，避免 Set 堆分配；
  或直接用①的 epoch：`if each.measureEpoch == tree.epoch { break }` 天然幂等剪枝（见 §2.1）。
- 边界：若架构师 ①把 epoch 也镜像到 Host `MountedElement`，此项并入 §2.1，不再单做。

## 2. 待 ①epoch 落地后（与架构师交界，Host 消费侧）

### 2.1 父链 walk 改 epoch（Host 消费）

`frameMounts` 现每帧 `for mount in direct { while ... affected.insert }` 重建 Set。
①在 Core/Host 引入 `dirtyEpoch`/`tree.epoch` 后：
- Host：`isAffected(node) = node.dirtyEpoch == tree.epoch`，O(1) 判定，省 `affected` Set；
- `invalidateMeasurements` 双链用 `measureEpoch` 剪枝（替换 §1.2 的 Set）；
- `applyFrame` 的 `guard affected.contains(mount)` 改 `guard node.dirtyEpoch == epoch`。
> 由架构师定义类型与写入点，本侧负责 WinUI 消费路径（`WinUIElement`/`invalidateMeasurements`/
> `presentFrame`/`applied` 的 layoutItemChanged 失效链）与之对齐。开工前先与其确认 epoch 字段名与镜像范围。

### 2.2 每帧 `Set<Prop>` 位掩码化

热路径多处 `changed: Set<Prop>` + `isSubset/isDisjoint/subtracting/insert`，
`properties: [UInt64: Set<Prop>]` 每帧分配：
- `fastDrawingFrameProperties`/`layoutInputs`/`arrangedProperties`/`drawingFrameProperties`
  均为**固定小集合**，天然适合位掩码：给 Prop 赋连续 bitIndex，集合→`UInt64`（超 64 用 `[UInt64]`）。
- 判定 `isSubset/isDisjoint` 退化为 `a & b == 0` / `a & ~b == 0`，零分配。
- 边界：**Core 侧 patch 出 `Set<Prop>` 的产生点归架构师（①②域）**；本侧仅改 Host/WinUI 消费
  （`presentFrame`/`applyFrame`/`applied`/`applyProperties`/`geometryLanes`）。需与架构师约定
  `PropSet`（位掩码新类型）由谁在何处引入，避免两套表示并存。建议由其在 Core 定义、Host 透传消费。

## 3. 不建议做（避免过度工程）

- 不再新增任何通用 cache / 结果缓存：现有 `cachedLayoutValues`、recyclePool 已覆盖
  真正首次也会复用的数据；其余按规则少 cache。
- 不改 View public API（对齐 SwiftUI 心智），不动 LUI。
- 不在 `presentFrame` 热路下游再加「跳过」分支——快路已存在，新逻辑应进产生节点。

## 4. GTK(WSL) 对齐（阶段③后半，待 WinUI 见效后）

`SwiftOmniUI.GTK/` 结构与 WinUI 平行（Element/Controls/Runtime/Registration）。
- 复用 §2.1/§2.2 的 Host 层结论（Host 包共享），GTK 侧仅需对齐其 measure/arrange 与控件池。
- GTK 无 XAML 模板展开成本，§1.1-A/C 不适用；§1.1-B 视 Gtk widget 复用成本再定。
- 本阶段仅 WinUI；GTK 编译验证与优化另开任务。

## 5. 落地顺序建议

1. 等 ①epoch Core 段合并 → 对齐 Host 镜像字段（§2.1）。
2. 独立项 §1.1（控件模板/池/预热）可先行（纯 WinUI 文件，不碰架构师在改的 Core）。
3. §2.2 与架构师约定 `PropSet` 引入点后实施。
4. §1.2 并入 §2.1 的 epoch 剪枝。
5. 每步以 PerfBenchmark A/B（见黑板 A/B 口径）把关，达标线 ≥80Hz、CPU<20%。

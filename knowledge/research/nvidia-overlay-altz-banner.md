# NVIDIA 叠层为何在全屏非游戏窗口上弹出 Alt+Z 横幅

> 2026-12-15 实施后：第 6 节写的是调研当时的 HWND flip 交换链，用来说明横幅从哪条呈现路径来。现行呈现以 [ADR 0024](../decisions/0024-opaque-scrgb-composition-preview.md) 为准，硬件上的横幅和 HDR 静止仍未验证。下文的“今天”和行号都指调研当时的代码。

- 调研日期：2026-12-15
- 范围：NVIDIA 开发者论坛对游戏内叠层通知的说明，MailCraft 合并 PR 及其改动的 wgpu 呈现代码，微软 DXGI / DirectComposition / Advanced Color 文档，ShareX、Flameshot、PowerToys、Windows Terminal 的源码与相关 issue，以及 NVIDIA 公开 NVAPI 头文件
- 问题：Windows 上一块盖住整台显示器的非游戏窗口在做 DXGI flip present 时，为何会引出 NVIDIA App / GeForce 叠层的绿色 “Press Alt+Z” 横幅；哪些呈现改动有源码或日志证明能避开这次分类，以及对 Lumiere 当前 scRGB 区域预览意味着什么

## 结论

NVIDIA 没有公布这条横幅的判定算法。2023 年 NVIDIA 开发者论坛的版主把 GeForce Experience 决定显示该通知的内部 hook 称为专有实现，并只给出一句概括：做了某一组 GPU 初始化调用的应用或游戏都可能触发，这些调用可以是程序自己发出的，也可以经由系统调用间接发生。他同时说明，这条弹出是在告诉用户可以使用 Overlay，Overlay 本体此时还没有加载。同年 12 月他又写道，没有程序化接口能阻止 GeForce Experience 识别某些使用 GPU 的图形应用并为它们建档。这些回复没有提到 independent flip、`ShowHotKeyMessage`、`bIFlip` 或 `isGame`。

把横幅和 independent flip 连在一起的，是应用自己读 `CaptureCore.log` 的观察。MailCraft 在 2026-11-28 合并的 [PR 1833](https://github.com/UCSLabs/mailcraft/pull/1833) 记录：一块用窗口交换链呈现、并且一打开就最大化的窗口，会被 Windows 提升为 independent flip；该进程的日志从 profile 里的 `isGame: 0` 变成 `game[1]`、`bIFlip = 1`，并出现 `ShowHotKeyMessage`。作者把 DirectX 12 改成带 premultiplied alpha 的 DirectComposition visual 之后，同一台机器上 10 次最大化启动都不再被分类；不加 alpha 的 DirectComposition 仍有 2/6 被分类。这是一台 Windows 11、RTX 5080、驱动 32.0.16.2124 上的观察，对象是普通最大化窗口，不是 Lumiere 这种一开始就按显示器尺寸创建的无边框弹窗。

微软文档说明的是另一件事：flip model 交换链在客户区盖住屏幕、缓冲与屏幕尺寸匹配时可以被 DirectFlip，之后 DWM 可以休眠，帧以 independent flip 直接送上屏幕。文档没有把 alpha mode 写成“关闭 independent flip”的开关。因此 MailCraft 的 “premultiplied alpha 让桌面必须每帧自己混合，所以不会被提升” 是该 PR 作者的解释，不是 DXGI 规范。

对 Lumiere，源码和日志共同支持的最小呈现改动，是保留 `R16G16B16A16_FLOAT` 与 `DXGI_COLOR_SPACE_RGB_FULL_G10_NONE_P709`，把 `CreateSwapChainForHwnd` 换成绑到 DirectComposition visual 的 `CreateSwapChainForComposition`，并把 alpha mode 设为 `DXGI_ALPHA_MODE_PREMULTIPLIED`，同时让缓冲里的 alpha 表示不透明覆盖。这个改动离开 [ADR 0022](../decisions/0022-fp16-native-region-preview.md) 为了不再第二次处理冻结帧而选择的 independent flip。微软写明：HDR 格式在被合成到 SDR 桌面时会被 clamp；目标是普通 SDR 显示器时，FP16 scRGB 超出 `[0, 1]` 的值会被数值裁剪。文档没有把 DWM 的这次合成称为第二次 tone map，也没有说合成后的物理外观与 independent flip 相同。PowerToys 屏幕尺当前已经用 composition swap chain 加 premultiplied alpha 呈现整屏顶层窗口，与 NVIDIA 滤镜/通知相关的 issue 仍开着，线程里没有合入针对这次分类的呈现修改。所以它还不是对 Lumiere 这种监视器大小的 FP16 弹窗已经证实的修复。本次没有在 Windows 上跑过，物理 HDR 外观未验证。

## 1. NVIDIA 公开说过什么

[“How to prevent in-game overlay from triggering?”](https://forums.developer.nvidia.com/t/how-to-prevent-in-game-overlay-from-triggering/256026)（topic 256026，2023-06-08 开帖）里，提问者用 GLFW、ImGui 和 OpenGL 写普通应用，启动时游戏内叠层会像对待游戏一样出现，而 Blender 不会。版主 MarkusHoHo 在 2023-06-09 回复：

> The internal hooks of GFE how it decides to show this notification are proprietary, so I can’t share that with you. Generally speaking it will be triggered by any app or game that does a certain set of GPU initialization calls either explicitly or implicitly through OS system calls. Why Blender does not trigger this I don’t know.

2023-06-12 他补充：如果只是他贴出的那条弹出，它告诉用户可以使用 Overlay，但 Overlay 本身尚未加载或运行；更细的控制会有帮助，他会把反馈转给开发团队。2025-08-18 同一线程里，他补充了一个用户侧开关：在按默认 Alt+Z 打开的 NVIDIA overlay 自己的设置里可以关掉这条通知，并且写明这与应用识别是分开的（“independent from the app recognition”）。这是关闭通知，不是让进程不被识别成游戏。

[后一线程](https://forums.developer.nvidia.com/t/how-to-prevent-in-game-overlay-for-my-glfw-opengl-application/276247)（topic 276247，2023-12-15）里，同一位版主在 2023-12-18 写道：

> I am afraid that there is no programmatic way to avoid GeForce Experience to recognize and profile certain Graphics applications using the GPU.

他接着说，改变这个行为不容易，否则会削弱游戏功能；对“在 SDK 里放一个检测开关”的建议，他担心游戏玩家会因此失去 FPS 显示。线程里没有给出检测步骤、日志字段或可调用的 NVAPI。

这两条是 NVIDIA 员工对通知触发条件的公开说明。它们没有定义算法，也没有把 independent flip 或全屏覆盖列成条件。

## 2. 日志观察：MailCraft 把横幅和 independent flip 连在一起

[MailCraft PR 1833](https://github.com/UCSLabs/mailcraft/pull/1833) 由作者在自己的机器上复现，2026-11-28 合并，merge commit `1da1c782f44526a351e919066d4398abf5bd0b13`。PR 正文写的原因是：NVIDIA 自己的 `C:\ProgramData\NVIDIA Corporation\ShadowPlay\CaptureCore.log` 显示这条链。DirectX 12 通过窗口创建的 swap chain 呈现（作者称为 wgpu 的默认路径）。窗口铺满屏幕后，Windows 把该 swap chain 提升为 independent flip。叠层查看程序最初的若干帧，以 independent flip 呈现的程序被分类为游戏：profile 里 `isGame: 0`，随后是 `game[1]`、`bIFlip = 1` 和 `ShowHotKeyMessage`。一开始不是最大化的窗口从未被分类，后来才最大化的窗口也没有。

同一正文里的计数，全部来自这一台机器（Windows 11，RTX 5080，驱动 32.0.16.2124，另有一块 AMD iGPU，NVIDIA App 叠层打开）。每次运行读该进程在 `CaptureCore.log` 里的结论：

| 呈现 | 最大化启动被分类为游戏 |
| --- | --- |
| 窗口 swap chain（修改前） | 每次（已安装的 0.14.0 与本地构建） |
| DirectComposition，无 alpha | 6 次里 2 次 |
| DirectComposition，premultiplied alpha | 10 次里 0 次；其中 3 次在叠层最初检查期间窗口一直重绘 |

PR 明确写了没有检查的范围：其他 NVIDIA 驱动和 GPU、只有 AMD 或 Intel 的机器、Windows 10，以及用鼠标实时改变窗口大小。

合入的代码在 [`graphics.rs`](https://github.com/UCSLabs/mailcraft/blob/1da1c782f44526a351e919066d4398abf5bd0b13/apps/mailcraft/src/graphics.rs)：

- `choose_presentation` 默认返回 `Dx12SwapchainKind::DxgiFromVisual`（[第 73–74 行](https://github.com/UCSLabs/mailcraft/blob/1da1c782f44526a351e919066d4398abf5bd0b13/apps/mailcraft/src/graphics.rs#L73-L74)）。同文件第 72 行的注释复述 `game[1]`、`bIFlip = 1`，并写否则日志是 “Not a game”。
- `premultiplied_backbuffer` 仅在后端就是 `Backends::DX12` 且呈现是 `DxgiFromVisual` 时为真（[第 90–91 行](https://github.com/UCSLabs/mailcraft/blob/1da1c782f44526a351e919066d4398abf5bd0b13/apps/mailcraft/src/graphics.rs#L90-L91)）。
- 该组合下把 `options.viewport.transparent` 设为 `Some(true)`（[第 97–102 行](https://github.com/UCSLabs/mailcraft/blob/1da1c782f44526a351e919066d4398abf5bd0b13/apps/mailcraft/src/graphics.rs#L97-L102)）。
- [`main.rs` 第 181 行](https://github.com/UCSLabs/mailcraft/blob/1da1c782f44526a351e919066d4398abf5bd0b13/apps/mailcraft/src/main.rs#L181) 把清屏色定义为 `egui::Color32::from_rgb(12, 12, 12)`。测试 [`the_clear_colour_is_opaque`](https://github.com/UCSLabs/mailcraft/blob/1da1c782f44526a351e919066d4398abf5bd0b13/apps/mailcraft/src/graphics_tests.rs#L102-L103) 的注释写明：premultiplied alpha 下，带透明的清屏色会把窗口后面的内容透出来。
- [`graphics_tests.rs` 第 68–76 行](https://github.com/UCSLabs/mailcraft/blob/1da1c782f44526a351e919066d4398abf5bd0b13/apps/mailcraft/src/graphics_tests.rs#L68-L76) 锁定默认选择：`DxgiFromVisual`、`premultiplied_backbuffer` 为真、viewport transparent 为 `Some(true)`。`DxgiFromHwnd` 时 `premultiplied_backbuffer` 为假。

PR 讨论里，作者写他们用的是 wgpu-types 30.0.1。我打开的 [wgpu 30.0.1 `dx12/mod.rs`](https://github.com/gfx-rs/wgpu/blob/v30.0.1/wgpu-hal/src/dx12/mod.rs) 里，`SurfaceTarget::Visual` 与 `VisualFromWndHandle` 走 `IDXGIFactory2::CreateSwapChainForComposition`（[第 1545–1547 行](https://github.com/gfx-rs/wgpu/blob/v30.0.1/wgpu-hal/src/dx12/mod.rs#L1545-L1547)），`WndHandle` 走 `CreateSwapChainForHwnd`（[第 1571–1573 行](https://github.com/gfx-rs/wgpu/blob/v30.0.1/wgpu-hal/src/dx12/mod.rs#L1571-L1573)）。同一文件里 `MakeWindowAssociation(DXGI_MWA_NO_WINDOW_CHANGES | DXGI_MWA_NO_ALT_ENTER)` 只挂在 HWND 目标上（[第 1661–1670 行](https://github.com/gfx-rs/wgpu/blob/v30.0.1/wgpu-hal/src/dx12/mod.rs#L1661-L1670)）。[同标签的 `conv.rs`](https://github.com/gfx-rs/wgpu/blob/v30.0.1/wgpu-hal/src/auxil/dxgi/conv.rs#L292-L296) 把 `CompositeAlphaMode::PreMultiplied` 映射为 `DXGI_ALPHA_MODE_PREMULTIPLIED`，把 `Opaque` 映射为 `DXGI_ALPHA_MODE_IGNORE`。

MailCraft 的测试断言的是 `DxgiFromVisual`、本地的 `premultiplied_backbuffer` 辅助函数，以及 transparent 为 `Some(true)`。它没有断言 eframe 最终写进 swap chain 的 `DXGI_ALPHA_MODE`。作者在 `graphics.rs` 的注释里写：窗口标成 transparent 时，eframe 才给 swap chain premultiplied alpha。我另外打开的 [egui-wgpu `winit.rs`（`fe8b1edf`）第 221–226 行](https://github.com/emilk/egui/blob/fe8b1edf/crates/egui-wgpu/src/winit.rs#L221-L226) 在 `support_transparent_backbuffer` 为真时优先选择 `CompositeAlphaMode::PreMultiplied`。我没有把这份 egui 提交与 MailCraft 的 lockfile 对齐，所以它说明 egui-wgpu 的实现，不单独证明 1833 编译到的那一版 eframe 字节级相同。

这条链要分成三层：

1. NVIDIA 文档没有写 `ShowHotKeyMessage` / `bIFlip` / `isGame`。这些字符串出现在 MailCraft 作者对 `CaptureCore.log` 的转述里。PR 正文没有贴出原始日志行。
2. “最大化的 HWND flip 会被分类，premultiplied DirectComposition 在这 10 次里没有” 是该 PR 的实验记录。
3. “桌面必须每帧混合，所以不会被提升” 是作者对实验的解释。第 3 节的微软文档没有把 premultiplied alpha 写成禁止 DirectFlip 的条件。

## 3. 微软文档：何时提升，以及合成怎样对待 HDR

### 3.1 independent flip 的条件

[For best performance, use DXGI flip model](https://learn.microsoft.com/en-us/windows/win32/direct3ddxgi/for-best-performance--use-dxgi-flip-model) 把 DirectFlip 和 independent flip 描述为 flip model swap chain 的优化，可以像独占全屏那样绕过桌面合成，把应用帧直接送上屏幕。它按能力从低到高列了三种：

1. DirectFlip：swap chain 缓冲与屏幕尺寸一致，并且窗口客户区盖住屏幕。这时用应用的 swap chain 上屏，而不是 DWM 的 swap chain。
2. 带 panel fitter 的 DirectFlip：客户区仍盖住屏幕，缓冲尺寸落在硬件相关的缩放范围内（文中举例 0.25 倍到 4 倍），由扫描硬件缩放。
3. 带 multi-plane overlay 的 DirectFlip：缓冲相对窗口尺寸落在硬件相关的缩放范围内，DWM 可以为应用保留一块硬件扫描平面，并可能把它拉伸到屏幕上一块做了 alpha 混合的子区域。

一旦进入 DirectFlip，DWM 可以休眠，只在应用之外的桌面内容变化时醒来。帧独立地直接上屏。这就是文中的 independent flip，上面三种都可以进入。其他桌面内容盖上来时，DWM 可以回到合成、在应用缓冲上反向合成，或继续用 MPO 维持 independent flip。

同一页写明：HDR 格式（`R10G10B10A2_UNORM` 或 `R16G16B16A16_FLOAT`）的内容不会被 clamp，除非它被合成到 SDR 桌面。

[Composition swapchain 编程指南](https://learn.microsoft.com/en-us/windows/win32/comp_swapchain/comp-swapchain) 描述的是另一套 Windows 11 composition swapchain API，不是 `IDXGIFactory2::CreateSwapChainForComposition`。它仍把三条路径写清楚：默认是把 present 交给 DWM，由 DWM 渲染一帧再送上显示器，这叫 Composition；DWM 也可以把缓冲直接扫描出去（direct scanout），方式是 MPO 或 direct flip；再进一步由图形内核直接显示、完全绕过 DWM，这叫 independent flip。该页写明，要自动获得后两种模式，表面必须按“可直接显示”分配；否则系统合成器仍能把它合成上屏，但不会进入 independent flip。这页同样没有写 alpha mode 能禁止提升。

### 3.2 alpha mode 与合成 swap chain

[`DXGI_ALPHA_MODE`](https://learn.microsoft.com/en-us/windows/win32/api/dxgi1_2/ne-dxgi1_2-dxgi_alpha_mode) 的定义是：

- `DXGI_ALPHA_MODE_PREMULTIPLIED`：每个颜色先按 alpha 缩放。通常任何颜色通道都不大于 alpha。若 premultiplied 格式里某个颜色通道大于 alpha，标准 source-over 混合数学会得到 additive blend。
- `DXGI_ALPHA_MODE_IGNORE`：忽略透明度行为。

[`DXGI_SWAP_CHAIN_DESC1`](https://learn.microsoft.com/en-us/windows/win32/api/dxgi1_2/ns-dxgi1_2-dxgi_swap_chain_desc1) 写明该结构用于 `CreateSwapChainForHwnd` 和 `CreateSwapChainForComposition`。flip model（`FLIP_DISCARD` 或 `FLIP_SEQUENTIAL`）的格式必须是 `R16G16B16A16_FLOAT`、`B8G8R8A8_UNORM`、`R8G8B8A8_UNORM` 或 `R10G10B10A10_UNORM`，采样数为 1，缓冲数 2 到 16。`CreateSwapChainForComposition` 不允许把宽高设为 0。这页没有说 premultiplied alpha 会阻止 DirectFlip。

[`CreateSwapChainForComposition`](https://learn.microsoft.com/en-us/windows/win32/api/dxgi1_2/nf-dxgi1_2-idxgifactory2-createswapchainforcomposition)（页面更新于 2023-02-16）创建一个可送进 DirectComposition、XAML 或 WinUI 的 swap chain，以便在窗口里合成。该页要求 `SwapEffect` 为 `DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL`，`Scaling` 为 `DXGI_SCALING_STRETCH`。`SetFullscreenState`、`GetHwnd` 等方法在这种 swap chain 上无效。绑定方式是 `IDCompositionVisual::SetContent`，再把 visual 放进由 [`IDCompositionDevice::CreateTargetForHwnd`](https://learn.microsoft.com/en-us/windows/win32/api/dcomp/nf-dcomp-idcompositiondevice-createtargetforhwnd) 创建的 target。`topmost` 为 TRUE 时，visual tree 画在该窗口的子窗口之上。该页还写明：DirectComposition 内容总是盖在通过 `GetDC` 或 DirectX Present 直接画到同一 HWND 上的内容之上；子窗口是否裁切这棵 visual tree 由 `topmost` 决定。它没有要求 `WS_EX_NOREDIRECTIONBITMAP`，也没有提到 NVIDIA。

[Advanced Color 文档](https://learn.microsoft.com/en-us/windows/win32/direct3darticles/high-dynamic-range) 在 “Use a flip presentation model effect” 一节把 `CreateSwapChainForHwnd`、`CreateSwapChainForComposition` 和 `CreateSwapChainForCoreWindow` 放在一起：必须使用 `FLIP_SEQUENTIAL` 或 `FLIP_DISCARD`，这样 swap chain 才有资格接受 DWM 的 Advanced Color 处理以及各种全屏优化。因此，方法页上的 “只能 FLIP_SEQUENTIAL” 与这篇里的 “两种 flip effect 都可以” 需要同时记住；我打开的方法页原文仍写必须是 `FLIP_SEQUENTIAL`。

[`WS_EX_NOREDIRECTIONBITMAP`](https://learn.microsoft.com/en-us/windows/win32/winmsg/extended-window-styles) 的全部说明是：窗口不渲染到 redirection surface，用于没有可见内容、或用其他机制提供画面的窗口。

[`MakeWindowAssociation`](https://learn.microsoft.com/en-us/windows/win32/api/dxgi/nf-dxgi-idxgifactory-makewindowassociation) 只让 DXGI 监视 Alt+Enter、打印屏幕和显示模式变化。`DXGI_MWA_NO_ALT_ENTER` 阻止 DXGI 响应 Alt+Enter。文档没有把这些标志和游戏叠层联系起来。wgpu 30.0.1 只在 HWND swap chain 上设置 `DXGI_MWA_NO_WINDOW_CHANGES | DXGI_MWA_NO_ALT_ENTER`，而 MailCraft 记录触发横幅的正是这条 HWND 路径。因此在这条已打开的源码里，该标志和横幅同时存在，不能把它当成退出分类的开关。

下面这些呈现差异，要分开写“文档证明了什么”和“谁观察到横幅停了”：

| 改动 | 微软文档 | 横幅 |
| --- | --- | --- |
| 窗口盖住屏幕的 flip model | 满足 DirectFlip 的尺寸与覆盖条件，可以进入 independent flip | MailCraft：HWND swap chain 且一打开就最大化时，每次都被分类 |
| 窗口一开始不铺满屏幕 | DirectFlip 的前两种要求客户区盖住屏幕；MPO 仍可能提升一块子区域 | MailCraft：非最大化，以及后来才最大化，没有被分类。没有第二份日志复现 |
| DirectComposition / `CreateSwapChainForComposition` | 把缓冲交给合成器；仍可能被 direct flip / independent flip | MailCraft：无 alpha 时 6 次里 2 次仍被分类 |
| `DXGI_ALPHA_MODE_PREMULTIPLIED` | 定义 source-over；通道大于 alpha 时成为 additive blend。MPO 条目允许扫描一块 alpha 混合区域 | MailCraft：加上它之后 10 次里 0 次。文档没有把它写成禁止提升 |
| `DXGI_ALPHA_MODE_IGNORE` | 忽略透明度 | MailCraft 的 “无 alpha” 组仍会被分类。Lumiere 当前用的就是这个值 |
| `WS_EX_NOREDIRECTIONBITMAP` | 不使用 redirection surface | 没有文档或已打开的 PR 证明它单独阻止横幅。PowerToys 屏幕尺设置了它，见第 4 节 |
| blt（`DISCARD` / `SEQUENTIAL`） | DirectFlip 被写成 flip model 的优化；Advanced Color 要求 flip model | 没有已打开的源码证明改回 blt 能停横幅 |
| `MakeWindowAssociation` / `DXGI_MWA_NO_ALT_ENTER` | 只控制 DXGI 的 Alt+Enter、打印屏幕和模式切换 | wgpu 的 HWND 路径会设置它，而 MailCraft 的旧路径仍触发横幅 |

### 3.3 FP16 scRGB 合成 swap chain，以及 DWM 会不会再处理亮度

Advanced Color 文档把通用路径定为 Option 1：`DXGI_FORMAT_R16G16B16A16_FLOAT`。浮点 swap chain 默认按 `DXGI_COLOR_SPACE_RGB_FULL_G10_NONE_P709` 对待，这与 DWM 使用的像素格式和色彩空间相同。该组合可以表示物理上可能的颜色，并做包括混合在内的任意处理。scRGB 用 `[0, 1]` 以外的值表示 sRGB 色域之外和/或高于 80 nits 的颜色；文档举例 `(1, 1, 1)` 是 D65 白 80 nits，`(12.5, 12.5, 12.5)` 是同一白点的 1000 nits。文档写明旧 scRGB 标准里 -0.5 到 7.5 以外并没有强制 clamp。

[`IDXGISwapChain3::SetColorSpace1`](https://learn.microsoft.com/en-us/windows/win32/api/dxgi1_4/nf-dxgi1_4-idxgiswapchain3-setcolorspace1) 的页面只说明它设置 swap chain 的色彩空间，没有把调用限制在 HWND swap chain。因此一篇把 Composition 列为合法创建方式、并把 FP16 默认为 G10 的文档，加上这个按 swap chain 设置色彩空间的方法，支持 “composition swap chain 仍然可以使用 `R16G16B16A16_FLOAT` 和 `DXGI_COLOR_SPACE_RGB_FULL_G10_NONE_P709`”。我打开的页面没有写这个组合会被 API 拒绝。

DWM 在 HDR 模式下的合成色彩空间（CCCS）是 scRGB（BT.709/sRGB 原色、线性 gamma）加 FP16。HDR 模式下 Windows 分两段做色彩管理：DWM 先把每个应用从自己的色彩空间转换到 CCCS 再混合；显示内核再把 OS framebuffer 从 CCCS 转到链路上的 BT.2100 ST.2084。两段都是色彩空间转换（矩阵和 1DLUT）。超出显示器目标色域的颜色被数值裁剪。HDR 上 `1.0` 按场景参考的 80 nits 解释，SDR Advanced Color 上 `1.0` 按显示器的参考白解释。

当显示器不支持相应 Advanced Color 能力时，文档写 DWM 会用数值裁剪把内容降到显示器能力以内：画到 FP16 scRGB swap chain 并指向一台普通显示器时，`[0, 1]` 以外的值被裁掉。窗口跨在能力不同的显示器上时也会这样。flip model 那一页用的词是 clamp，条件是 “composed to an SDR desktop”。

文档里名为 tone mapping 的一节，是要求应用自己按显示器能力压缩 HDR 内容。我打开的这几页没有写 “DWM 在合成 FP16 scRGB 时会做第二次 tone map”。它们写的是：转换到 CCCS、混合、再转换到链路格式，以及对超色域或 SDR 目标做数值裁剪/clamp。

wgpu 30.0.1 在 `SetColorSpace1` 附近有一条注释，说 Windows 在 scRGB 里合成并把色彩空间 tone-map 到输出，且称这是微软文档的说法（[`dx12/mod.rs` 第 1648–1652 行](https://github.com/gfx-rs/wgpu/blob/v30.0.1/wgpu-hal/src/dx12/mod.rs#L1648-L1652)）。这是 wgpu 源码里的注释。上面引用的微软页面使用的是 convert、clip 和 clamp，没有在这一步使用 tone map 这个词。

2014 年微软杂志文章 [High-Performance Window Layering Using the Windows Composition Engine](https://learn.microsoft.com/en-us/archive/msdn-magazine/2014/june/windows-with-c-high-performance-window-layering-using-the-windows-composition-engine) 描述了无 redirection surface 时用 `CreateSwapChainForComposition` 和 `DXGI_ALPHA_MODE_PREMULTIPLIED` 的窗口模式，并写当时 flip model 只支持这一种 alpha。当前的 `DXGI_SWAP_CHAIN_DESC1` 页允许 flip model 使用 `DXGI_ALPHA_MODE_IGNORE`，也允许 FP16。以当前 API 页为准。

## 4. 截图和叠层工具实际怎样呈现

### 4.1 ShareX：GDI+ 画位图，issue 处理的是 NVIDIA 自己的窗口

当前区域窗口仍是 WinForms `RegionCaptureForm`。全屏模式去掉边框、铺到屏幕边界并置顶（[commit `79517fee` 第 206–213 行](https://github.com/ShareX/ShareX/blob/79517fee/ShareX.ScreenCaptureLib/Forms/RegionCaptureForm.cs#L206-L213)）。`OnPaint` 用 `Graphics` 画背景（[第 887–904 行](https://github.com/ShareX/ShareX/blob/79517fee/ShareX.ScreenCaptureLib/Forms/RegionCaptureForm.cs#L887-L904)），背景来自内存 `Bitmap` 的 `TextureBrush`。我在这个文件里没有看到 DXGI swap chain。

[Issue 2637](https://github.com/ShareX/ShareX/issues/2637) 和 [Issue 6147](https://github.com/ShareX/ShareX/issues/6147) 描述的是 NVIDIA Share 自己的全屏透明窗口挡住 ShareX 的窗口命中，使区域吸附失效。6147 的后续说明指向忽略特定窗口类的提交。这是在枚举窗口时跳过 NVIDIA 的窗口，不是 ShareX 改自己的呈现来避免被分类。我没有在这两个 issue 里看到 ShareX 合入 DXGI 呈现修改。

### 4.2 Flameshot：QWidget 里画 QPixmap

Windows 上 `CaptureWidget` 使用 `Qt::WindowStaysOnTopHint | Qt::FramelessWindowHint | Qt::SubWindow`，再移到目标屏幕并按 pixmap 尺寸缩放（[master `capturewidget.cpp` 第 141–146 行](https://github.com/flameshot-org/flameshot/blob/master/src/widgets/capture/capturewidget.cpp#L141-L146)）。`paintEvent` 用 `QPainter::drawPixmap` 画冻结的 `QPixmap`（[第 667–692 行](https://github.com/flameshot-org/flameshot/blob/master/src/widgets/capture/capturewidget.cpp#L667-L692)）。这个 cpp 文件没有创建 DXGI swap chain。Qt 平台插件自己是否使用 DXGI，不在我打开的 Flameshot 源码里。

### 4.3 PowerToys

屏幕尺（Measure Tool）的窗口是按显示器尺寸创建的弹出窗口：`WS_EX_NOREDIRECTIONBITMAP | WS_EX_TOOLWINDOW`，非调试构建再加 `WS_EX_TOPMOST`，样式为 `WS_POPUP`（[`OverlayUI.cpp` 第 44–61 行](https://github.com/microsoft/PowerToys/blob/main/src/modules/MeasureTool/MeasureToolCore/OverlayUI.cpp#L44-L61)）。上屏的 swap chain 在 `DxgiAPI::CreateD2D1RenderTarget`：`B8G8R8A8_UNORM`、`FLIP_DISCARD`、缓冲数 2、`DXGI_ALPHA_MODE_PREMULTIPLIED`、`CreateSwapChainForComposition`，然后 `CreateTargetForHwnd(window, true)`、`IDCompositionVisual::SetContent`、`Commit`（[`DxgiAPI.cpp` 第 96–145 行](https://github.com/microsoft/PowerToys/blob/main/src/modules/MeasureTool/MeasureToolCore/DxgiAPI.cpp#L96-L145)）。UI 循环里 `Present(1, 0)`（[`OverlayUI.cpp` 第 216 行](https://github.com/microsoft/PowerToys/blob/main/src/modules/MeasureTool/MeasureToolCore/OverlayUI.cpp#L216)）。

`ScreenCapturing.cpp` 里还有一个 `CreateSwapChainForComposition`，格式由调用方传入，屏幕尺传入 `B8G8R8A8UIntNormalized`，alpha 也是 premultiplied。我通读了该文件：它把 WGC 帧复制到 CPU staging 纹理，没有调用 `Present`，也没有把这个 swap chain 绑到 HWND。上屏的是前一段 `DxgiAPI`。

与 NVIDIA 相关的 issue 是用户报告，不是 `CaptureCore.log`：

- [Issue 27801](https://github.com/microsoft/PowerToys/issues/27801)（0.72.0，2023-08-03）：打开屏幕尺后出现 “Nvidia overlay notification”，屏幕对比度升到 100%。维护者 yuyoyuppe 回复：他们用 3D API 画尺子控件和截屏内容，所以听起来像 NVIDIA 把尺子当成游戏或影片并套用设置。线程里没有呈现修改。2024-02-29 报告者说已经一段时间没再遇到，issue 关闭。
- [Issue 25088](https://github.com/microsoft/PowerToys/issues/25088) 仍开放，页面更新时间为 2026-12-13。0.68.1 上使用尺子会引出 NVIDIA GeForce Experience 3.27.0.112 的视觉滤镜。时间线里没有合入修复。[Issue 34021](https://github.com/microsoft/PowerToys/issues/34021) 被标为它的重复。
- [Issue 29730](https://github.com/microsoft/PowerToys/issues/29730) 的标题是屏幕尺触发 NVIDIA “game mode” 并让屏幕变白。维护者把它指向 Mica For Everyone 的兼容问题（#28217），没有改呈现。

这些 issue 证明：屏幕尺被用户和一名维护者与 NVIDIA 的游戏/影片处理联系在一起，而且没有落地一个以停掉该行为为目标的代码修改。它们没有引用 `ShowHotKeyMessage`。我没能取到 `DxgiAPI.cpp` 的提交历史（GitHub API 403），所以不能证明 2023 年的 0.68 / 0.72 二进制已经是今天这份 composition swap chain。能肯定的是今天 main 上的上屏路径就是 composition + premultiplied alpha，而 25088 到 2026-12-13 仍没有对应的呈现修复。

Text Extractor（PowerOCR）自己抓屏用的是 GDI+：`Graphics.CopyFromScreen`（[`ScreenCaptureService.cs` 第 37–41 行](https://github.com/microsoft/PowerToys/blob/main/src/modules/PowerOCR/PowerOCR/Services/ScreenCaptureService.cs#L37-L41)）。叠层是 WinUI 窗口，去掉标题栏和重叠窗口样式，再 `MoveAndResize` 到该显示器边界（[`OCROverlay.xaml.cs` 第 45–77 行](https://github.com/microsoft/PowerToys/blob/main/src/modules/PowerOCR/PowerOCR/PowerOCRXAML/OCROverlay.xaml.cs#L45-L77)）。这两个文件没有创建 DXGI swap chain。WinUI 运行时内部怎样把窗口合成上屏，不在我打开的应用代码里。

Crop And Lock 的缩略图窗口是普通重叠窗口，画面来自 `DwmRegisterThumbnail` / `DwmUpdateThumbnailProperties`（[`ThumbnailCropAndLockWindow.cpp` 第 68–77 行与第 151 行](https://github.com/microsoft/PowerToys/blob/main/src/modules/CropAndLock/CropAndLock/ThumbnailCropAndLockWindow.cpp#L68-L77)）。这不是应用自己的 DXGI HWND flip present。

FancyZones 的本机窗口在 `FancyZones::Run` 里以 `WS_EX_TOOLWINDOW` 和 `WS_POPUP` 创建，位置和尺寸都是 0（[`FancyZones.cpp` 第 423–425 行](https://github.com/microsoft/PowerToys/blob/main/src/modules/fancyzones/FancyZonesLib/FancyZones.cpp#L423-L425)）。该文件没有 swap chain。我没有把 FancyZones 编辑器的每个 XAML 表面都打开。

### 4.4 Windows Terminal、wgpu、egui

[Terminal issue 11230](https://github.com/microsoft/terminal/issues/11230) 报告 NVIDIA 游戏叠层把 Windows Terminal 当成游戏。维护者 miniksa 写道：软件渲染仍然使用 DirectX，只是改走 WARP；他会去问 NVIDIA。次日他写道，NVIDIA 已答应把 Windows Terminal 的二进制加进叠层排除名单，并预计要数月才会随驱动到达用户。issue 以 `Resolution-External` 关闭。线程里没有 Terminal 改 swap chain 的提交。同线程还记录，他们和 NVIDIA 谈过“什么算游戏”的启发式，以及 DX 与驱动之间是否该有标志；这是会议转述，不是公开的 API 说明。

[Issue 7816](https://github.com/microsoft/terminal/issues/7816) 最初被维护者描述为显卡配套软件把 Terminal 当成游戏。后续评论确认那次截图来自 NZXT CAM，不是 NVIDIA 横幅。11230 引用了 7816，但 7816 的结论不能当成 NVIDIA 横幅的复现。

wgpu 与 egui 的源码我只在解释 MailCraft 的 `DxgiFromVisual` 和 transparent viewport 时打开。我没有找到一份以这条 Alt+Z 横幅为主题、并已合并的 wgpu 或 egui PR。

Snipaste 和 PixPin 是闭源程序。这里不猜测它们的做法。

## 5. 退出接口与 `0x809D5F60`

[nvidiaProfileInspector issue 64](https://github.com/Orbmu2k/nvidiaProfileInspector/issues/64) 仍开放。作者 JohnEdwa 在 2021-01-09 写道：把未知设置 `0x809D5F60` 设为 `0x10000000`，会为该程序关闭 Nvidia Overlay、ShadowPlay 和 Instant Replay。评论里 phiharri 在 2022-09-07 补充：`0x08000001` 会在未以标准独占模式运行、或不在“魔法数据库”里的应用上打开叠层功能，并希望 NVIDIA 公开这个位域。issue 标题把该值称为 “Unknown”。帖子没有指向 NVIDIA 文档。

我打开了这两份公开头文件并全文搜索：

- [docs.nvidia.com 上的 `NvApiDriverSettings.h` 源码页](https://docs.nvidia.com/nvapi/_nv_api_driver_settings_8h_source.html)，以及 GitHub [`NVIDIA/nvapi` `main` 的 `NvApiDriverSettings.h`](https://github.com/NVIDIA/nvapi/blob/main/NvApiDriverSettings.h)（1460 行）。
- [docs.nvidia.com 的 `nvapi.h` 参考](https://docs.nvidia.com/nvapi/nvapi_8h.html)，以及 GitHub [`NVIDIA/nvapi` `main` 的 `nvapi.h`](https://github.com/NVIDIA/nvapi/blob/main/nvapi.h)（26248 行）。

`809D5F60`、`ShadowPlay`、`ShowHotKey`、`Freestyle`、`IsGame`、`not a game`、`InGameOverlay` 都没有出现。`nvapi.h` 里函数名匹配 Overlay、Game、Shadow 或 Ansel 的，只有 `NvAPI_D3D_ConfigureAnsel`。它旁边的注释写的是配置 AnselShim，包括热键。设置头里名字带 overlay 的是 `OGL_OVERLAY_SUPPORT`（字符串 “Enable overlay”，ID `0x206C28C4`）、`OGL_OVERLAY_PIXEL_TYPE`，以及 `VRROVERLAYINDICATOR`（“Display the VRR Overlay Indicator”）。这些标识符都不是 `0x809D5F60`，头文件也没有把它们定义成 GeForce 游戏内叠层或 “本进程不是游戏” 的开关。

NVAPI 确实公开了驱动配置文件接口，例如 `NvAPI_DRS_CreateApplication`。公开头文件里没有一个设置被定义为 “这个进程不是游戏”。`0x809D5F60` 因此保持为 nvidiaProfileInspector issue 里的未公开逆向数值。它不适合作为 Lumiere 的默认行为：没有 NVIDIA 文档定义它，写入驱动配置还会改变该可执行文件的录制与叠层，而不仅是关掉一条横幅。

## 6. 对 Lumiere 的含义

调研当时，区域预览的窗口是 `CreateWindowExW(WS_EX_TOPMOST | WS_EX_TOOLWINDOW, ..., WS_POPUP)`，尺寸为该显示器的物理边界（[`overlay.rs` 第 1016–1029 行](../../crates/capture-windows/src/overlay.rs#L1016-L1029)）。第一帧 `Present` 之后用 `SetWindowPos(..., SWP_SHOWWINDOW)` 和 `SetForegroundWindow` 显示（[第 1116–1131 行](../../crates/capture-windows/src/overlay.rs#L1116-L1131)）。swap chain 来自 `CreateSwapChainForHwnd`，格式 `DXGI_FORMAT_R16G16B16A16_FLOAT`，`DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL`，`DXGI_ALPHA_MODE_IGNORE`，缓冲数 2，再 `SetColorSpace1(DXGI_COLOR_SPACE_RGB_FULL_G10_NONE_P709)`（[`presenter.rs` 第 60–82 行](../../crates/capture-windows/src/overlay/presenter.rs#L60-L82)）。冻结纹理被 `CopyResource` 到这个 back buffer（[第 251 行](../../crates/capture-windows/src/overlay/presenter.rs#L251)），然后 `Present(0, ...)`（[第 135 行](../../crates/capture-windows/src/overlay/presenter.rs#L135)）。窗口一旦显示，客户区盖住该显示器，缓冲尺寸就是该显示器尺寸。这满足第 3.1 节 DirectFlip 的第一种条件。全屏截图不创建这个窗口，因此不会走这条 HWND flip present。

[ADR 0022](../decisions/0022-fp16-native-region-preview.md) 规定 Windows 区域预览通过 independent FP16 flip-model swap chain 和 `RGB_FULL_G10_NONE_P709` 呈现保留下来的 WGC RGBA16F/scRGB 帧。未遮住的背景不再做第二次 tone map 或归一化。选择 independent flip 是为了这条约束。

若以后要做有日志依据的最小试验，它就是 MailCraft 那条路径，并保持 ADR 的格式与色彩空间：

1. 继续使用 `R16G16B16A16_FLOAT` 和 `DXGI_COLOR_SPACE_RGB_FULL_G10_NONE_P709`。第 3.3 节的文档允许 composition swap chain 使用这一组合。
2. 用 `CreateSwapChainForComposition` 创建 swap chain，`IDCompositionVisual::SetContent` 绑到 `CreateTargetForHwnd` 的 target，不再用 `CreateSwapChainForHwnd`。
3. alpha mode 用 `DXGI_ALPHA_MODE_PREMULTIPLIED`。MailCraft 的无 alpha 组并不能稳定避开分类。
4. 缓冲的 alpha 要表示不透明覆盖。MailCraft 把清屏色做成不透明的 8 位灰，就是为了窗口后面的内容不要透出来。PowerToys 屏幕尺的 Direct2D 目标同样使用 `D2D1_ALPHA_MODE_PREMULTIPLIED`。

HDR 风险要和这条试验写在一起：

- 它离开 independent flip，帧回到 DWM 合成。文档写明合成到 SDR 桌面时 HDR 格式会被 clamp；普通 SDR 显示器上 FP16 在 `[0, 1]` 以外会被数值裁剪。HDR 显示器上，DWM 会先转换到 scRGB CCCS 再混合，显示内核再转换到链路格式并裁剪超色域颜色。文档没有把这称为第二次 tone map，也没有保证与今天直接扫描冻结帧的外观一致。
- `DXGI_ALPHA_MODE_PREMULTIPLIED` 写明：颜色通道大于 alpha 时，source-over 变成 additive blend。scRGB 高光可以大于 1。若 alpha 停在 1 或更小，这些高光就落在文档描述的条件里。MailCraft 只验证了不透明的 `(12, 12, 12)` 清屏色；PowerToys 屏幕尺的上屏格式是 `B8G8R8A8_UNORM`。没有任何已打开的源码证明 FP16 高光走这条 premultiplied 合成路径后仍与 independent flip 一致。
- PowerToys 屏幕尺已经是整屏、置顶、无 redirection bitmap 的 composition + premultiplied 呈现，而 NVIDIA 滤镜/通知的 issue 仍没有代码修复。MailCraft 的 0/10 是最大化的普通窗口，不是这种一创建就盖住显示器的弹窗。把 MailCraft 的结果直接当成 Lumiere 的结果，超出了那份日志的范围。

不建议改回 blt model。Advanced Color 文档要求 flip model，才有资格做 DWM 的 Advanced Color 处理。也没有任何已打开的源码证明 blt 能停掉横幅。

不建议把 `0x809D5F60 = 0x10000000` 写成默认。它没有 NVIDIA 文档。公开 NVAPI 里也没有 “本进程不是游戏” 的开关。

这次调研没有在 Windows 机器上启动 Lumiere，也没有读一台实机的 `CaptureCore.log`。物理 HDR 外观未验证。

## 证据边界

打开并引用的材料：

- NVIDIA 论坛 topic 256026 的 HTML 与 JSON，topic 276247 的 HTML。
- MailCraft PR 1833 页面，以及 merge commit 上的 `graphics.rs`、`graphics_tests.rs`、`main.rs` 中清屏色所在行。
- wgpu `v30.0.1` 的 `wgpu-hal/src/dx12/mod.rs` 与 `auxil/dxgi/conv.rs`；另有一份 egui-wgpu `winit.rs`（`fe8b1edf`），未与 MailCraft 的 lockfile 对齐。
- 第 3 节列出的 learn.microsoft.com 页面，以及 2014 年微软杂志里的 composition 文章。
- ShareX `RegionCaptureForm.cs`（`79517fee`）、Flameshot master 的 `capturewidget.cpp`、PowerToys main 上的 Measure Tool、PowerOCR、Crop And Lock 缩略图窗口、FancyZones.cpp，以及 issue 27801、25088、34021、29730、11230、7816。
- nvidiaProfileInspector issue 64。`docs.nvidia.com` 的 `nvapi.h` 与 `NvApiDriverSettings.h`，以及 GitHub `NVIDIA/nvapi` `main` 上的同名文件。

没有打开，因此不能当作证据：

- 任何一台 Windows 机器上的 `CaptureCore.log` 原文、NVIDIA 驱动，或 Lumiere 的实机画面。论坛 256026 里版主贴的图片没有在这里打开查看。
- Snipaste、PixPin，以及 ShareX / Flameshot 所依赖的 Avalonia、Qt 平台插件内部。
- winit 里 transparent 窗口的具体 Win32 调用。MailCraft 注释说 Windows 上只是一块空的 blur-behind 区域；这句话停留在该 PR 的注释里。
- `DxgiAPI.cpp` 的 git 历史。API 返回 403，所以 2023 年屏幕尺 issue 与今天这份 composition 代码之间没有提交级对应关系。
- wgpu 注释所指向的、我没有打开的那句 “MS docs”。已打开的 Advanced Color 与 flip model 页面使用 clip 和 clamp，不用 tone map 描述 DWM 这一步。
- 博客、论坛二手转述、以及 NVIDIA 二进制的逆向站。`0x809D5F60` 只追溯到 nvidiaProfileInspector issue 64，没有进入 NVAPI 头文件。

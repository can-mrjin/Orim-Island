# Changelog

All notable changes to Orim Island are documented in this file.

Orim Island is built on the MIT-licensed foundation of [wxtsky/CodeIsland](https://github.com/wxtsky/CodeIsland).

## [v1.0.2] - 2026-12-15

### English
- **Keyboard Navigation & VSync Frosted Glass**: Added keyboard session navigation, synchronized frosted glass backdrop rendering during silhouette flights, and refined hover and panel appearance polish.
- **Google Antigravity Integration Hardening**: Improved Antigravity IDE jumping and Hub sidebar focus, stripped the redundant `PreToolUse` hook, stabilized the settings opacity slider, and hardened session title storage (`v1.0.1-beta.4`–`v1.0.1-beta.5`).
- **CI & Release Automation**: Enabled automated tag-triggered GitHub Releases for macOS ARM64 DMGs, selected Xcode 26+ reliably in CodeQL, and adjusted silhouette expand timings (`0.24s / 0.26s / 0.32s`).

### 中文
- **键盘导航与VSync毛玻璃同步**：新增会话列表键盘导航，优化刘海轮廓动画期间的毛玻璃背景同步，打磨悬停与面板外观细节。
- **Google Antigravity集成加固**：完善Antigravity IDE跳转与Hub侧栏聚焦，移除多余的`PreToolUse` hook，修复设置页不透明度滑块稳定性，加固会话标题持久化（涵盖`v1.0.1-beta.4`至`v1.0.1-beta.5`）。
- **CI与发布自动化**：支持`v*` tag自动构建并发布macOS ARM64 DMG，修复CodeQL的Xcode 26+选择逻辑，调整轮廓展开动效时长（`0.24s / 0.26s / 0.32s`）。

## [v1.0.0] - 2026-12-03

### English
- **Inline Session Hover Actions & Single-Card Removal**: Added hover action pills (`Archive`, `Pin`, `Remove`) on the right edge of session cards across all density modes, added single-session removal to the context menu, and upgraded the header archive toggle into a counted capsule.
- **Refined Card Layout & Noise Reduction**: Unified single-line and multi-line card vertical alignment, filtered internal CLI interrupt placeholders (`[Request interrupted by user...]`), replaced raw `#shortId` hashes with prompt-derived headlines, compacted verbose gateway model IDs (`Gemini 4 Hydrogen · xhigh`), deduplicated redundant native host app badges, and displayed `lastActivity` timestamps.
- **Reliable Google Antigravity Jump & Title Sync**: Rebuilt Antigravity conversation jumping with explicit Accessibility permission prompting, async Electron DOM readiness retries, shallow BFS `Sidebar` lookup, automatic collapsed-project expansion, and live Sidebar conversation title backfilling; added a setting to hide one-shot utility helper sessions.
- **macOS Liquid Glass & Settings Polish**: Added native macOS Liquid Glass material mode with adjustable opacity, placed the thinking indicator cleanly beneath the mascot, and upgraded the Settings UI and `QuestionBar` layout.

### 中文
- **会话卡片悬停快捷操作与单条移除**：在所有密度模式的卡片右侧新增悬停快捷胶囊（默认`归档隐藏`、`置顶`、`移除此对话`），右键菜单补齐单条会话移除，并将顶栏归档开关升级为带计数胶囊。
- **卡片视觉对齐与信息降噪**：统一单行与多行卡片垂直居中对齐，过滤`[Request interrupted by user...]`等内部中断占位符，用提问摘要替代`#shortId`哈希尾号，智能精简网关长模型标签（如`Gemini 4 Hydrogen · xhigh`），去除同品牌原生宿主重复徽章，并将卡片时间修正为最后活跃时间（`lastActivity`）。
- **Google Antigravity精准跳转与原生标题同步**：重构Antigravity会话跳转（补齐辅助功能授权引导、Electron DOM异步就绪重试、浅层BFS侧栏定位与跨项目分组自动展开），支持自动同步Antigravity侧栏原生对话标题，并新增隐藏一次性内部辅助会话开关。
- **macOS液态玻璃与设置体验升级**：新增原生macOS Liquid Glass材质模式与不透明度滑块，优化吉祥物下方思考态指示器、`QuestionBar`排版与设置界面视觉体验。

## [v1.2.2] - 2026-11-29

### English
- **Rebranded to Orim Island**: Adopted the unique brand name **Orim Island** (`Orim Island.app`, `Orim-Island.dmg`, `Orim-Island-Windows-1.2.2-win-x64.zip`, `com.orimisland.app`, `can-mrjin/Orim-Island`), with automatic one-time preference migration from both `com.cairn.app` and `com.flowisland.app`.
- **Performance Optimizations**: Cached thread-safe `ISO8601DateFormatter` and `DateFormatter` instances in session/process discovery, skipped redundant main-thread `stat()` calls on active transcripts during 3-second idle sweeps, and reused `JSONDecoder` during Antigravity subagent message indexing.

### 中文
- **品牌焕新为 Orim Island**：正式启用独一无二的新品牌名 **Orim Island**（`Orim Island.app`、`Orim-Island.dmg`、`Orim-Island-Windows-1.2.2-win-x64.zip`、`com.orimisland.app`、`can-mrjin/Orim-Island`），并自动一次性迁移原`com.cairn.app`与`com.flowisland.app`本地偏好设置。
- **性能优化**：为会话与进程发现缓存线程安全的`ISO8601DateFormatter`与`DateFormatter`实例，在3秒空闲巡检中跳过未达阈值的活跃会话主线程磁盘`stat()`调用，并在Antigravity子代理消息索引循环中复用`JSONDecoder`。

## [v1.2.1] - 2026-11-27

### English
- **Task Checklists & Fork Branch Trees**: Non-clickable task progress with 3 selectable styles in **Settings → Appearance**, reliable Claude Desktop `update_plan` / `wrap_up` and Antigravity `update_steps` tracking, collapsible Claude Desktop `(fork)` / `btw:` branch trees, and hidden dim grey dots on idle/read cards.
- **Adaptive Height & Pure AppKit Entry**: Expanded panel height now adapts up to 85% of screen height; removed the blank SwiftUI Settings window on macOS.
- **Updates & Windows Alignment**: Added Sparkle auto-download with Beta channel toggle on macOS, aligned **Cairn for Windows** (`windows/`) with Antigravity protocol support and GitHub Releases update checking, and unified repository links under `can-mrjin/Cairn`.

### 中文
- **任务清单与分支树折叠**：任务进度条改为不可点击并在「设置 → 外观」提供3种样式，完善Claude Desktop与Antigravity任务清单跟踪，支持折叠Claude Desktop `(fork)` / `btw:`分支树，并隐藏空闲/已读卡片上的暗灰点。
- **自适应展开高度与窗口清理**：展开面板高度最高自适应至屏幕高度85%，并彻底移除macOS空白SwiftUI设置窗口。
- **更新通道与Windows对齐**：macOS新增Sparkle自动下载与Beta通道开关；对齐**Cairn for Windows**（支持Antigravity协议与GitHub Releases更新检查），并统一仓库链接至`can-mrjin/Cairn`。

## [v1.2.0] - 2026-11-27

### English
- **Rebranded to Cairn**: New product name (`Cairn`, `Cairn.app`, `Cairn.dmg`, `com.cairn.app`) and new machined brushed-aluminum hardware icon (`AppIcon.icon` / `AppIcon.icns`), with automatic one-time migration of existing `com.flowisland.app` preferences.
- **Full Antigravity Subagent Detection**: Added O(1) parent-agent message resolution for standard `invoke_subagent` subagents (such as `image-generator`, `research`, `browser`, and custom subagents) in addition to Swarm rosters, so all subagents fold into the parent tree and respect root-only sound gating.
- **Always-Visible Right-Wing Unread Dot**: Kept the emerald unread dot visible on the collapsed right wing whenever any conversation has an unread reply, even while another conversation is actively working.

### 中文
- **品牌与图标焕新为 Cairn**：正式更名为 **Cairn**（`Cairn.app`、`Cairn.dmg`、`com.cairn.app`），启用全新博朗拉丝铝工业仪表与叠石路标图标，并自动一次性迁移原 `com.flowisland.app` 本地配置。
- **补全常规 Antigravity 子代理识别**：在 Swarm 成员表之外新增 O(1) 父代理消息直查，将 `invoke_subagent` 派生的普通子代理（如画图、调研、浏览器等）也自动折叠进主对话树并纳入静音控制。
- **未读绿点常驻右侧显示**：只要存在未读回复，收起态右侧始终保留一颗干净的未读绿点，即使其他会话正在运行也不再被隐藏。

## [v1.1.2] - 2026-11-27

### English
- **Hover-to-Expand While Auto-Hidden**: When **Auto-hide When No Active Session** is enabled, moving the pointer over the notch still smoothly reveals and expands the Session Hub panel, then hides cleanly again after the collapse animation finishes.
- **Optional Menu Bar Icon**: Added a **Show Menu Bar Icon** toggle beneath **Auto-hide When No Active Session** so you can keep the menu bar completely clean and still expand via notch hover.
- **Subagent Activity Accounting**: Included active subagents in `deriveSessionSummary` so auto-hide never hides the island while Swarm workers or subagents are still running.

### 中文
- **自动隐藏后支持悬停展开**：开启「无活跃会话时自动隐藏」后，平时隐藏不占空间，鼠标移到刘海区域仍可正常悬停展开面板，移开播完收起动画后再自动隐藏。
- **可选隐藏菜单栏图标**：在「无活跃会话时自动隐藏」下方新增「显示菜单栏图标」开关，可关闭顶部菜单栏图标保持简洁，同时照常通过悬停刘海唤出面板。
- **子代理活跃计数修复**：`deriveSessionSummary`计入子代理运行状态，避免主对话暂停但子代理仍在干活时被误判空闲而自动隐藏。

## [v1.1.1] - 2026-11-27

### English
- **Collapsed Notch Width & Polish**: Set the notched MacBook collapsed-width slider minimum to `100%` (`100%–150%`), removed dead padding so `100%` hugs the physical camera cutout closely (`-59pt` to `-66pt`), synced display-choice changes without per-drag IPC, and fixed GPU shimmer sweeps freezing after Space switches or panel transitions.
- **Stable Ordering & Adaptive Model Tags**: Sorted the session list stably by pinned order then main conversation creation time (`startTime` descending) so cards stop jumping on tool updates; locked the collapsed bar to the topmost active conversation in that same order; and widened model badges adaptively up to `220pt` using proportional font metrics.
- **Subagent Trees & Active Delegating State**: Auto-synthesized parent coordinator cards when Swarm workers arrive first, kept small subagent trees expanded by default, lit up parent cards green (with awake mascot and `Delegating` status) while subagents are working, and fixed a Swift exclusivity conflict crash during subagent folding.
- **Quieter Sound & Zero-Stutter Clicks**: Resolved Swarm worker parent links synchronously before sound decisions so subagents stay silent under root-only mode, surfaced the subagent notification timing picker directly in Sound Settings, quieted default session-start/boot chimes, and eliminated completion-card click stutter by keeping single-card collapse layout and moving LaunchServices activation off the main thread.
- **Reliability & Layout Fixes**: Synced silhouette paths on bounds resize, applied `notchAnimationSpeed` scaling to GPU transitions, prevented clipped bottom gaps on tall cards, added an archived-sessions toggle to the top bar, cleared stale compaction/`liveCodexOutput` states on idle, improved prompt-prefix silence filtering and unread badge coverage, and added concurrent `Claude` / `Claude-3p` watching.

### 中文
- **刘海收起态宽度与动效优化**：刘海屏 MacBook 的「收起态宽度」下限修正为真实物理刘海 `100%`（`100%–150%`），移除多余盲留白使 `100%` 紧贴刘海（缩窄 `59–66pt`），联动多屏切换且无拖动 IPC 开销；修复切桌面或展开收起后状态扫光偶发卡死的问题。
- **稳定排序与模型标签自适应**：会话列表严格按「手动置顶 → 主对话创建时间最新」稳定排序，不再随工具刷新乱跳；收起态顶栏按同一顺序优先锁定最靠前的活跃主对话；模型标签改用比例字体测宽并放宽至自适应 `220pt`，长模型名完整显示。
- **子代理树与协作中状态**：Swarm 子代理先于主对话到达时自动合成父节点折叠成树，小规模子代理默认展开可见；子代理运行期间主对话自动亮绿灯、保持工作吉祥物并在顶栏显示「协作中」；修复折叠更新时的 Swift 独占访问闪退。
- **声音防乱响与完成弹窗零卡顿**：发声决策前同步补查 Swarm 父子关系确保子代理在「仅主对话」模式下严格静音，在声音设置页直接提供子代理提醒时机选择，默认关闭会话开始与启动音效；修复完成弹窗点击收起首帧爆出全列表与主线程阻塞 LaunchServices 导致的卡顿。
- **稳定性与布局修复**：修复面板尺寸变化后遮罩路径错位，统一应用动画速度设置，修复长命令与大字号列表底部裁切，顶部栏新增归档会话切换，空闲时自动清理压缩状态与残留输出文本，完善 Prompt 前缀静默规则与未读角标覆盖，并支持 `Claude` 与 `Claude-3p` 双目录并发监听。

## [v1.1.0] - 2026-11-26

### English
- **Notch Bar & Expanded Panel**: Minimalist collapsed notch bar showing the active agent icon, live phase/status text (thinking, reading, editing, creating, running, searching, delegating, compacting), and an unread completion dot. Configurable hover delay and panel width.
- **Session Hub**: Search sessions, filter by All / Unread / Running / Pinned, pin or archive cards, configure per-project silence rules, clear idle cards, and jump directly back to the matching terminal tab, IDE window, or Claude Desktop thread.
- **Inline Approvals & Questions**: Approve or deny tool calls, batch-approve waiting prompts, toggle per-turn bypass, and answer agent questions directly from the notch panel.
- **Subagent & Task Tracking**: Nested subagent trees (including Antigravity Swarm workers) and live task checklists inside session cards, with configurable root-only alerts.
- **Appearance & Settings**: Comfortable, Compact, and Minimal card layouts, Pure Black or translucent vibrancy surfaces, custom accent colors, and live preview in Settings.
- **Broad Local Agent Support**: Supports Claude Code (CLI, Desktop, Cowork, 3P), Google Antigravity, Codex, Cursor, Windsurf, Gemini CLI, OpenCode, Qwen Code, Trae, Qoder, Cline, and other hook-enabled agents locally with no cloud relay or telemetry.
- **Performance & Packaging**: Shared 20 fps animation clock with targeted redraws, macOS Apple Silicon packaging (`FlowIsland.app` / `FlowIsland.dmg`), and Sparkle update feed configured for `can-mrjin/FlowIsland`.

### 中文
- **刘海状态条与展开面板**：收起态展示当前活跃的 Agent 图标、实时阶段状态（思考、读取、编辑、创建、执行、搜索、委派、压缩）以及未读完成绿点，支持自定义悬停延迟与面板宽度。
- **会话中心（Session Hub）**：支持关键词搜索、按全部/未读/运行中/置顶筛选、置顶或归档会话卡片、按项目配置静默规则、一键清理空闲卡片，并可点击直达对应终端标签页、IDE 窗口或 Claude 桌面端对话。
- **内联审批与提问**：无需切换当前窗口，即可在面板内批准或拒绝工具调用、批量批准等待中的请求、切换单轮放行并直接回答 Agent 提问。
- **子代理与任务追踪**：在会话卡片内展示嵌套子代理树（含 Antigravity Swarm 工作节点）与实时任务清单，支持仅主会话提醒。
- **外观与设置**：提供舒适、紧凑、极简三种卡片密度，纯黑或毛玻璃材质背景，自定义主题强调色，并支持在设置页实时预览。
- **广泛本地 Agent 支持**：本地兼容 Claude Code（CLI、Desktop、Cowork、3P）、Google Antigravity、Codex、Cursor、Windsurf、Gemini CLI、OpenCode、Qwen Code、Trae、Qoder、Cline 等基于 Hook 的工具，无云端中继与遥测。
- **性能与打包**：采用统一 20fps 动画时钟与局部重绘，面向 macOS Apple Silicon 打包（`FlowIsland.app` / `FlowIsland.dmg`），并将 Sparkle 更新源指向 `can-mrjin/FlowIsland`。

# Taro 开发指南

Taro 是 `RiviaAzusa/taro` 中的 macOS 原生 Markdown 写作与阅读应用（AppKit 外壳 + 单层 TipTap 所见即所得内核）。`main` 为受保护主干，所有改动通过短生命周期分支与 PR 合入；分支与提交约定见 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 目录与工程速查

- `md-preview.xcodeproj/`：声明 `Taro` target 与共享 scheme（Debug `dev.azusa.taro.dev`、Release `dev.azusa.taro`）。`md-preview/` 使用 `PBXFileSystemSynchronizedRootGroup`，**新增 Swift 文件自动纳入 target，无需手改 `project.pbxproj`**。
- `md-preview/`：原生 AppKit 外壳与单层 `WKWebView` 宿主：
  - `App/`：应用启动与文档入口；
  - `Document/`：窗口控制器、视图状态（`ViewStateStore.swift`）、`FileWatcher`、保存会话（`DocumentWindowController+EditSession.swift`）与并发热重载状态机（`DocumentReloadSession.swift`）；
  - `Features/Editor/`：Swift ↔ JS 桥接（`EditorBridge.swift`、`EditorViewController.swift`）；`Features/ContextMenu/` 管理右键菜单，`Features/Settings/` 包含共享偏好模型 `SettingsModel.swift`；
  - `Preferences/`：字号（`TextSizeSetting.swift`）、打开模式和自动保存等偏好；
  - `Rendering/`：相对资源协议与路径工具（`MarkdownAssetResolution.swift`）、Frontmatter 与版式设置；
  - `Theme/`：7 套内置主题与自定义色板覆盖注入。
- `editor/`：独立前端工程（Vite + TypeScript + TipTap 3），产出离线 classic IIFE 主包（由 `dist/index.html` 加载 `assets/` 中的脚本）以及与入口 HTML 同目录、按需加载的 `mermaid.js`。`scripts/embed-editor.sh` 在构建时将产物拷入 `Taro.app/Contents/Resources/EditorBundle/`（产物不入库）。关键入口包括 `src/bridge/protocol.ts`、`src/controller.ts`、`src/editor.ts`、`src/frontmatter.ts`、`src/raw-nodes.ts`、`src/mermaid/` 和 `src/styles/base.css`。
- `tests/swift-tests/`：SwiftPM 单元测试包。覆盖纯 Swift 逻辑、真实 AppKit 控件和菜单。应用源码通过相对软链引入（`Sources/MarkdownHelpers/<File>.swift -> ../../../../md-preview/...`），新增单测目标文件时按同模式建软链即可。
- `scripts/`：`build.sh`（本地构建）、`check.sh`（全量门禁）、`embed-editor.sh`（同步前端产物）、`pr-image`（上传 PR 截图至 `pr-assets`）。

## 核心架构契约

1. **单层纯画布与原生边界**：主窗口只显示一个透明 `WKWebView`，由原生控件切换 `wysiwyg` / `readonly` / `source`。已有文件优先恢复手动选择的模式，恢复默认后沿父目录向上采用最近一级显式指定的收藏夹模式，否则采用全局设置（出厂只读）。无路径新文稿默认富文本，侧栏新建文件按目录和全局设置打开，只读时改用富文本。侧栏树根独立取最外层有效收藏，当前根已在其上层时保留。WebView 内只放正文和随正文滚动的控件（如代码块、图表的操作按钮）；覆盖正文或窗口的界面（顶栏、浮窗、卡片、菜单）一律由 AppKit 实现，这样才能正确叠在原生工具栏之上，沿用系统外观、快捷键与辅助功能，并避免干扰正文的焦点和选区。PDF 导出、图表转矢量等后台渲染可临时创建不显示的 `WKWebView`，用完即释放。网页样式严格复用现有 CSS 变量及 `#mdp-theme-overrides` / `#mdp-reader-layout` 注入槽。
2. **Swift ↔ JS 桥接与版本守卫**：唯一桥接契约为 `editor/src/bridge/protocol.ts` ↔ `EditorBridge.swift`。原生调用 `window.__taroEditor`，JS 通过 `taroEditor` 回传事件，滚动位置单独走 `taroScroll`。跨边界异步写操作（保存回执、外部重载、异步面板回填）必须校验 `docVersion`；跨原生弹窗的选区操作复用 `captureSelectionBookmark` / `applyAtBookmark`，同时检查内容修订、模式和组字状态。节点操作另行校验目标与修订。
3. **双基线与并发热重载**：严格分离「已提交磁盘原文（UTF-8 字节级）」与「编辑模型基线」；禁止用固定时间窗口丢弃 `FileWatcher` 事件。窗口控制器扩展 `DocumentWindowController+Autosave.swift` 管理计时，`DocumentWindowController+EditSession.swift` 获取快照、检查 IME 组字并处理保存回执，`DocumentFileWriter.swift` 实际写盘，`DocumentReloadSession.swift` 管理自写消重与重载。
4. **纯离线打包与资源安全**：`editor/` 的主包和按需加载的 `mermaid.js` 均须为可由 `WKWebView` 直接从 `file://` 加载的离线 classic IIFE。禁止引入在线 CDN 或依赖 `file://` CORS 的 ES module。本地相对资源统一经 `md-asset://` 与 `setAssetBaseUrl` 解析，序列化不得篡改 Markdown 原始相对路径。
5. **文件类型与外部交接**：`MarkdownFileTypes` 从根目录 `Info.plist` 的 Markdown 文稿类型和 UTI 声明读取扩展名（`.md`、`.markdown`、`.mdown`、`.mkd`、`.mkdn`、`.mdwn`、`.mdtxt`、`.mdtext`、`.mdx`）。打开面板另接受 `.txt`。`DocumentWindowController+Handoff.swift` 在交给外部编辑器或传递文件路径前静默保存改动并复核快照，无标题文稿先落盘。组字中或保存失败时中止交接。内嵌正文使用编辑器确认的实时快照。

## 构建、测试与隔离

使用 macOS 15+ 及匹配本工程 Swift 设置的 Xcode，在仓库根目录执行：

```bash
npm --prefix editor ci
./scripts/build.sh
./scripts/check.sh
npm --prefix editor run test:e2e   # 改动 editor/ 时必跑
```

- `build.sh` 产出无签名本地应用 `build/DerivedData/Build/Products/Debug/Taro.app`。
- `check.sh` 运行 PR 图片校验单测（需 `uv`）、前端 typecheck / Vitest / 生产构建、Swift 全量单元测试以及无签名 Debug 构建，提交 PR 前必跑全绿。
- 并行任务或子智能体使用独立 `git worktree`：在各自 worktree 内执行 `npm --prefix editor ci` 与构建（产物落当前 `build/`），禁止软链其他 worktree 的 `node_modules`，临时产物留在 Git 之外。

## UI 验收与截图

按改动所在层选择验证命令与证据，见 [verification](.agents/skills/verification/SKILL.md)。

- **前端排版与输入**：编辑器改动跑 `npm --prefix editor run test:e2e`（默认使用 WebKit，必要时可用 `TARO_EDITOR_BROWSER=chrome` 切回 Chrome）。WebKit 优先复用 `~/Library/Caches/ms-playwright/` 中匹配的缓存，缺少时在 `editor/` 运行 `npx playwright install webkit`。明暗截图默认输出至 `build/editor-snapshots/`。
- **原生窗口、菜单、工具栏**：用真实 AppKit 类的离屏单测断言几何、材质属性和状态，需检查运行实例时附 AX 菜单树。整窗成品外观按 [.agents/skills/headless-ui-test/](.agents/skills/headless-ui-test/SKILL.md) 探测权限和显示器后再截图。
- **上传与红线**：用 `./scripts/pr-image [-l 说明] <截图.png> [...]` 上传至 `pr-assets` 分支并填入 PR 模板（需已登录 `gh` 与 `uv`）。禁止将验收截图或设计参考图提交进代码分支。

## 底线约束

1. **纯 Markdown 磁盘真相**：唯一正文存储为纯文本 Markdown 文件。以 CommonMark/GFM 为基础，保留 YAML/TOML 前言、Mermaid、数学源码和图片尺寸约定（如 `![alt|221](image.png)`）。图片尺寸在其他阅读器中可能显示不同。
2. **三条数据保真底线**：零编辑字节一致；局部编辑保留未改动内容与特殊语法；外部编辑器或 Agent 并发修改时保全双方数据。
3. **原生克制与零遥测**：核心阅读写作无需联网，无遥测上报。文稿中的远程图片会请求源站，分享与外部应用交接由用户主动触发。新增外部依赖需说明必要性与维护代价。

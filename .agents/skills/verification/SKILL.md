---
name: verification
description: Choose and run Taro verification for TypeScript and TipTap, Swift and AppKit, and the WKWebView bridge. Produce offscreen editor snapshots, input traces, and native menu assertions.
---

# Taro 验证

Taro 的正文由 TipTap 在 WKWebView 中绘制，菜单、工具栏和窗口材质由 AppKit 管理。验证先看改动发生在哪一层，再决定需要测试断言、桥接事件、AX（辅助功能）树还是截图。以下离屏路径在 macOS 图形登录会话中可用于亮屏和熄屏场景。

在同一编辑器 bundle 和视口下，Playwright WebKit 与系统 WKWebView 的正文排版一致，滚动条占位会带来固定的横向偏移。Chromium 在同一场景出现了累积的纵向偏移。排版、选区、光标和浏览器侧的组字行为用 WebKit 判定。涉及原生输入或消息传递时，再用系统 WKWebView 验证。

系统 WKWebView 的 `takeSnapshot` 可以直接取得正文像素。无窗口时也能输出 2× 图，截图由 WebKit 渲染，无需屏幕录制权限。原生按键和组字则需要一条 AppKit 响应链，可以在从未展示的 `NSWindow` 上向 WKWebView 送入事件。AppKit 控件与 Liquid Glass 的完整像素依赖窗口合成，离屏位图路径实测拿不到。原生状态与布局用真实类的离屏单测和 AX 树断言。

## 按改动选择验证

| 改动 | 日常验证 | PR 证据 |
| --- | --- | --- |
| Markdown 往返、Frontmatter、TipTap 命令与撤销 | `npm --prefix editor test`，需要浏览器交互时补相关 e2e | Markdown、序列化结果或命令状态断言 |
| CSS、表格、选区、光标或浏览器侧组字 | `TARO_EDITOR_BROWSER=webkit npm --prefix editor run test:e2e` | 同引擎前后截图、元素几何或选区断言 |
| Swift 逻辑或 AppKit 控件 | `swift test --package-path tests/swift-tests --filter '<Class>'` | 策略结果，或真实控件的 `frame`、`isHidden`、`tintColor`、辅助功能值 |
| 菜单顺序、快捷键、勾选或可用状态 | 直接测试菜单校验逻辑，用 `keyroute` 验证编辑器聚焦时的快捷键，有运行实例时用 `axmenu` | 路由 JSON 矩阵、AX 树差异和全菜单快捷键扫描 |
| Swift 与 WKWebView 的桥接协议、原生键盘、中文提交 | 定向跑 Swift 桥接单测，以 `bridge-probe` 加载真实 bundle | 带 `docVersion` 的事件序列和最终 Markdown |
| 含标题栏、工具栏与玻璃材质的整窗成品外观 | 按 [headless-ui-test](../headless-ui-test/SKILL.md) 探测权限、锁屏状态和虚拟显示器，再采集整窗截图 | 同场景的完整窗口图 |

改动 `editor/` 时跑 e2e，开 PR 前跑 `./scripts/check.sh`。Playwright 默认用 WebKit，复用 `~/Library/Caches/ms-playwright/` 中与锁定版本匹配的 WebKit（审计本机为 `webkit-2388`）。缺少对应版本时在 `editor/` 执行 `npx playwright install webkit`。用 `TARO_EDITOR_BROWSER=chrome` 切到本机 Chrome。

## 工具用法

从仓库根目录运行。先用 `npm --prefix editor run build` 刷新 `editor/dist`。工具首次运行时编译 Swift 源码，按源码 SHA256 复用 `${TMPDIR:-/tmp}/taro-verify-bin/` 中的二进制。每个命令提供 `--help`。

```bash
verify=.agents/skills/verification/scripts
"$verify/render" editor/dist samples/full.md /tmp/taro-full.png readonly dark 1000 1200
"$verify/bridge-probe" editor/dist --markdown samples/full.md \
  --key 6 z --ime zhong 中 --eval 'window.__taroEditor.getState().isComposing'
"$verify/keyroute" editor/dist
"$verify/axmenu" --pid "$TARO_PID"
"$verify/axmenu" --pid "$TARO_PID" --check-shortcuts
```

`render` 的尺寸参数以点为单位。无窗口截图直接等待字体就绪并运行主循环，不依赖 `requestAnimationFrame`。`bridge-probe` 按命令行顺序执行动作，可用 `--script` 运行返回结果的 JS 函数体，用 `--snapshot` 导出正文 PNG。检查 JSON 的 `events`、`state` 与 `markdown`，例如组字开始与结束的 `compositionChanged` 和包含已提交文字的 `contentChanged`。探针直接加载 bundle，Swift 宿主的协议处理仍由桥接单测验证。

`keyroute` 在未锁屏的 macOS 图形登录会话中短暂激活一个离屏窗口，用 `NSEvent` 和 `NSApp.sendEvent` 向聚焦的 WKWebView 投递按键。每条按键记录包含窗口状态、菜单动作、DOM 按键与最终 Markdown。矩阵覆盖默认格式键、保存、撤销与重做，以及粗体的改键、解绑和模式限制。格式命令断言 Markdown 效果，链接、保存与正文命令断言菜单分发；菜单接管的按键也断言网页未收到 `keydown`。任一断言失败时退出码为非零。切换编辑模式可用原生菜单里的「富文本」「阅读模式」「Markdown 源码」，也可在「快捷键」设置中为模式命令绑定按键。

`axmenu` 默认读取运行中的 Taro，多实例时用 `--pid` 指定进程。授权辅助功能后可从后台读树，无需展开菜单。查重按键与修饰符归组，有冲突时列出菜单路径并以非零状态退出。

## 证据与边界

前后对照记录两侧 commit、场景、引擎、模式、主题和视口。截图前先断言目标状态已到达。通过 `./scripts/pr-image --check-only before.png after.png` 检查整批图，确认后用原有上传命令取得 PR 图片链接。空白检测以有效颜色数不超过 2 为阈值，用于拦截明显空帧。确需验收空白态时，`render`、`bridge-probe` 和 `pr-image` 均可加 `--allow-blank`。同批 SHA256 相同时，`pr-image` 会告警。若预期画面有变化，遇到告警应复查场景和产物路径。验收截图放在 Git 之外。

离屏 AppKit 和 WKWebView 探针依赖 macOS 图形登录会话。组字探针覆盖标记文本与提交语义，系统输入法候选窗需在实际输入上下文中观察。菜单弹出、popover、sheet 与拖拽依赖活动窗口，离屏可直接调用相应 action 并断言状态。整窗截图依赖屏幕录制、辅助功能、未锁屏的会话和可用的虚拟显示器。探测失败时记录原因与复测条件，原生状态继续用真实类和 AX 断言。

# Taro Editor 内核

独立的 TipTap 3 Markdown 编辑内核，供 macOS 宿主通过 `WKWebView` 加载 `dist/index.html`。目录不依赖 Xcode 工程，宿主只需要通过 `window.__taroEditor` 桥接和 `window.webkit.messageHandlers.taroEditor.postMessage` 事件通信。

## 命令

```bash
npm install
npm run typecheck   # tsc --noEmit
npm test            # Vitest
npm run build       # 输出 ./dist，使用相对资源路径
npm run test:e2e    # 先 build，再用 WebKit 跑 Playwright
npm run dev         # 本地预览
```

Playwright 默认使用 WebKit，优先复用 `~/Library/Caches/ms-playwright/` 中匹配的缓存，缺少时在 `editor/` 运行 `npx playwright install webkit`。设置 `TARO_EDITOR_BROWSER=chrome` 可改用本机 Chrome。测试服务是 Vite preview，绑定 `127.0.0.1` 随机空闲端口，`globalSetup` 返回的 teardown 会关闭它。截图默认写入 `../build/editor-snapshots/`，可用 `TARO_EDITOR_SNAPSHOT_DIR` 覆盖。

## 纯文档画布与离线加载

WebView 内只有 Frontmatter 属性面板、TipTap 文档和源码 textarea，不包含 Web 顶栏、模式按钮、主题按钮、查找栏或状态浮窗；这些控件由 AppKit 宿主负责。宿主嵌入态的 `html` / `body` 背景透明，只有无 WebKit handler 的独立预览使用 `#ffffff` / `#1c1c1c` 底色。

样式使用 Markdown Preview 的 `:root`、`data-mdp-color-scheme` 和系统暗色媒体查询三桶变量。Swift 可向 `#mdp-theme-overrides` 与 `#mdp-reader-layout` 注入覆盖样式；运行时会把这两个槽放在基础 CSS 之后。

主编辑器使用 classic IIFE，打开含 Mermaid 围栏的文档时按需加载同目录的 `mermaid.js`。两份脚本均可从 `file://` 离线加载，E2E 覆盖此路径。

流程图布局与 SVG 后处理移植自 [mermaid-beautified](https://github.com/RiviaAzusa/mermaid-beautified)，随构建产物分发 [MIT 许可](public/mermaid-LICENSE.txt)。布局适配依赖 Mermaid 和 ELK 的内部绘图结构，升级锁定版本时需验证判断框、标签与箭头。

## 数据保真

- 磁盘原文 `rawDiskMarkdown` 与模型 clean 基线分开保存。
- `dirty === false` 时 `getMarkdown()` 直接返回磁盘原文，包括 BOM、行尾、末尾换行。
- 用户编辑后按原文档 `CRLF/LF` 和末尾换行规范化输出；Undo 回到初始模型会回到 clean。source 模式以最终序列化结果与磁盘原文比较 dirty。
- 普通软换行序列化为 `\n`，真正的硬换行保留原始 `  \n` 或 `\\\n`，不会累积尾随空格。
- Frontmatter 的 `---` / `+++`、注释、分隔换行及其与正文之间的空白切片原样保留，另向 Inspector 提供只读解析结果。纯 Frontmatter 文档新增正文时会自动补充分隔换行。
- Mermaid、math/TeX、原始 HTML、脚注引用与定义使用原子保源节点；普通代码块继续用 Lowlight 高亮。
- 图片节点保存原始相对 `src` / `alt` / `title`。渲染解析交给 `<base href="...">`；含空格或括号的路径序列化时安全使用 `<...>`，不会改写成普通文本。
- `getState().canRoundtripSafely` 在未闭合 Frontmatter、未闭合块级数学或注释，以及重复解析不稳定时为 `false`。

## 宿主桥接

强类型契约在 `src/bridge/protocol.ts`：

- `loadDocument({ markdown, baseUrl?, mode?, docVersion })`
- `applyExternalReload({ markdown, baseUrl?, docVersion, expectedDocVersion, force? })`：IME、版本不匹配或 dirty 时拒绝；确认覆盖后传 `force: true`。
- `getMarkdown()` / `getState()`
- `setMode('wysiwyg' | 'readonly' | 'source')`
- `setTheme('light' | 'dark')` / `setZoom(factor)`
- `getOutline()` / `scrollToHeading(index)`
- `find(query, options?)` / `findNext()` / `findPrev()` / `clearFind()`
- `execCommand(command, payload?)`
- `captureSelectionBookmark()` / `applyAtBookmark(bookmark, action)`

原生事件走 `taroEditor` handler，事件名为 `ready`、`dirtyChanged`、`selectionChanged`、`outlineChanged`、`modeChanged`、`linkClicked`、`contentError`。成功载入或强覆重载从 dirty 回到 clean 时发送 `dirtyChanged(false)`。无法安全进入模型的内容保留在 source 模式并发送 `contentError`。浏览器预览没有 WebKit handler 时安全降级。

## 主要源码

| 文件 | 作用 |
| --- | --- |
| `src/frontmatter.ts` | 文档信封：BOM、Frontmatter、行尾和末尾换行 |
| `src/editor.ts` | TipTap 扩展与往返稳定性校验 |
| `src/raw-nodes.ts` | TeX、Mermaid、HTML、脚注和图片保源节点 |
| `src/mermaid/` | Mermaid 按需加载、图表渲染、主题和源码编辑 |
| `src/controller.ts` | 三态、双基线、大纲、查找和完整桥接实现 |
| `src/find.ts` | ProseMirror Decoration 查找高亮 |
| `src/bridge/protocol.ts` | Swift ↔ JS 类型契约 |

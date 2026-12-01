# Taro Editor 内核

独立的 TipTap 3 Markdown 编辑内核，供 macOS 宿主通过 `WKWebView` 加载 `dist/index.html`。目录不依赖 Xcode 工程，宿主只需要通过 `window.__taroEditor` 桥接和 `window.webkit.messageHandlers.taroEditor.postMessage` 事件通信。

## 命令

```bash
npm install
npm run typecheck   # tsc --noEmit
npm test            # Vitest
npm run build       # 输出 ./dist，使用相对资源路径
npm run test:e2e    # 先 build，再用本机 Chrome 跑 Playwright
npm run dev         # 本地预览
```

Playwright 使用 `channel: 'chrome'`，不下载浏览器。测试服务是 Vite preview，绑定 `127.0.0.1` 随机空闲端口，`globalSetup` 返回的 teardown 会关闭它。截图默认写入 `../build/editor-snapshots/`，可用 `TARO_EDITOR_SNAPSHOT_DIR` 覆盖。

## 数据保真

- 磁盘原文 `rawDiskMarkdown` 与模型 clean 基线分开保存。
- `dirty === false` 时 `getMarkdown()` 直接返回磁盘原文，包括 BOM、行尾、末尾换行。
- 用户编辑后按原文档 `CRLF/LF` 和末尾换行规范化输出；Undo 回到初始模型会回到 clean。
- Frontmatter 的 `---` / `+++`、注释、分隔换行作为原始切片保留，另向 Inspector 提供只读解析结果。
- Mermaid、math/TeX、原始 HTML、脚注引用与定义使用原子保源节点；普通代码块继续用 Lowlight 高亮。
- 图片节点保存原始相对 `src` / `alt` / `title`。渲染解析交给 `<base href="...">`，序列化不会改写相对路径。
- `getState().canRoundtripSafely` 在未闭合 Frontmatter、未闭合块级数学或注释，以及重复解析不稳定时为 `false`。

## 宿主桥接

强类型契约在 `src/bridge/protocol.ts`：

- `loadDocument({ markdown, baseUrl?, mode?, docVersion })`
- `applyExternalReload({ markdown, baseUrl?, docVersion, expectedDocVersion })`
- `getMarkdown()` / `getState()`
- `setMode('wysiwyg' | 'readonly' | 'source')`
- `setTheme('light' | 'dark')` / `setZoom(factor)`
- `getOutline()` / `scrollToHeading(index)`
- `find(query, options?)` / `findNext()` / `findPrev()` / `clearFind()`
- `execCommand(command, payload?)`
- `captureSelectionBookmark()` / `applyAtBookmark(bookmark, action)`

原生事件走 `taroEditor` handler，事件名为 `ready`、`dirtyChanged`、`selectionChanged`、`outlineChanged`、`modeChanged`、`linkClicked`。浏览器预览没有 WebKit handler 时安全降级。

## 主要源码

| 文件 | 作用 |
| --- | --- |
| `src/frontmatter.ts` | 文档信封：BOM、Frontmatter、行尾和末尾换行 |
| `src/editor.ts` | TipTap 扩展与往返稳定性校验 |
| `src/raw-nodes.ts` | TeX、Mermaid、HTML、脚注和图片保源节点 |
| `src/controller.ts` | 三态、双基线、大纲、查找和完整桥接实现 |
| `src/find.ts` | ProseMirror Decoration 查找高亮 |
| `src/bridge/protocol.ts` | Swift ↔ JS 类型契约 |

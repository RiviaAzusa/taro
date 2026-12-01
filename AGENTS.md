# Taro 开发指南

Taro 是 `RiviaAzusa/taro` 中的 macOS Markdown 阅读和编辑应用。`main` 是受保护主干，开发使用短生命周期任务分支，由人评审并合并 PR。分支、提交和 PR 约定见 [贡献指南](CONTRIBUTING.md)。

## 工程目录

- `md-preview.xcodeproj/` 声明 `Taro` target 和共享 scheme。Debug 应用标识为 `dev.azusa.taro.dev`，Release 为 `dev.azusa.taro`。
- `md-preview/` 存放 AppKit 应用、SwiftUI 设置和 WKWebView 阅读器与编辑器。`App/` 负责启动和文档入口，`Document/` 负责窗口与文件读写，`Rendering/` 负责 Markdown 渲染，`Features/` 按功能组织。`Vendor/` 存放随应用打包的前端依赖。
- `scripts/editor-bundle/` 构建当前编辑器使用的前端资源。独立的 `editor/` 工程接入后，由根目录脚本调用它的 npm 命令。
- `tests/swift-tests/` 是 SwiftPM 测试包，`tests/fixtures/` 和 `samples/` 提供测试和验收文档。
- `scripts/` 存放构建、检查和截图上传脚本。`Version.xcconfig` 管理版本号和构建号。

## 构建与门禁

使用 macOS 15 或更高版本及支持本工程 Swift 设置的 Xcode。在仓库根目录执行：

```bash
./scripts/build.sh
./scripts/check.sh
```

`build.sh` 生成本地无签名应用 `build/DerivedData/Build/Products/Debug/Taro.app`。`check.sh` 依次执行前端类型检查、测试和生产构建（存在 `editor/package.json` 时）、Swift 测试以及无签名 Debug 构建。门禁逐项排除 10 个已在基线上复现的旧编辑器表格焦点用例。Issue #4 替换编辑器时同步删除这些过滤项。提交 PR 前运行完整门禁。

## Worktree 隔离

并行任务和子智能体使用各自的 `git worktree`。在任务 worktree 中构建和验证，构建输出归该 worktree 的 `build/`。存在 `editor/package.json` 时，在当前 worktree 执行 `npm --prefix editor ci`，禁止软链接其他 worktree 的 `node_modules`。构建产物和临时文件留在 Git 之外。

## UI 验收与截图

- 交互或排版改动在同一个场景下分别验证基线和候选版本，记录两侧提交 SHA 与预期。编辑器提供 Playwright 用例时，用真实浏览器跑用例并留图。涉及窗口、菜单、工具栏或 WKWebView 宿主时，另启动 macOS 应用验收并截图。优先在独立显示器或虚拟显示器上验证。
- 截图保存在本地 `build/` 或临时目录。使用 `./scripts/pr-image [-l 说明] <截图.png> [更多截图.png ...]` 上传至 `pr-assets` 分支，并把脚本输出的 URL 填入 PR 模板。上传需要登录 `gh` 并安装 `uv`。
- 禁止将验收截图提交到功能分支或 `main`，禁止将设计参考图提交到仓库。PR 使用脚本返回的链接。

## 项目红线

1. Markdown 是正文的唯一磁盘真相。正文使用 CommonMark/GFM `.md` 文件，禁止使用私有格式或数据库作为正文主存储。
2. 编辑必须满足三条数据保真底线。零编辑往返保持字节一致，局部编辑保留未改动内容与特殊语法，外部编辑器或 Agent 并发修改时保全双方数据。
3. 保持原生克制。应用沿用 AppKit 和系统控件，禁止引入 Electron、遥测和重型第三方框架。新增依赖前在 Issue 中说明需求和代价。

# 贡献指南

本项目遵循受保护主干、短生命周期分支与 Draft PR 工作流。

## 分支模型

- `main` 是唯一受保护主干，禁止直接向 `main` 推送。
- 所有改动从最新 `origin/main` 切出短生命周期分支，人工与 Agent 保持一致：
  - 关联 GitHub Issue：`feat/issue-{id}` 或 `fix/issue-{id}`
  - 无关联 Issue 的小改动：`feat/{slug}` 或 `fix/{slug}`
- 并行多任务或子智能体开发时，使用独立 `git worktree` 隔离环境。
- 任务分支通过 Pull Request 合入 `main`，由人评审后合并并删除远端源分支。
- 已发布版本需要紧急修复时，优先合入 `main`，再按需 `cherry-pick` 到从对应 Tag 切出的 `release/*` 分支并打补丁 Tag。

## Issue 判定

小范围微调可直接切分支提 PR；满足以下任一条件时先建 GitHub Issue 对齐方案，并在 Issue 评论中记录确认后的实现方案再动工：

- 明确要求先开 Issue；
- 涉及核心模块架构、Swift 与 JavaScript 的协议契约、持久化或索引结构变更；
- 改动跨越多个模块，例如同时修改文档读写、窗口和编辑器；
- 需求细节或边界行为尚不明确。

## 推送与权限

- 允许推送非受保护的任务短分支，并创建 **Draft PR**。
- 关联 Issue 时在 PR 描述中写 `Closes #<编号>`，并在对应 Issue 评论附上 PR 链接与验证摘要。
- 禁止直接推送 `main`；Agent 不得自行合并 PR。

## 提交信息

使用 `<type>(<scope>): <中文简述>` 格式。

- `feat(editor): 实现嵌套列表代码块往返保真序列化`
- `fix(core): 修复外部原子替换文件时未触发热重载`

每个提交聚焦一件事，不夹带无关改动。

## 验证与评审

提交 PR 前按 [AGENTS.md](./AGENTS.md) 运行本地门禁命令 `./scripts/check.sh`，并在 PR 中如实记录改动范围、测试结果与实测证据（UI/排版改动附改前/改后截图），模板见 [.github/pull_request_template.md](./.github/pull_request_template.md)。

产品截图统一使用本地 `build/screenshots/Island Survey/` 示例目录，保留完整文件树。阅读和源码模式分别使用浅色和深色外观。截图前确认没有个人置顶标签或路径。

## 发版流程

1. 更新 `Version.xcconfig` 中的版本号和构建号，评审后合入 `main`。
2. 在 `main` 为发布提交创建语义化版本 Tag（如 `v0.1.0`），并在 GitHub Releases 发布面向用户的更新说明。

逐项核对[发布检查表](docs/releasing.md)，包括签名、公证、安装验证和发布后回验。

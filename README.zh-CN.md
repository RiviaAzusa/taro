<img src="md-preview/AppIcon.icon/Assets/AppIcon.png" alt="" width="88">

# Taro

[English](README.md) · 简体中文

**适用于 macOS 15 及以上版本的 Markdown 阅读器与编辑器。** 打开一份文稿或整个文件夹，在阅读、富文本编辑和 Markdown 源码之间切换。文件保存在原来的位置，可以继续用 Git 管理，也能交给其他编辑器或编程助手处理。

[使用指南（英文）](docs/user-guide.md) · [发布版本](https://github.com/RiviaAzusa/taro/releases) · [反馈问题](https://github.com/RiviaAzusa/taro/issues)

![文件树与阅读模式下的海岛手记，含 Mermaid 路线图、表格和任务列表](https://github.com/RiviaAzusa/taro/blob/pr-assets/assets/2026-12/657322bd-zh.png?raw=true)

## 从阅读到写作

- **打开即读。** 已有文件默认以阅读模式打开。通过大纲跳转到章节，调整正文宽度或切换主题。收藏的文件夹可以单独设置打开模式。Taro 会记住你为每篇文档手动选择的模式。选择「编辑模式 → 恢复默认模式」即可重新跟随文件夹或全局设置。
- **随时编辑。** 在富文本模式下编辑标题、列表和表格，或切到源码模式精确调整 Markdown。按 **⌘N** 新建富文本文稿。
- **浏览项目。** 按 **⇧⌘O**，输入文件名或相对路径查找文稿。点击相对链接即可在文稿之间跳转，正文也能显示本地图片。
- **预览文件。** 单击边栏中的图片、PDF 等文件，在原窗口快速查看。按 **Esc** 返回正在写的文稿。
- **查看图表。** Taro 在本地渲染 Mermaid 图表。可以在富文本模式下编辑图表，也可以复制为 PNG。
- **与其他工具协作。** 用其他编辑器打开当前文稿，或交给支持的 AI 应用处理。传递文件或文件路径之前，Taro 会先保存改动。

![深色模式下的文件树与海岛手记的 Markdown 源码](https://github.com/RiviaAzusa/taro/blob/pr-assets/assets/2026-12/fef4a06f-zh-source.png?raw=true)

## 在访达中快速查看

选中 Markdown 文件，按**空格键**预览，用方向键切换文件，再按空格键关闭。点右下角的按钮可复制 Markdown 原文。预览支持本地图片和离线 Mermaid 图表，不加载远程图片。

如果看到其他应用的预览，前往 **Taro → 设置 → 通用 → 快速查看**，点按“管理快速查看扩展…”，启用 Taro Quick Look，并停用冲突的 Markdown 预览扩展。默认打开应用可以保持不变。

## 文件与隐私

Taro 将文稿保存为纯文本 Markdown，粘贴的图片存放在文稿旁的 `assets/` 文件夹中。默认停止输入两秒后自动保存。你可以在「设置 → 通用」中调整，也可以随时按 **⌘S** 保存。

阅读和编辑可以离线使用，应用不收集遥测数据。文稿中的远程图片会从源站加载。分享内容和交给外部应用处理均由你主动发起。

## 安装 Taro

从 [GitHub Releases](https://github.com/RiviaAzusa/taro/releases) 下载以 `universal-adhoc.dmg` 结尾的磁盘映像，打开后将 **Taro.app** 拖入「应用程序」。也可以下载 ZIP 并解压安装。支持 Apple 芯片和 Intel Mac。如果「Taro」菜单中没有「检查更新…」，请退出并手动替换应用一次。带更新功能的发行版默认每天向 GitHub 检查更新，后台下载签名包并在退出时安装。可在「设置 → 通用 → 软件更新」中关闭。

此版本使用临时签名，未经 Apple 公证。macOS 可能会拦截首次启动。请先确认下载来源可信，再参阅 [Apple 的打开说明](https://support.apple.com/zh-cn/102445)。

### 从源码构建

安装 Xcode、Node.js 和 npm 后，在仓库根目录执行以下命令。首次构建需要联网下载依赖。

```sh
npm --prefix editor ci
./scripts/build.sh
open -a build/DerivedData/Build/Products/Debug/Taro.app samples/rendering-layout.md
```

这会启动未签名的 Debug 版本。可以用[排版示例](samples/rendering-layout.md)体验模式切换，或打开 [Mermaid 示例](samples/mermaid-heavy.md)查看图表。

安装依赖后，运行 `./scripts/release.sh` 可构建兼容 Apple 芯片和 Intel 的 Release 版本。DMG、ZIP 和 SHA-256 校验文件位于 `build/releases/`。

## 参与开发

在[贡献指南](CONTRIBUTING.md)中了解评审流程，在[开发指南](AGENTS.md)中了解架构与验证方法。提交 PR 前请安装 `uv` 并运行 `./scripts/check.sh`。改动编辑器时还需运行 `npm --prefix editor run test:e2e`。

## 项目来源与许可

Taro 源自 Pluk 的 [Markdown Preview](https://github.com/pluk-inc/markdown-preview)，现独立维护，采用 [MIT 许可证](LICENSE)。

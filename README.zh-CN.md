<img src="md-preview/AppIcon.icon/Assets/AppIcon.png" alt="" width="88">

# Taro

[English](README.md) · 简体中文

**在 Mac 上阅读和编辑 Markdown。** 在访达里按空格预览，打开后就能读，想改两笔时直接在排好的页面上写。Taro 免费开源，支持 macOS 15 及以上版本。

[官网](https://tarotaro.cv/?lang=zh) · [下载](https://github.com/RiviaAzusa/taro/releases) · [使用指南（英文）](docs/user-guide.md) · [反馈问题](https://github.com/RiviaAzusa/taro/issues)

![纸张主题下的海岛手记，包含文件树、路线图和观察记录](website/public/shots/paper.webp)

## 从阅读到写作

- **按自己的习惯读。** 已有文稿默认打开为阅读模式。用大纲跳转章节，调整字号、行宽和主题。可以为收藏夹设置打开模式，Taro 也会记住单篇文稿的选择。
- **所见即所得。** 直接在表格里填写内容，拖动图片一角就能调整大小。按 **⌘N** 新建富文本文稿。
- **画好图，发出去。** Taro 在本地渲染 Mermaid 流程图。可以把图复制为 PNG，也可以将整篇文稿导出为带目录的 PDF。[查看海岛手记 PDF](https://tarotaro.cv/island.pdf)

<img src="website/public/shots/edit.webp" width="582" alt="沿途观察表格下方，选中的海岛地图四角显示缩放手柄">

## 在文件夹里工作

- 按 **⌘P** 用文件名或相对路径查找文稿，沿着文内链接跳转。单击边栏中的图片或 PDF 即可预览，按 **Esc** 返回正文。
- 文件保存在原来的位置，可以用 Git 管理。用其他编辑器打开文稿或把文件路径交给 AI 应用前，Taro 会先保存改动。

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

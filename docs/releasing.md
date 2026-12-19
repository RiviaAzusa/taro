# Taro 发布检查表

适用于通过 GitHub Releases 分发 macOS 应用。首次发布先完成仓库和签名准备，之后每版从候选版本开始。

## 首次发布

- [ ] 确认仓库归属和历史记录保留方案，再配置 main 的 PR 合并规则、Issues 和发布权限。
- [ ] 更新 GitHub About、网站和 Topics。核对 README、应用图标、社交预览图和截图，确认素材可分发。
- [ ] 确认 Release 标识符为 `dev.azusa.taro`，确定使用临时签名试用包或 Developer ID 公证包。
- [ ] 复核沙盒权限，特别是全盘只读临时例外的用途和范围。核对实际随包分发的代码、字体、图标及其授权，将 [MIT 许可](../LICENSE) 和相应第三方声明随包提供。

## 每个候选版本

- [ ] 按[贡献指南](../CONTRIBUTING.md)走 PR。更新 [Version.xcconfig](../Version.xcconfig)，版本号与 Tag 对应，每次对外分发递增构建号。
- [ ] 从干净检出执行 `npm --prefix editor ci` 和 `./scripts/check.sh`。涉及编辑器时运行 `npm --prefix editor run test:e2e`。记录提交、Xcode 和 Node.js 版本。
- [ ] 在通过检查的 main 提交上按以下一种方式打包，核对成品版本、支持架构、签名权限和离线编辑器资源。
  - **临时签名试用包**。执行 `./scripts/release.sh --updates`，从 `build/releases/v<版本>-<构建号>/` 取出 Universal DMG、ZIP、对应的 SHA-256 文件及签名的 `appcast.xml`。脚本验证 arm64、x86_64、应用标识、编辑器资源、签名和 DMG、ZIP 完整性。发布说明须注明未使用 Developer ID 签名、未经 Apple 公证，以及 [macOS 首次打开时可能拦截](https://support.apple.com/zh-cn/102445)。
  - **Developer ID 公证包**。用 Xcode 归档 Release 配置，按 [Apple 分发指南](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)完成 Developer ID 签名、公证和票据装订。若分发 ZIP，装订应用后重新打包。
- [ ] 从浏览器下载候选包，在干净环境验证首次启动、最低支持系统和声明支持的架构。后续版本另测覆盖安装、偏好和收藏夹保留。
- [ ] 用副本验证中文输入、三种模式切换、原文未改时字节一致、局部编辑、外部并发修改、相对图片和离线 Mermaid。确认保存失败时不会交接旧文件。
- [ ] 对最终下载包执行 `shasum -a 256 <文件名>`，记录散列值。

## 发布和回验

- [ ] 从已验证的提交打 Tag，在 GitHub Release 草稿中附上安装包、SHA-256、系统与架构要求、安装及更新方法、主要变化、已知限制和贡献者。
- [ ] 发布后从 Releases 下载并核对散列值，复测启动，确认 README 的下载入口指向可用版本。
- [ ] 若出现文稿损坏或无法启动等严重问题，及时标记受影响版本、说明临时处理办法，并以新版本号发布修复。

## Sparkle 自动更新

稳定版使用 `v<MARKETING_VERSION>` 标签，按 `CURRENT_PROJECT_VERSION` 比较新旧。首次接入前的用户需要手动升级一次。Debug 不启动更新器。

1. 发布机登录钥匙串中应有账户为 `dev.azusa.taro` 的 Sparkle Ed25519 私钥。首次发行前把密钥备份到加密离线介质。用 `build/ReleaseData/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys --account dev.azusa.taro -x <备份路径>` 导出，换机用 `-f <备份路径>` 恢复。用 `-p` 核对公钥与 Info.plist 一致。私钥丢失可能导致用户必须手动重新安装。
2. 普通本地构建用 `./scripts/release.sh`，无需私钥。正式打包加 `--updates`，脚本只扫描本次 ZIP，签署并验证 ZIP 和清单。临时签名没有 Team ID，打包脚本仅为此类主应用添加动态库验证例外。迁移到 Developer ID 时统一签署内嵌组件并保留更新公钥。
3. 打包后运行 `./scripts/test-software-update.sh`。测试使用临时密钥、本机回环地址和独立沙盒，验证后台下载及退出安装。另用两版真实候选包检查取消退出、保存失败、目录授权和 Quick Look。
4. 将同一次成功打包的五个文件原样上传至同一 GitHub Release 草稿，核对标签后发布为 Latest。预发布版本不设为 Latest。核验 `https://github.com/RiviaAzusa/taro/releases/latest/download/appcast.xml` 和清单中的固定版本 ZIP 地址。签名后修改清单、改名或重新压缩均需重新生成并验证。

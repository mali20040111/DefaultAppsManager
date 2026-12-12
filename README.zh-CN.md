<p align="center">
  <img src="Resources/AppIcon.png" width="112" height="112" alt="DefaultAppsManager 图标" />
</p>

<h1 align="center">DefaultAppsManager（默认应用管理）</h1>

<p align="center">
  原生 SwiftUI 编写的 macOS 默认应用管理工具 —— 清晰、安全地管理文件后缀、系统 UTI、URL 链接协议、单文件覆盖、批量切换与备份恢复。
</p>

<p align="center">
  <a href="README.md">English</a> | <strong>简体中文</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14.0%2B-007AFF?style=flat-square&logo=apple&logoColor=white" alt="macOS 14+" />
  <img src="https://img.shields.io/badge/SwiftUI-Native-F05138?style=flat-square&logo=swift&logoColor=white" alt="SwiftUI 原生" />
  <img src="https://img.shields.io/badge/License-MIT-2EA043?style=flat-square" alt="MIT 协议" />
</p>

---

## 为什么做这款软件？

macOS 缺少类似 Windows 11「设置 → 默认应用」的集中管理界面。平时想改默认打开软件，往往要去找样本文件按 `⌘I`（显示简介）、排查隐藏的**单文件 `OpenWith` 覆盖属性**，而且经常疑惑为什么改了 `.jpg` 连 `.jpeg` 也跟着变了（共享 UTI）。

**DefaultAppsManager** 把 macOS LaunchServices 的全部关联能力封装成一个克制、直观、原生的桌面工具。

## 界面预览

| 概览与常用默认应用 | 文件列表与原生 UTI 检查器 |
| :---: | :---: |
| ![概览页](docs/images/overview.png) | ![文件列表与检查器](docs/images/filelist-inspector.png) |

**混合关联准确提示与陌生后缀诊断**

![混合状态与陌生后缀诊断](docs/images/mixed-state.png)

## 核心功能

- **概览工作台与准确混合状态展示**
  - 分组展示网页浏览（`HTTP`/`HTTPS`）、邮件客户端（`mailto://`）、视频播放、代码编辑、压缩归档与 Markdown/文本等高频默认应用。
  - 绝不误导混合状态：例如 9 个视频格式中 IINA 负责 6 个时，明确提示 **「多个应用 · IINA 负责 6/9 项」**；当 `HTTP` 与 `HTTPS` 分别由不同浏览器接管时，显示 **「分别设置」** 并支持展开逐项切换。
- **110+ 常见后缀与原生右侧检查器 (`⌥⌘I`)**
  - 内置办公文档、PDF/电子书、Markdown/文本、配置/脚本、代码开发、视频、音频、压缩包、图片/设计 9 大分类，支持任意自定义后缀。
  - 右侧检查器完整展示系统 **UTI**、**MIME 类型**、动态 UTI（`dyn.*`）提示、**Conforms To 继承树**、**共享同一 UTI 的联动后缀**，以及所有候选应用一键切换。
  - 文件列表默认隐藏冗长技术细节，可在 **设置 (`⌘,`)** 中按需开启。
- **按应用管理**
  - 自动扫描 `/Applications`、`/System/Applications`、`Utilities`、`Setapp` 与 `~/Applications`。
  - 清晰查看每个应用当前默认接管了哪些后缀、还声明支持哪些后缀，支持一键接管前的影响范围预览。
- **拖放与单文件覆盖诊断 (`⌘O`)**
  - 将任意文件拖入窗口（或按 `⌘O` 选取），立即诊断全局默认应用、系统 UTI 及单文件 `com.apple.LaunchServices.OpenWith` 扩展属性覆盖，支持一键清除单文件覆盖。
  - 拖入 `.app` 应用包可跳转到该应用的管理页面。如果应用没有接管或声明支持列表中的文件类型，会显示提示。
- **链接协议管理 (URL Schemes)**
  - 分组管理 `https`、`http`、`mailto`、`feed`、`webcal`、`ssh`、`sftp`、`ftp`、`smb`、`vnc`、`git`、`tel`、`magnet`，并支持添加任意自定义协议（如 `vscode://`、`obsidian://`）。
- **批量影响范围预览与共享 UTI 去重**
  - 执行任何批量切换前均弹出 **影响范围预览窗口**，列出待更改后缀、当前应用 → 目标应用、支持覆盖率（如 `支持 6/10 项`），以及因共享 UTI 而被连带修改的后缀。
  - 默认仅勾选目标应用声明支持的项，按唯一 UTI 执行一次，避免 macOS 重复弹出确认框。
- **冲突感知的 JSON 备份与恢复**
  - 同时导出与恢复文件关联及 URL 协议（兼容旧版 JSON 备份格式）。
  - 预览阶段自动识别**共享 UTI 冲突**，由用户选定统一目标或跳过该组；严格区分「已一致」「目标未安装」「类型不可用」与「待变更」，恢复后逐项呈现可核对结果。
  - 共享同一 UTI 的后缀整组勾选，并列出会联动的已知后缀。预览后若类型或默认应用发生变化，受影响的组会停止写入并提示重新检查。
  - 同一协议的不同写法会合并。目标不一致时跳过该协议并提示修正备份。自定义项在回读确认后才加入管理列表。
- **统一回读校验与安全撤销**
  - 所有单项、批量、恢复与撤销操作均执行回读验证，清晰区分已更改、原已一致、用户取消、未生效与失败。
  - 本次会话内，原应用已知且已生效的变更可从历史中撤销，包括备份恢复。撤销时会核对原类型及当前应用，避免覆盖后续修改。取消、失败或回读不符时保留历史记录。
- **原生偏好设置 (`⌘,`)**
  - 支持配置启动页面（概览 / 全部文件类型 / 上次页面）、列表技术详情开关，以及检查陌生后缀时是否自动加入管理列表。

## 安装方式

### 从 GitHub Releases 下载（推荐）

1. 前往 [**Releases**](https://github.com/mali20040111/DefaultAppsManager/releases) 页面。
2. 下载 `DefaultAppsManager-2.1.1-macOS-arm64.dmg`（或 `.zip` 压缩包）。
3. 打开 `.dmg`，将 **DefaultAppsManager.app** 拖入 **Applications（应用程序）** 文件夹即可。

> **关于未公证签名提示：** 本项目为开源自签名版本，首次打开如遇 macOS Gatekeeper 拦截，可在「系统设置 → 隐私与安全性」点击 **仍要打开**，或在终端执行：
> ```bash
> xattr -cr /Applications/DefaultAppsManager.app
> ```

## 从源码构建、测试与打包

需要 **macOS 14.0+** 及 **Xcode / Swift 6+**。

构建与安装完全分离：默认构建命令仅在 `dist/DefaultAppsManager.app` 生成可运行的签名产物，不会退出或覆盖 `/Applications` 下已安装的应用：

```bash
# 1. 运行 SwiftPM 单元测试（基于模拟后端，不修改系统真实默认应用）
swift test

# 2. 仅构建并在 dist/DefaultAppsManager.app 生成签名产物
./scripts/build_app.sh

# 3. 显式安装到 /Applications（安装前校验新包，失败时自动回滚恢复旧包）
./scripts/install_app.sh

# 4. 打包发布产物（.dmg、.zip、SHA256SUMS.txt）到 dist/
./scripts/package_release.sh
```

## 快捷键

| 快捷键 | 功能 |
| :--- | :--- |
| `⌘F` | 聚焦当前页面搜索框 |
| `⌘N` | 添加自定义后缀（在链接协议页为添加协议） |
| `⌘O` | 选取文件或 `.app` 检查默认打开方式 |
| `⌘R` | 刷新系统默认应用状态 |
| `⌥⌘I` | 显示 / 隐藏右侧详情检查器 |
| `⌘,` | 打开偏好设置 |
| `⇧⌘E` | 导出 JSON 配置备份 |

## 开源协议

基于 [MIT License](LICENSE) 开源。

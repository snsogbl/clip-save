# 剪存 ClipSave（原生 macOS 重写版）

> 原 Wails（Go + Vue）版本保存在本仓库的 `legacy-wails` 分支与 `legacy-wails-2.3.4` 标签中，历史提交与旧版本可随时查看。

剪贴板历史管理工具「剪存」的纯原生 macOS 实现。界面、剪贴板监听、SQLite 存储、Vision OCR、二维码、朗读、JavaScript 脚本引擎与本地 HTTP 服务全部使用系统框架完成，不依赖 Wails / WebView / Vue / Element Plus，也没有任何第三方依赖。

## 功能特性

- **剪贴板历史自动记录**：文本、图片、文件、URL、颜色、JSON 六种类型自动识别与去重；记录字符数 / 单词数 / 来源应用与时间。
- **图片 OCR**：macOS Vision 本地识别中英文文字，结果自动写入数据库并参与搜索；相同图片复用已有 OCR 结果。
- **搜索与过滤**：实时关键字搜索（同时搜索图片 OCR 文字）、全部 / 收藏分类、按内容类型筛选。
- **两种界面模式**：窗口宽度 ≥ 800 时显示三栏列表 / 详情 / 信息面板；窗口缩窄时自动切换极简列表模式（含图片缩略图悬浮操作）。
- **内容详情与工具**：
  - 文本：代码等宽显示、URI 解码、Unicode 解码、腾讯翻译、macOS 朗读。
  - 图片：大图预览与缩放、保存 PNG、二维码识别与复制、OCR 文字提取 / 复制 / 朗读。
  - 文件：文件信息与在 Finder 中显示。
  - URL：直接打开、生成 / 保存 / 复制二维码、URL 参数表格。
  - 颜色：圆形色板取色、HEX / RGB / 透明度展示与点击复制。
  - JSON：文本编辑、格式化 / 压缩、树形浏览、复制编辑后的 JSON。
- **收藏、删除、全部清除、按天自动清理**（收藏项不会被自动清理或全部清除）。
- **密码保护**：设置 / 修改 / 移除密码，SHA-256 哈希存储；启动锁定与解锁界面。
- **全局快捷键**：Carbon 全局热键唤起窗口，支持录制、冲突校验、失败回滚；默认 `Command+Option+C`。
- **快捷操作**：`⌘1…9` 快速粘贴、`⌘↑/↓` 切换条目、`⌘←/→` 切换列表/收藏、`⌘F` 搜索、`⌘Enter` 自动粘贴、`⌘⌫` 删除、`⌘D` 收藏、`⌘R` 运行脚本、`⌘P` 朗读、`⌘T` 翻译、`⌘W / Esc` 隐藏窗口。
- **自动粘贴**：双击条目或按 `⌘Enter` 复制后隐藏窗口并发送 `⌘V` 到之前的应用；置顶模式下粘贴后保持当前窗口。
- **窗口置顶、后台运行（隐藏 Dock 图标）、开机自启、每页条数、双击粘贴开关、四语言界面**（简体中文 / English / Français / العربية）。
- **版本检测与自动更新**：启动后最多每天自动检查一次 GitHub Releases；发现新版本自动下载、校验 Developer ID 签名与 Team ID、校验 Bundle ID / 版本号后原子替换安装并重启。检测与下载优先走 `gh-proxy.com`，失败自动回退 GitHub 直连；设置页「版本与更新」可查看当前版本、手动检查，并内联显示检查/下载进度/验证/安装结果。开发版（`.dev`）只检查不自动替换，App Store 版本（含收据）不查询 GitHub。
- **脚本系统**：
  - 自定义脚本管理：新建、编辑、启用 / 停用、删除、拖拽排序、按内容类型与关键词（支持 `/pattern/flags` 正则）过滤、`manual` / `after_save` 触发。
  - 使用系统 JavaScriptCore 执行脚本，兼容原版脚本 API：`item`、`alert`、`fetch`（含流式 `response.body.getReader()`）、`TextEncoder/TextDecoder`、`setTimeout`、`window.dispatchEvent(CustomEvent('script-stream-…'))`、`crypto.subtle`（HMAC-SHA256）、`import { csRequest, csCopyText } from '@clipsave/api'`。
  - 执行结果面板：执行中 / 流式 / 成功 / 失败、返回值格式化、复制、20 秒超时控制。
  - 在线脚本市场：从 `https://clip-save-plugins.pages.dev/plugins.json` 加载插件，支持搜索、分类 / 标签筛选、安装与版本更新。
  - 本地 HTTP 服务：可为脚本开启 `http://<局域网IP>:6527/clip-save/<标识>?content=xx`，支持 GET / POST（JSON 或表单）、CORS、30 秒超时。

## 数据兼容

直接读写原版剪存的数据库 `~/.clipsave/clipboard.db`，保留原有表结构与字段（`clipboard_items`、`app_settings`、`user_scripts`），升级后历史记录、收藏、OCR 结果、设置与已安装脚本均可继续使用。首次运行会自动创建缺失的表和字段，并写入默认欢迎记录。

调试或测试时可通过环境变量 `CLIPSAVE_DB_PATH=/path/to/clipboard.db` 指定其它数据库文件，不会影响正式数据。

## 构建与运行

要求：macOS 14.0+、Xcode 15+。

- Xcode：打开 `ClipSave.xcodeproj`，选择 `ClipSave` scheme 运行（`⌘R`）。
- 命令行：

```bash
xcodebuild \
  -project ClipSave.xcodeproj \
  -scheme ClipSave \
  -configuration Release \
  -derivedDataPath build \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGN_STYLE=Manual \
  DEVELOPMENT_TEAM="" \
  build
```

Debug 配置的 Bundle ID 为 `com.whaleolay.pastecopy.dev`（显示名「剪存 Dev」），Release 为 `com.whaleolay.pastecopy`（显示名「剪存」，沿用原 App Store 应用的 Bundle ID），两者偏好设置与窗口状态相互独立。

## GitHub Actions 自动打包

仓库包含 `.github/workflows/release.yml`：

- **触发方式**：推送 `v*` 标签自动构建并创建 GitHub Release；也可以在 Actions 页面手动运行 `workflow_dispatch`（只上传构建产物，不创建 Release）。
- **构建内容**：`macos-15-intel` runner 上编译 `arm64 + x86_64` 通用二进制，打包为：
  - `ClipSave-<version>-universal.dmg`
  - `ClipSave-<version>-universal.zip`
  - `SHA256SUMS.txt`
- **签名与公证**：在仓库 Secrets 中配置以下项后自动使用 Developer ID 签名、Hardened Runtime、Apple 公证并钉入票据：
  - `MACOS_CERT_P12_BASE64`：Developer ID Application 证书 `.p12` 的 Base64
  - `MACOS_CERT_PASSWORD`：`.p12` 密码
  - `APPLE_ID`：Apple ID
  - `APPLE_APP_SPECIFIC_PASSWORD`：App 专用密码
  - `APPLE_TEAM_ID`（可选，默认 `XP7EW6684X`）
- **未配置 Secrets 时**：仍会成功产出 ad-hoc 签名的通用包作为 Actions artifact，方便测试构建流程。

发布新版本：

```bash
git tag v3.0.0
git push origin v3.0.0
```

## 项目结构

```text
ClipSave/
├── App/           应用入口、主窗口、菜单、全局状态（AppState）、窗口/快捷键事件分发
├── Models/        剪贴板条目、脚本、插件、设置、颜色/日期/内容类型工具
├── Services/
│   ├── Database.swift           SQLite3 兼容层（与原版共用 schema）
│   ├── ClipboardMonitor.swift   剪贴板监听、图片转 PNG、内容识别与去重
│   ├── OCRService.swift         Vision 文字识别（中英文、按行排序）
│   ├── QRCodeService.swift      CoreImage 二维码生成与识别
│   ├── SpeechService.swift      NSSpeechSynthesizer 朗读
│   ├── TranslationService.swift 腾讯翻译接口
│   ├── ScriptEngine.swift       JavaScriptCore 脚本运行时与浏览器 API 兼容层
│   ├── ScriptHTTPServer.swift   Network.framework 本地 HTTP 脚本服务
│   ├── HotkeyManager.swift      Carbon 全局热键
│   ├── AppActivation.swift      记录前台应用、激活、模拟 ⌘V、登录项
│   ├── UpdateChecker.swift      GitHub Releases 版本检查与自动下载/验签/替换安装
│   ├── Localization.swift       四语言文案
│   └── ColorUtils.swift / ToastPresenter.swift
├── Views/         SwiftUI 界面：主界面、极简模式、登录、设置、脚本管理/编辑/市场、各类型内容视图
└── Resources/     Localization.json、donation.png
```

## 说明

- 所有剪贴板内容、图片、OCR 与脚本均只保存在本机；应用本身不包含统计 SDK。网络请求仅发生在用户主动使用脚本市场、翻译、脚本内 `fetch/csRequest`、开启的本地 HTTP 服务，以及版本检查/自动更新时：仅请求公开的 GitHub Releases API 与 Release 资源（检测与下载优先经 `gh-proxy.com` 代理，失败回退 GitHub）。更新日志保存在 `~/Library/Application Support/ClipSave/update.log` 与 `update-helper.log`，不记录凭据或用户内容。
- 文本编辑、JSON 编辑与脚本编辑均使用原生 `NSTextView` / SwiftUI `TextEditor`，脚本编辑器中 `Tab` 插入两个空格。
- 原版 Wails 版本中的 Windows 开机自启设置项在 macOS 原生版中不适用。
- 自动粘贴通过发送系统 `⌘V` 事件实现；如果首次使用自动粘贴无效，请在「系统设置 → 隐私与安全性 → 辅助功能」中允许「剪存」控制电脑（原版同样依赖该权限）。

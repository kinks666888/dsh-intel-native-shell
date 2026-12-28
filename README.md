# DSH Intel Native Shell

> 非官方社区项目，与 DeepSeek 无隶属、合作或官方背书关系。项目名与 App 显示名均使用 “DSH” 缩写，应用图标为项目自有素材，不使用 DeepSeek 官方名称、Logo 或品牌素材。项目仅以描述性方式说明“基于 DeepSeek Harness runtime 构建 / 兼容 DSH”。

仓库：<https://github.com/kinks666888/dsh-intel-native-shell>

这是一个面向 Intel macOS 的原生 AppKit/SwiftUI 壳。它复用 DeepSeek Harness 官方 `dsh web` runtime，不复制聊天、Agent loop、工具系统、会话存储或 Web UI，因此核心体验仍然由 Harness 自己提供。

## 构建方式

仓库不提交 runtime、Node 二进制、App 或 DMG。打包前需要准备：

1. 按上游 `deepseek-harness` 文档构建/部署 `0.3.0-rc.4` 的生产 `@deepseek-ai/dsh` runtime，将 `DSH_RUNTIME_ROOT` 指向其根目录（需包含 `lib/bin.js` 或 `node_modules/@deepseek-ai/dsh/lib/bin.js`）。
2. 执行 `./scripts/fetch-node.sh`，从 nodejs.org 下载 Node v24.22.3（darwin-x64），按官方 `SHASUMS256.txt` 校验后放到 `.build/node-24.22.3/node`。
3. 执行打包脚本（会生成 `.build/release-app/DSH Intel Shell.app` 与 DMG）。

```sh
./scripts/fetch-node.sh
DSH_RUNTIME_ROOT=/path/to/deployed/dsh ./scripts/package-app.sh
```

`DSH_NODE=/path/to/node` 可覆盖 Node 路径；`DSH_SKIP_DMG=1` 可只生成 App 不生成 DMG。本地环境若无法嵌套 `sandbox-exec`，可在命令前加 `DSH_SWIFTPM_NO_SANDBOX=1`。

打包内容包含：

- Intel-only Node.js x86_64 v24.22.3（满足上游 `^24.22.3 || >=26.13.1` engines 声明）
- 上游 `dsh` CLI 的 JS bundle、生产依赖、Web assets 和 macOS x86_64 Node addon
- 项目自有应用图标（`Resources/AppIcon.icns`，由 `Resources/AppIcon-source.png` 生成，不使用 DeepSeek 官方图标）
- 许可证与第三方声明（运行时复制到 `Contents/Resources/Legal/`）

App 启动时优先使用 `Contents/Resources/Runtime` 内的 runtime；如果开发包没有内置 runtime，才回退到 PATH、`~/.local/bin`、`/usr/local/bin` 等位置的外部 `dsh`。

## 运行要求

- macOS 13 或更新版本
- Intel Mac（App 构建架构为 x86_64）
- 首次使用仍需要在 Harness UI 中配置模型/provider 凭据
- 需要给终端、文件访问、辅助功能等功能授予 macOS 权限时，按系统提示授权

## 检查

```sh
swift test                    # 如环境无法嵌套 sandbox-exec，使用 swift test --disable-sandbox
./scripts/fetch-node.sh
DSH_RUNTIME_ROOT=/path/to/deployed/dsh ./scripts/package-app.sh
```

`swift test` 覆盖：

- 本地 Host URL 解析器；
- dsh CLI wrapper 的 App 路径优先、`/Applications`、`~/Applications`、`~/Desktop`、`mdfind` 回退、缺失提示，以及不覆盖外部已有 `dsh`；
- Deep Link 队列在页面 `didFinish` 前的暂存、按事件 ID 去重、同一 URL 再次打开仍分别投递；
- Runtime Updater 使用 `/usr/bin/ditto` 打包的本地 fixture 验证 SHA-256 成功/失败、Ed25519 清单签名成功/篡改拒绝/缺签名拒绝、`dsh --version` 预检失败不切换 active、版本不高于当前时 `upToDate`、`active` 符号链接、回滚记录、`confirmHealthy` 和 `RuntimeLocator` 解析；
- 后台更新策略环境变量的默认值、最小值/最大值钳制；
- WebKit 锚点定位兼容脚本存在性及无网络调用检查；
- 文件拖放校验对文本、小图片、目录、缺失文件、超 25 MB 与超过 8 个文件的处理。

App 启动后会执行：

```text
dsh web --host 127.0.0.1 --port 0 --no-open
```

读取本地 loopback URL，再用 WKWebView 打开完整 Harness UI。退出 App 时会终止 Host 子进程；关闭窗口时 App 与 Host 继续运行。

## 原生集成

- **dsh CLI**：菜单“管理 dsh 命令…”可检测当前 `~/.local/bin/dsh` 状态，并提供安装、修复/重新安装、移除；检测到外部 `dsh` 时只提示，不覆盖也不删除。wrapper 优先使用安装时的 App 路径，找不到时依次回退到 `/Applications/DSH Intel Shell.app`、`~/Applications/DSH Intel Shell.app`、`~/Desktop/DSH Intel Shell.app`，最后用 `mdfind` 按 `io.github.kinks666888.dsh-intel-shell` 查找。
- **Deep Link**：`dsh://` 由 App 接收，经带 UUID 事件的队列在页面 `didFinish` 后注入 `window.__DSH_DEEP_LINKS__` 并派发 `dsh-deep-link`。
- **桌面通知**：Host 异常退出时，若通知已授权则发送桌面通知，否则回退为 NSAlert；菜单包含“请求通知权限”和会先明确提示的“发送测试通知”。
- **文件拖放**：使用原生 NSOpenPanel 选择文件；拖放最多 8 个、单文件 25 MB 上限，目录、超限、缺失文件会给出明确提示；优先注入当前模态框或 `[data-composer-card]` 内未禁用的 file input（多文件优先 `multiple`），没有可用输入框时派发 `dsh-native-file-drop`。入口清单与测试矩阵见 `Docs/ATTACHMENT_TEST_MATRIX.md`。
- **WKWebView UI 兼容层**：在文档结束注入 `HarnessWebCompatScript.anchorFallback`。当 WebKit 原生不支持 CSS Anchor Positioning（macOS 13–15）时，为 `data-menu-material` / `data-model-menu` 浮层读取 React 的锚点信息（`style.positionAnchor` / `style.anchorName` 以及共享的 `--dsh-model-anchor` 自定义属性）计算 `position: fixed` 坐标，支持上下翻转、左右对齐、视口夹取、高度上限和 macOS 菜单背板同步；WebKit 原生支持时脚本直接退出。该兼容层修复模式/更多/模型等菜单错位与模型列表出现在窗口外的问题。
- **Runtime 更新与回滚**：清单支持可选 `signature`（Ed25519，对 `dsh-runtime-update-v1\n<version>\n<url>\n<sha256>\n` 签名）。配置公钥后强制验签：
  ```json
  {
    "version": "0.3.1",
    "url": "https://example.com/runtime.zip",
    "sha256": "...",
    "signature": "base64-ed25519-signature"
  }
  ```
  公钥来源依次为环境变量 `DSH_RUNTIME_UPDATE_PUBLIC_KEY`、Info.plist `DSHRuntimeUpdatePublicKey`、`~/Library/Application Support/DSH Intel Shell/runtime-update.pub`。安装时先解压、SHA-256、再以隔离 HOME 运行 `node lib/bin.js --version` 预检，成功后才原子切换 `active` 并写入 pending 回滚记录；Host 下次启动成功后确认清除，启动失败则自动回滚到之前 runtime 并重启一次。菜单更新会立即安装并重启；后台任务只检查清单（默认启动后 30 秒首查、之后每 6 小时，可用 `DSH_RUNTIME_UPDATE_INITIAL_DELAY` / `DSH_RUNTIME_UPDATE_INTERVAL` 调整秒数），发现新版本时更新状态栏菜单标题并在通知已授权时发静默通知，不自动下载或安装、不弹窗打断。
- **窗口与退出**：关闭最后一个窗口后 App 继续常驻、Host 不停止；点击 Dock 图标/重新打开 App 会恢复窗口。存在活动 Host 时手动退出会弹出“退出 DSH Intel Shell？”确认（可勾选“以后不再提示”），系统关机/重启自动跳过确认。
- **应用图标与诊断**：App 使用项目自有图标；菜单“运行诊断…”显示 App/runtime 版本、Host 状态、DSH_HOME、更新配置和 macOS 权限状态。
- **卸载脚本**：`Contents/Resources/uninstall.command` 运行时要求输入 `YES` 才删除 App 本身；`~/.dsh` 默认保留，只有再输入 `DELETE` 才会删除。

## 仍未实现或仍需加强的部分

这不是对官方 Electron Desktop 的逐行重写，当前还缺少：

1. 官方 Desktop 的 Electron 原生功能和 IPC 层；
2. runtime 更新清单的正式官方发布地址；当前机制已实现签名校验、后台检查和失败回滚，但需要自行配置 `DSH_RUNTIME_UPDATE_URL`、Info.plist `DSHRuntimeUpdateURL` 或本地 `runtime-update.json`；
3. 完整的安装包签名、公证、自动更新和正式分发流程；当前可生成 DMG，但仍是 adhoc 签名；
4. 文件拖放校验与事件派发已实现并有入口矩阵，但真实 Finder 拖拽、各弹窗、粘贴等入口仍需在有人工输入权限的桌面会话中逐项复核；
5. 深链接队列与注入已接入，但上游 Web UI 是否消费所有自定义 deep-link 事件仍需逐场景适配；
6. 官方 Desktop 的完整持久化 WebView profile、崩溃恢复、诊断页和桌面 IPC 能力；
7. 对所有 macOS 辅助功能/屏幕录制/自动化权限场景的完整验证；
8. Intel macOS 上 CUA Swift 全量测试仍有已知失败，不能视为全量通过。

因此，当前可以准确称为：**自包含 Intel 原生壳 + 官方 Harness runtime**，而不是完整官方 Desktop parity。

## 许可证与提交

- 项目许可证：`LICENSE`（MIT，项目贡献者版权）
- 第三方与品牌说明：`NOTICE`、`THIRD_PARTY_NOTICES.md`、`LICENSES/`、`SECURITY.md`
- 面向官方的提案与评估说明：`SUBMISSION.md`
- 上游贡献政策：当前 `deepseek-harness` 不接受外部 PR，建议通过 GitHub Discussions 提交提案。

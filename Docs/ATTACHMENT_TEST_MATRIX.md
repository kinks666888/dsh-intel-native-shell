# 附件入口清单与测试矩阵

范围：Intel 原生壳与 Harness Web UI 之间的文件选择、拖放和注入路径。测试只使用合成文本、1×1 PNG、临时目录和稀疏大文件，不记录文件内容，不使用敏感文件。

## 上游入口来源

| 入口 | 上游位置 | 原生壳处理 |
|---|---|---|
| 输入栏附件按钮 / 文件选择 | `packages/client/ui-conversation/src/client/skeleton/InputBar.tsx`（隐藏 `input[type=file]`，`multiple`，连续图片模式带 `accept`） | `WKUIDelegate.runOpenPanelWith` 调原生 `NSOpenPanel` |
| 输入栏拖放 | `packages/client/ui-attachment/src/client/drop-events.ts`（document 级 drag/drop，`dataTransfer.files`，识别目录） | `HarnessWKWebView` 拦截 Finder 拖放；校验后通过 `DataTransfer` 注入文件并派发 `input` / `change`；无输入框时派发 `dsh-native-file-drop` |
| 输入栏粘贴图片/文件 | 上游浏览器/编辑器粘贴处理（未由原生壳拦截） | 交给 WKWebView 默认粘贴链路 |
| 会话导入 `.zip` | `packages/account/deepseek-chat-import/src/client/ImportSessions.tsx`（独立 `input[type=file]` 与拖放处理） | 优先选择当前 `role=dialog aria-modal=true` 内的文件输入框；没有则派发失败事件并提示 |
| 时间线 JSON 传输 | `packages/experimental/timeline/src/client/TreeTransfer.tsx`（`accept=".json,application/json"`） | 同上，仅非禁用输入框、多文件时优先 `multiple` |
| 会话/工作区拖拽交互 | `packages/client/ui-reference/src/client/SessionDrop.tsx` 等 | 属于应用内部拖拽，不是 Finder 文件注入路径，保持交由 WebView 原生处理 |

## 测试矩阵

| 场景 | 合成输入 | 预期 | 当前结果 |
|---|---|---|---|
| 普通文本文件拖放 | 合成 `note.txt`（内容固定短文本） | 接受并注入；不把内容写入日志 | 校验层单元测试通过；真实 Finder 拖拽手势待人工复核 |
| 小图片拖放 | 1×1 合成 PNG（base64 固定字节） | 接受并注入 | 校验层单元测试通过；真实点击/拖拽待人工复核 |
| 目录拖放 | 临时空目录 | 明确提示“目录暂不支持拖入”，不注入 | 校验层单元测试通过；真实拖拽待人工复核 |
| 缺失文件 | 不存在的路径 | 明确提示“不是可读取的本地文件” | 校验层单元测试通过 |
| 单文件 > 25 MB | 稀疏文件（25 MB + 1 字节） | 明确提示超过 25 MB 上限，不读取内容 | 校验层单元测试通过 |
| 一次超过 8 个文件 | 10 个合成文本 | 接受前 8 个，后 2 个提示最多 8 个 | 校验层单元测试通过 |
| 输入栏隐藏 file input | DOM `input[type=file]` 位于 `[data-composer-card]` | 被优先选中，触发 `input`/`change` | 选择逻辑已实现；真实 Harness DOM 待人工复核 |
| 模态框中的 file input | `[role="dialog"][aria-modal="true"]` 内的输入框 | 只使用模态框内输入框，不向背景输入栏注入 | 选择逻辑已实现；导入弹窗待人工复核 |
| 无可用 file input | 页面没有匹配输入框 | 派发 `dsh-native-file-drop` 并提示 | 逻辑已实现；待人工复核 |
| 非文件 URL / 不存在路径 | `https://` 或无效 URL | 拒绝，不注入 | 校验层单元测试通过 |
| 粘贴图片 | 系统剪贴板图片 | 由 Web UI 处理 | 未由原生壳拦截，待人工复核 |
| `.zip` 导入 / JSON 时间线 | 合成小文件 | 由对应弹窗/输入框处理 | 待人工复核 |
| 会话卡片内部拖拽 | 应用内拖拽 | 不误当成 Finder 文件 | 代码路径隔离，待人工复核 |

## 已知边界

- 原生壳的 Finder 拖放通过清空/覆盖隐藏 file input 的 `files` 注入，不模拟 `DragEvent`；因此只覆盖依赖 input change 的入口，不会触发只监听 `drop` 事件且拒绝 file input 的页面区域。
- `accept` 过滤、图片连续模式和服务端大小/类型校验仍由 Harness 页面决定。
- 目录在拖放路径中明确拒绝，不递归打包目录。
- 真实拖拽、各弹窗和粘贴入口需要在有人工输入权限的桌面会话中逐项复核；当前自动化环境无辅助功能权限，不能声称全部入口已逐场景通过。

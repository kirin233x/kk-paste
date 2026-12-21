# 开发约定（所有 agent / 开发者必读，内容与 AGENTS.md 相同）

## 分支：只用 `main`

- **唯一主干是 `main`**。所有开发都在 `main` 上进行，提交后直接推送到 `main`。不要再新建功能分支，防止功能散落在不同分支、切换后丢失。
- 开始工作前先同步：`git fetch origin && git checkout main && git pull --ff-only origin main`。
- 推送前再同步一次。被拒绝（远程有新提交）时用 `git pull --rebase origin main` 后再推送；**禁止 force push**。
- 旧分支 `claude/beautiful-lamport-n3dsia`、`codex/capture-workflow` 的内容已全部包含在 `main` 里，不再使用。
- 每次推送后看 GitHub Actions（`.github/workflows/build.yml`，macOS 构建 + 单元测试 + Release 包），保持全绿；构建产物 `kkpaste-app` 在对应 run 页面下载。

## 交接

- 完成一件事后更新 `PROGRESS.md`：做了什么、怎么验证的、还有什么没做或没在真机上验证。下一个 agent 从这里接力。
- 提交信息用中文写清楚改了什么、为什么改。

## 硬性要求（来自需求文档）

- Swift / AppKit，XcodeGen（`project.yml`），macOS 14+，ScreenCaptureKit（禁止 `CGWindowListCreateImage`），不开沙盒，菜单栏应用（LSUIElement）。
- 只参考 Snipaste 的功能和交互，不使用其代码、图标、名称。
- 不做假实现 / 占位功能；做不到的如实说明（例如自动滚动截图已因不可靠而移除）。
- 错误提示要清楚；除检查本地 gifski 外不联网、不上报数据。
- 纯逻辑放 `Sources/KKCore` 并写单元测试（`Tests/KKCoreTests`）。

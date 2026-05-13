# Unlock 纪 实现后审视

## 已优化点

- 核心逻辑独立在 `UnlockMeCore`，UI 只负责编排和展示。
- 命令执行通过 `CommandRunning` 抽象，便于 TDD 和后续替换。
- `lsof` 解析器不依赖 shell 字符串拼接结果，按 `-F` 字段协议解析。
- 当前用户和其他用户进程使用不同终止路径，降低不必要的管理员授权。
- 日志记录扫描、解析、UI 操作和 kill 结果，便于复盘问题。
- App 支持浅色、深色和系统外观，支持基础强调色切换。

## 仍需注意

- 第一版采用 macOS Services，而不是 Finder Sync Extension。Services 更容易在无完整 Xcode 的环境下构建和验证，但菜单通常位于 Finder 右键的 `Services` 子菜单中。
- `lsof +D` 对大型目录性能一般，未来可以改为分批路径扫描，并在 UI 中显示进度。
- 未做代码签名和 notarization，分发给其他机器时可能触发 Gatekeeper。
- 系统保护进程可能无法被终止，日志会保留对应 stderr。

## 后续优化建议

1. 增加真正的 Finder Sync Extension target，让右键菜单更靠前。
2. 增加扫描取消按钮，避免大型目录扫描时 UI 等待。
3. 增加进程详情面板，展示命令路径、父进程、启动时间。
4. 增加 `SIGTERM` 后的延迟复扫和可选 `SIGKILL` 二次确认。
5. 接入 Developer ID 签名、notarization 和 GitHub Releases 自动发布。

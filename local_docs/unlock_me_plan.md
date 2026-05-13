# Unlock 纪 规划与设计

## 目标

创建一个 Swift 原生 macOS 应用，让用户在 Finder 中对文件或文件夹右键触发扫描，识别目标文件及子文件是否被进程占用，展示占用进程，并由用户确认后终止对应进程。

## 交互入口

当前开发环境没有完整 Xcode，无法可靠生成并签名 Finder Sync Extension。因此第一版采用 macOS Services 入口：

- 安装 `Unlock 纪.app` 到 `/Applications`。
- Finder 中选中文件或文件夹。
- 右键打开 `Services` / `服务`，选择 `Unlock With Unlock 纪`。
- 应用接收 Finder 传入的文件路径并打开扫描界面。

后续如果使用完整 Xcode 和 Developer ID，可升级为 Finder Sync Extension，让菜单项直接显示在 Finder 右键一级/二级菜单中。

## 分层设计

- `UnlockMeCore`：扫描、解析、去重、终止进程、日志抽象。
- `UnlockMeApp`：AppKit 原生界面、Services 接入、用户确认弹窗。
- `Scripts`：构建、打包、安装到 `/Applications`。
- `local_docs`：设计、使用、核心代码和数据流中文文档。

## TDD 范围

先锁定可测试的核心逻辑：

- `lsof -F` 输出解析。
- 文件与目录扫描命令生成。
- 当前用户进程和其他用户进程的终止命令选择。

系统级能力如 Finder Services 注册、`lsof` 实际权限、管理员授权弹窗，需要通过手动验证和日志排查补充。

## 核心数据流

```mermaid
flowchart TD
    A[Finder 选择文件/文件夹] --> B[macOS Services 调用 Unlock 纪]
    B --> C[App 收集目标路径]
    C --> D[UnlockMeCore 生成 lsof 命令]
    D --> E[执行 lsof -F pcun]
    E --> F[解析进程和打开路径]
    F --> G[UI 展示占用进程]
    G --> H{用户确认终止?}
    H -- 否 --> I[记录取消日志]
    H -- 是 --> J{进程所有者是否当前用户?}
    J -- 是 --> K[/bin/kill -TERM pid]
    J -- 否 --> L[osascript 管理员授权 kill]
    K --> M[记录结果并刷新扫描]
    L --> M
```

## 日志策略

日志同时写入：

- macOS Unified Logging：便于 Console.app 检索。
- `~/Library/Logs/UnlockJi/unlock-ji.log`：便于用户直接上传或阅读。

每次扫描会记录：

- 收到的路径。
- 判断出的文件/目录类型。
- 执行的扫描阶段和退出码。
- 解析出的进程数量。
- 用户确认或取消。
- kill 命令结果和错误输出摘要。

## 风险

- `lsof +D` 对大型目录可能较慢。
- 某些系统进程即使管理员授权也可能受 SIP/TCC 保护，不能被终止。
- Services 菜单首次出现可能需要运行一次应用或刷新 LaunchServices。
- 未签名应用第一次运行可能触发 Gatekeeper 提示。

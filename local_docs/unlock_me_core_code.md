# Unlock 纪 核心代码说明

## 模块结构

```text
Sources/
  UnlockMeCore/
    CommandRunner.swift
    Logging.swift
    LsofRecordParser.swift
    ProcessKiller.swift
    Scanner.swift
  UnlockMeApp/
    main.swift
Tests/
  UnlockMeCoreTests/
```

## UnlockMeCore

### `CommandRunner.swift`

封装命令执行：

- `Command`：可执行文件路径和参数。
- `CommandResult`：退出码、stdout、stderr。
- `CommandRunning`：方便测试替换真实命令执行。
- `ProcessCommandRunner`：基于 `Foundation.Process` 的真实实现。

### `LsofRecordParser.swift`

解析 `lsof -F pcun` 输出：

- `p`：PID。
- `c`：进程名。
- `u`：用户。
- `n`：打开的文件路径。

一个进程可能有多个 `n` 字段，因此解析结果按“进程 + 打开路径”展开为多条 `OpenFileUsage`。

### `Scanner.swift`

负责把目标路径转换成扫描命令：

- 文件：`/usr/sbin/lsof -F pcun -- <file>`。
- 目录：`/usr/sbin/lsof -F pcun +D <directory>`。

扫描过程会记录目标数量、命令、退出码、输出大小和最终占用记录数量。

### `ProcessKiller.swift`

负责终止进程：

- 当前用户进程：直接执行 `/bin/kill -TERM <pid>`。
- 其他用户进程：执行 `osascript`，通过 `with administrator privileges` 触发系统管理员授权。

失败时抛出 `UnlockMeError.commandFailed`，UI 会展示错误并写日志。

### `Logging.swift`

日志分为两路：

- `OSUnlockLogger`：写入 Unified Logging。
- `FileUnlockLogger`：写入 `~/Library/Logs/UnlockJi/unlock-ji.log`。

`CompositeLogger` 组合多个 logger，App 默认同时启用两路。

## UnlockMeApp

`main.swift` 使用 AppKit 原生实现：

- `AppDelegate`：启动应用、注册 Services provider、接收 Finder 打开的文件。
- `FinderServiceProvider`：从 pasteboard 读取 Finder 传入的文件 URL。
- `UnlockWindowController`：构建窗口、表格、图标按钮、外观和色系切换。

## 测试

当前测试覆盖：

- `lsof -F` 输出解析。
- 文件/目录扫描命令生成。
- 当前用户和其他用户进程终止命令选择。

运行：

```bash
swift test
```

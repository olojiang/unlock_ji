# Unlock 纪 核心数据流

## 扫描链路

```mermaid
sequenceDiagram
    participant Finder
    participant Service as FinderServiceProvider
    participant UI as UnlockWindowController
    participant Scanner as FileOccupancyScanner
    participant Shell as lsof
    participant Parser as LsofRecordParser
    participant Log as 日志

    Finder->>Service: pasteboard 文件路径
    Service->>UI: [URL]
    UI->>Log: ui.scan.requested
    UI->>Scanner: scan(urls)
    Scanner->>Log: scan.started
    Scanner->>Scanner: 判断文件/目录
    Scanner->>Shell: lsof -F pcun
    Shell-->>Scanner: stdout/stderr/exitCode
    Scanner->>Log: scan.command.finished
    Scanner->>Parser: parse(output)
    Parser-->>Scanner: [OpenFileUsage]
    Scanner->>Log: scan.finished
    Scanner-->>UI: [OpenFileUsage]
    UI->>UI: 刷新表格
    UI->>Log: ui.scan.rendered
```

## 终止链路

```mermaid
sequenceDiagram
    participant User as 用户
    participant UI as UnlockWindowController
    participant Killer as ProcessKiller
    participant Kill as /bin/kill
    participant OSA as osascript
    participant Log as 日志

    User->>UI: 选择进程并点击终止
    UI->>User: 确认弹窗
    alt 用户取消
        UI->>Log: ui.kill.cancelled
    else 用户确认
        UI->>Killer: terminate(pid, owner, processName)
        alt owner 是当前用户
            Killer->>Log: kill.direct.started
            Killer->>Kill: kill -TERM pid
            Kill-->>Killer: exitCode
        else owner 是其他用户
            Killer->>Log: kill.authorized.started
            Killer->>OSA: do shell script kill with administrator privileges
            OSA-->>Killer: exitCode
        end
        Killer->>Log: kill.finished
        UI->>UI: 重新扫描
    end
```

## 状态字段

| 字段 | 来源 | 用途 |
| --- | --- | --- |
| `target_count` | UI / Scanner | 本次扫描路径数量 |
| `path` | Scanner | 当前扫描目标 |
| `kind` | Scanner | 文件或目录 |
| `exit_code` | Scanner / Killer | 外部命令退出状态 |
| `stdout_bytes` | Scanner | 判断 lsof 是否有输出 |
| `stderr` | Scanner / Killer | 失败排查 |
| `usage_count` | Scanner / UI | 展示占用记录数量 |
| `pid` | Killer | 被终止进程 |
| `owner` | Killer | 判断是否需要管理员授权 |

# Unlock 纪 使用说明

## 安装

在项目根目录运行：

```bash
Scripts/install_app.sh
```

脚本会：

- 构建 release 版本。
- 生成透明背景、圆角主体的 `AppIcon.icns`。
- 生成 `dist/Unlock 纪.app`。
- 写入 `Info.plist` 图标和权限说明。
- 使用 `Resources/UnlockMe.entitlements` 对应用签名，并校验签名。
- 复制到 `/Applications/Unlock 纪.app`。
- 调用 LaunchServices 注册 Finder Services 菜单。

默认使用 ad-hoc 签名，保证本地构建产物不是未签名 app。如需使用开发者证书，构建前设置：

```bash
CODESIGN_IDENTITY="Developer ID Application: Example (TEAMID)" Scripts/build_app.sh
```

非 ad-hoc 签名默认启用 timestamp；如本地离线构建，可设置 `CODESIGN_TIMESTAMP=false`。

## Finder 右键使用

1. 先从 `/Applications` 打开一次 `Unlock 纪.app`。
2. 在 Finder 中选中文件或文件夹。
3. 右键选择 `Services` / `服务`。
4. 点击 `Unlock With Unlock 纪`。
5. 应用会扫描选中路径，列出占用进程。
6. 选中需要终止的进程，点击八边形叉号图标。
7. 弹窗确认后执行终止；如果进程属于其他用户，会触发 macOS 管理员授权弹窗。

## 权限说明

应用不会启用 App Sandbox，因为扫描和终止占用进程需要调用系统命令 `/usr/sbin/lsof`、`/bin/kill`，并在必要时通过 `osascript` 请求管理员授权。

包内配置：

- `NSAppleEventsUsageDescription`：说明仅在需要管理员授权终止占用进程时使用 Apple Events。
- `com.apple.security.automation.apple-events`：签名 entitlements 中允许 Apple Events 自动化授权流程。

## 日志位置

主日志文件：

```text
~/Library/Logs/UnlockJi/unlock-ji.log
```

界面中的文档放大镜图标会在 Finder 中定位该日志文件。

Console.app 中也可以搜索：

```text
subsystem: local.unlock-ji
```

## 界面设置

- 循环箭头图标：重新扫描上一次目标。
- 八边形叉号图标：终止选中进程。
- 文档放大镜图标：显示日志文件。
- 外观下拉框：系统外观、浅色、深色。
- 色系下拉框：系统色、蓝色、绿色、橙色。

图标按钮都配置了 hover tooltip，用于说明具体动作。

## 常见问题

### Finder Services 中看不到菜单

先运行一次：

```bash
open "/Applications/Unlock 纪.app"
```

如果仍未出现，重新注册：

```bash
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/Unlock 纪.app"
```

### 扫描不到系统进程

macOS 的 TCC、SIP 或权限限制可能隐藏部分进程信息。可查看日志中的 `scan.command.finished` 和 `stderr` 字段确认。

### 目录扫描较慢

目录使用 `lsof +D <dir>` 递归扫描。目录越大，耗时越长。后续可以优化为先枚举子路径并分批扫描。

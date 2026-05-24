import AppKit
import Carbon
import UnlockMeCore

private let appIdentifier = "local.unlock-ji"
private let appDisplayVersion = {
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    return "v\(version) (\(build))"
}()
private let killPortsShortcutDisplay = "⇧⌥P"
private let killPortsShortcutTooltip = "全局快捷键：\(killPortsShortcutDisplay)（打开/唤醒窗口并切到 Kill Ports）"

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let logger = CompositeLogger([
        OSUnlockLogger(),
        FileUnlockLogger()
    ])

    private lazy var windowController = UnlockWindowController(logger: logger)
    private lazy var serviceProvider = FinderServiceProvider { [weak self] urls in
        self?.open(urls: urls)
    }
    private var killPortsHotKey: GlobalHotKey?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.servicesProvider = serviceProvider
        NSUpdateDynamicServices()
        windowController.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        registerKillPortsHotKey()
        logger.info("app.started", metadata: [
            "bundle_id": Bundle.main.bundleIdentifier ?? appIdentifier,
            "version": appDisplayVersion,
            "log_path": FileUnlockLogger.defaultLogURL.path
        ])
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        open(urls: filenames.map { URL(fileURLWithPath: $0) })
        sender.reply(toOpenOrPrint: .success)
    }

    private func open(urls: [URL]) {
        logger.info("app.open_urls", metadata: [
            "count": "\(urls.count)",
            "paths": urls.map(\.path).joined(separator: "|")
        ])
        windowController.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        windowController.scan(urls: urls)
    }

    private func registerKillPortsHotKey() {
        killPortsHotKey = GlobalHotKey(
            keyCode: UInt32(kVK_ANSI_P),
            modifiers: UInt32(shiftKey | optionKey)
        ) { [weak self] in
            Task { @MainActor [weak self] in
                self?.windowController.showKillPortsTab()
                NSApp.activate(ignoringOtherApps: true)
            }
        }

        do {
            try killPortsHotKey?.register()
            logger.info("hotkey.kill_ports.registered", metadata: ["shortcut": "shift+option+p"])
        } catch {
            logger.error("hotkey.kill_ports.failed", metadata: ["error": error.localizedDescription])
        }
    }
}

@MainActor
final class FinderServiceProvider: NSObject {
    private let handler: @MainActor ([URL]) -> Void

    init(handler: @escaping @MainActor ([URL]) -> Void) {
        self.handler = handler
    }

    @objc func unlockSelection(
        _ pasteboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        let urls = readURLs(from: pasteboard)
        guard !urls.isEmpty else {
            error.pointee = "Unlock 纪 did not receive file URLs from Finder." as NSString
            return
        }
        handler(urls)
    }

    private func readURLs(from pasteboard: NSPasteboard) -> [URL] {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL], !urls.isEmpty {
            return urls
        }

        let filenamesType = NSPasteboard.PasteboardType("NSFilenamesPboardType")
        guard let paths = pasteboard.propertyList(forType: filenamesType) as? [String] else {
            return []
        }
        return paths.map { URL(fileURLWithPath: $0) }
    }
}

@MainActor
final class UnlockWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    private let logger: UnlockLogging
    private let scanner: FileOccupancyScanner
    private let portScanner: PortListenerScanner
    private let portInputParser = PortInputParser()
    private let portHistoryStore = PortHistoryStore()
    private let passwordStore = AdministratorPasswordStore()
    private lazy var killer = ProcessKiller(
        administratorPasswordProvider: { [weak self] in
            self?.passwordStore.loadPassword()
        },
        logger: logger
    )

    private var usages: [OpenFileUsage] = []
    private var lastTargets: [URL] = []
    private var portRows: [PortStatusRow] = []
    private var lastPortInput = ""
    private var lastPorts: [Int] = []
    private var pendingPortRescan: DispatchWorkItem?
    private let tabView = NSTabView()
    private let tableView = ControlClickTableView()
    private let portTableView = ControlClickTableView()
    private let statusLabel = NSTextField(labelWithString: "选择 Finder 中的文件或文件夹后，从右键 Services 触发 Unlock 纪。")
    private let portStatusLabel = NSTextField(labelWithString: "输入端口，例如 3000 或 3000,5000-5010。")
    private let portInputField = NSTextField(string: "")
    private let portHistoryStack = NSStackView()
    private let portHistoryScrollView = NSScrollView()
    private var accentColor = NSColor.controlAccentColor
    private var iconButtons: [NSButton] = []

    init(logger: UnlockLogging) {
        self.logger = logger
        self.scanner = FileOccupancyScanner(logger: logger)
        self.portScanner = PortListenerScanner(logger: logger)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Unlock 纪 \(appDisplayVersion)"
        window.minSize = NSSize(width: 720, height: 420)
        super.init(window: window)
        buildInterface(in: window)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func scan(urls: [URL]) {
        lastTargets = urls
        statusLabel.stringValue = "扫描中：\(urls.map(\.lastPathComponent).joined(separator: ", "))"
        logger.info("ui.scan.requested", metadata: ["target_count": "\(urls.count)"])

        do {
            usages = try scanner.scan(urls: urls)
            reloadTable(tableView, rowCount: usages.count, logEvent: "ui.files.table.layout")
            statusLabel.stringValue = usages.isEmpty ? "未发现占用进程。" : "发现 \(usages.count) 条占用记录。"
            logger.info("ui.scan.rendered", metadata: ["usage_count": "\(usages.count)"])
        } catch {
            showError("扫描失败", detail: error.localizedDescription)
            logger.error("ui.scan.failed", metadata: ["error": error.localizedDescription])
        }
    }

    func showKillPortsTab() {
        showWindow(nil)
        tabView.selectTabViewItem(withIdentifier: "ports")
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(portInputField)
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === self.tableView {
            return usages.count
        }
        return portRows.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if tableView === portTableView {
            return portTableCell(for: tableColumn, row: row)
        }

        guard row < usages.count, let identifier = tableColumn?.identifier else { return nil }
        let usage = usages[row]
        let value: String

        switch identifier.rawValue {
        case "process":
            value = usage.processName
        case "pid":
            value = "\(usage.pid)"
        case "user":
            value = usage.user ?? "unknown"
        case "path":
            value = usage.openPath ?? usage.targetRoot
        default:
            value = ""
        }

        return labelCell(value)
    }

    private func portTableCell(for tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < portRows.count, let identifier = tableColumn?.identifier else { return nil }
        let row = portRows[row]
        let value: String

        switch identifier.rawValue {
        case "port":
            value = "\(row.port)"
        case "state":
            value = row.listener == nil ? "未监听" : "监听中"
        case "process":
            value = row.listener?.processName ?? "-"
        case "pid":
            value = row.listener.map { "\($0.pid)" } ?? "-"
        case "user":
            value = row.listener?.user ?? "-"
        case "address":
            value = row.listener?.address ?? "-"
        default:
            value = ""
        }

        return labelCell(value)
    }

    private func labelCell(_ value: String) -> NSTableCellView {
        let cell = NSTableCellView()
        let text = NSTextField(labelWithString: value)
        text.lineBreakMode = .byTruncatingMiddle
        text.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(text)
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
            text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    private func buildInterface(in window: NSWindow) {
        let root = NSView(frame: window.contentView?.bounds ?? window.frame)
        root.autoresizingMask = [.width, .height]
        window.contentView = root

        let sharedToolbar = NSStackView()
        sharedToolbar.orientation = .horizontal
        sharedToolbar.spacing = 10
        sharedToolbar.alignment = .centerY
        sharedToolbar.translatesAutoresizingMaskIntoConstraints = false

        let passwordButton = iconButton(systemName: "key.fill", tooltip: "设置管理员密码", action: #selector(configureAdministratorPassword))
        let logButton = iconButton(systemName: "doc.text.magnifyingglass", tooltip: "在 Finder 中显示日志文件", action: #selector(revealLog))
        let versionLabel = makeVersionLabel()

        let themePicker = NSPopUpButton()
        themePicker.addItems(withTitles: ["系统外观", "浅色", "深色"])
        themePicker.target = self
        themePicker.action = #selector(themeChanged(_:))
        themePicker.toolTip = "切换浅色和深色外观"

        let accentPicker = NSPopUpButton()
        accentPicker.addItems(withTitles: ["系统色", "蓝色", "绿色", "橙色"])
        accentPicker.target = self
        accentPicker.action = #selector(accentChanged(_:))
        accentPicker.toolTip = "切换界面强调色"

        [passwordButton, logButton, themePicker, accentPicker, versionLabel].forEach {
            sharedToolbar.addArrangedSubview($0)
        }

        tabView.translatesAutoresizingMaskIntoConstraints = false
        tabView.addTabViewItem(NSTabViewItem(identifier: "files", label: "Unlock Files", view: buildFileUnlockTab()))
        let portsTab = NSTabViewItem(identifier: "ports", label: "Kill Ports", view: buildKillPortsTab())
        portsTab.toolTip = killPortsShortcutTooltip
        tabView.addTabViewItem(portsTab)

        root.addSubview(sharedToolbar)
        root.addSubview(tabView)

        NSLayoutConstraint.activate([
            sharedToolbar.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: 16),
            sharedToolbar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            sharedToolbar.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),

            tabView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            tabView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            tabView.topAnchor.constraint(equalTo: sharedToolbar.bottomAnchor, constant: 8),
            tabView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12)
        ])
    }

    private func buildFileUnlockTab() -> NSView {
        let root = NSView()
        root.autoresizingMask = [.width, .height]

        let toolbar = NSStackView()
        toolbar.orientation = .horizontal
        toolbar.spacing = 10
        toolbar.alignment = .centerY
        toolbar.translatesAutoresizingMaskIntoConstraints = false

        let rescanButton = iconButton(systemName: "arrow.clockwise", tooltip: "重新扫描", action: #selector(rescan))
        let selectAllButton = iconButton(systemName: "checkmark.circle", tooltip: "全选进程", action: #selector(selectAllProcesses))
        let terminateButton = iconButton(systemName: "xmark.octagon", tooltip: "终止选中进程", action: #selector(terminateSelected))
        [rescanButton, selectAllButton, terminateButton].forEach {
            toolbar.addArrangedSubview($0)
        }

        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = tableView
        tableView.frame = NSRect(x: 0, y: 0, width: 900, height: 300)

        configureTable()

        root.addSubview(toolbar)
        root.addSubview(statusLabel)
        root.addSubview(scrollView)

        NSLayoutConstraint.activate([
            toolbar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            toolbar.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -16),
            toolbar.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),

            statusLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            statusLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            statusLabel.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 12),

            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            scrollView.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 12),
            scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 180),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16)
        ])

        return root
    }

    private func buildKillPortsTab() -> NSView {
        let root = NSView()
        root.autoresizingMask = [.width, .height]

        let toolbar = NSStackView()
        toolbar.orientation = .horizontal
        toolbar.spacing = 10
        toolbar.alignment = .centerY
        toolbar.translatesAutoresizingMaskIntoConstraints = false

        portInputField.placeholderString = "3000 或 3000,5000-5010"
        portInputField.target = self
        portInputField.action = #selector(scanPortsFromInput)
        portInputField.toolTip = "输入端口并回车扫描。\n\(killPortsShortcutTooltip)"
        (portInputField.cell as? NSTextFieldCell)?.sendsActionOnEndEditing = false
        portInputField.delegate = self
        portInputField.translatesAutoresizingMaskIntoConstraints = false

        let scanButton = iconButton(systemName: "magnifyingglass", tooltip: "扫描端口", action: #selector(scanPortsFromInput))
        let killButton = iconButton(systemName: "xmark.octagon", tooltip: "终止选中端口进程", action: #selector(terminateSelectedPortProcesses))
        let rescanButton = iconButton(systemName: "arrow.clockwise", tooltip: "重新扫描端口", action: #selector(rescanPorts))
        [portInputField, scanButton, killButton, rescanButton].forEach {
            toolbar.addArrangedSubview($0)
        }

        portHistoryStack.orientation = .horizontal
        portHistoryStack.alignment = .centerY
        portHistoryStack.spacing = 8
        portHistoryStack.translatesAutoresizingMaskIntoConstraints = false
        portHistoryScrollView.borderType = .noBorder
        portHistoryScrollView.drawsBackground = false
        portHistoryScrollView.hasHorizontalScroller = true
        portHistoryScrollView.hasVerticalScroller = false
        portHistoryScrollView.autohidesScrollers = true
        portHistoryScrollView.documentView = portHistoryStack
        portHistoryScrollView.translatesAutoresizingMaskIntoConstraints = false
        reloadPortHistoryButtons()

        portStatusLabel.lineBreakMode = .byTruncatingTail
        portStatusLabel.translatesAutoresizingMaskIntoConstraints = false

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = portTableView
        portTableView.frame = NSRect(x: 0, y: 0, width: 900, height: 300)

        configurePortTable()

        root.addSubview(toolbar)
        root.addSubview(portHistoryScrollView)
        root.addSubview(portStatusLabel)
        root.addSubview(scrollView)

        NSLayoutConstraint.activate([
            portInputField.widthAnchor.constraint(greaterThanOrEqualToConstant: 260),

            toolbar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            toolbar.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -16),
            toolbar.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),

            portHistoryScrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            portHistoryScrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            portHistoryScrollView.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 10),
            portHistoryScrollView.heightAnchor.constraint(equalToConstant: 34),
            portHistoryStack.leadingAnchor.constraint(equalTo: portHistoryScrollView.contentView.leadingAnchor),
            portHistoryStack.topAnchor.constraint(equalTo: portHistoryScrollView.contentView.topAnchor),
            portHistoryStack.bottomAnchor.constraint(equalTo: portHistoryScrollView.contentView.bottomAnchor),
            portHistoryStack.trailingAnchor.constraint(greaterThanOrEqualTo: portHistoryScrollView.contentView.trailingAnchor),
            portHistoryStack.heightAnchor.constraint(equalTo: portHistoryScrollView.contentView.heightAnchor),

            portStatusLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            portStatusLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            portStatusLabel.topAnchor.constraint(equalTo: portHistoryScrollView.bottomAnchor, constant: 12),

            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            scrollView.topAnchor.constraint(equalTo: portStatusLabel.bottomAnchor, constant: 12),
            scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 180),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16)
        ])

        return root
    }

    private func configureTable() {
        tableView.dataSource = self
        tableView.delegate = self
        tableView.allowsMultipleSelection = true
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.rowHeight = 28

        addColumn("process", title: "进程", width: 180, to: tableView)
        addColumn("pid", title: "PID", width: 90, to: tableView)
        addColumn("user", title: "用户", width: 120, to: tableView)
        addColumn("path", title: "占用路径", width: 500, to: tableView)
    }

    private func configurePortTable() {
        portTableView.dataSource = self
        portTableView.delegate = self
        portTableView.allowsMultipleSelection = true
        portTableView.usesAlternatingRowBackgroundColors = true
        portTableView.rowHeight = 28

        addColumn("port", title: "端口", width: 80, to: portTableView)
        addColumn("state", title: "状态", width: 90, to: portTableView)
        addColumn("process", title: "进程", width: 160, to: portTableView)
        addColumn("pid", title: "PID", width: 90, to: portTableView)
        addColumn("user", title: "用户", width: 120, to: portTableView)
        addColumn("address", title: "监听地址", width: 360, to: portTableView)
    }

    private func addColumn(_ identifier: String, title: String, width: CGFloat, to tableView: NSTableView) {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
        column.title = title
        column.width = width
        tableView.addTableColumn(column)
    }

    private func makeVersionLabel() -> NSTextField {
        let label = NSTextField(labelWithString: appDisplayVersion)
        label.textColor = .secondaryLabelColor
        label.toolTip = "当前应用版本"
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        return label
    }

    private func iconButton(systemName: String, tooltip: String, action: Selector) -> NSButton {
        let button = NSButton()
        button.image = NSImage(systemSymbolName: systemName, accessibilityDescription: tooltip)
        button.bezelStyle = .texturedRounded
        button.imagePosition = .imageOnly
        button.target = self
        button.action = action
        button.toolTip = tooltip
        button.translatesAutoresizingMaskIntoConstraints = false
        button.contentTintColor = accentColor
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 34),
            button.heightAnchor.constraint(equalToConstant: 30)
        ])
        iconButtons.append(button)
        return button
    }

    private func reloadTable(_ tableView: NSTableView, rowCount: Int, logEvent: String) {
        tableView.reloadData()
        tableView.noteNumberOfRowsChanged()
        resizeTableDocumentView(tableView, rowCount: rowCount, logEvent: logEvent)
        tableView.needsLayout = true
        tableView.needsDisplay = true
    }

    private func resizeTableDocumentView(_ tableView: NSTableView, rowCount: Int, logEvent: String) {
        let clipSize = tableView.enclosingScrollView?.contentView.bounds.size ?? .zero
        let contentWidth = tableView.tableColumns.reduce(CGFloat(0)) { $0 + $1.width }
        let contentHeight = CGFloat(max(rowCount, 1)) * (tableView.rowHeight + tableView.intercellSpacing.height)
        let width = max(contentWidth, clipSize.width)
        let height = max(contentHeight, clipSize.height)

        tableView.frame = NSRect(x: 0, y: 0, width: width, height: height)
        logger.info(logEvent, metadata: [
            "rows": "\(rowCount)",
            "table_width": "\(Int(width))",
            "table_height": "\(Int(height))",
            "clip_width": "\(Int(clipSize.width))",
            "clip_height": "\(Int(clipSize.height))"
        ])
    }

    @objc private func rescan() {
        guard !lastTargets.isEmpty else {
            statusLabel.stringValue = "没有可重新扫描的目标。"
            return
        }
        scan(urls: lastTargets)
    }

    @objc private func configureAdministratorPassword() {
        let secureField = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        secureField.placeholderString = passwordStore.hasPassword() ? "已保存，输入新密码可覆盖" : "输入管理员密码"

        let helper = NSTextField(labelWithString: "密码会保存到本机二进制文件，仅当前用户可读写。设置后，终止其他用户或 root 进程时会优先静默使用 sudo，避免每个进程都弹出授权框。")
        helper.lineBreakMode = .byWordWrapping
        helper.maximumNumberOfLines = 0
        helper.textColor = .secondaryLabelColor
        helper.frame = NSRect(x: 0, y: 0, width: 320, height: 48)

        let accessory = NSStackView(views: [secureField, helper])
        accessory.orientation = .vertical
        accessory.spacing = 8
        accessory.frame = NSRect(x: 0, y: 0, width: 320, height: 84)

        let alert = NSAlert()
        alert.messageText = "管理员密码"
        alert.informativeText = "用于批量终止需要管理员权限的进程。"
        alert.accessoryView = accessory
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "清除")
        alert.addButton(withTitle: "取消")

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            let password = secureField.stringValue
            guard !password.isEmpty else {
                setPasswordStatus("密码为空，未保存。")
                return
            }
            do {
                try passwordStore.save(password)
                setPasswordStatus("管理员密码已保存。")
                logger.info("ui.password.saved", metadata: ["store": "binary_file"])
            } catch {
                showError("保存密码失败", detail: error.localizedDescription)
                logger.error("ui.password.save_failed", metadata: ["error": error.localizedDescription])
            }
        case .alertSecondButtonReturn:
            do {
                try passwordStore.delete()
                setPasswordStatus("管理员密码已清除。")
                logger.info("ui.password.deleted", metadata: ["store": "binary_file"])
            } catch {
                showError("清除密码失败", detail: error.localizedDescription)
                logger.error("ui.password.delete_failed", metadata: ["error": error.localizedDescription])
            }
        default:
            logger.info("ui.password.cancelled", metadata: [:])
        }
    }

    private func setPasswordStatus(_ message: String) {
        statusLabel.stringValue = message
        portStatusLabel.stringValue = message
    }

    @objc private func selectAllProcesses() {
        guard !usages.isEmpty else {
            statusLabel.stringValue = "当前没有可选择的进程。"
            return
        }
        tableView.selectAll(nil)
        statusLabel.stringValue = "已选择全部 \(usages.count) 条占用记录。"
    }

    @objc private func terminateSelected() {
        let selectedRows = tableView.selectedRowIndexes
        guard !selectedRows.isEmpty else {
            statusLabel.stringValue = "请先选择要终止的进程。"
            return
        }

        let selectedUsages = selectedRows.compactMap { $0 < usages.count ? usages[$0] : nil }
        let uniqueProcesses = Dictionary(grouping: selectedUsages, by: \.pid).compactMap { $0.value.first }
        guard confirmTermination(for: uniqueProcesses) else {
            logger.info("ui.kill.cancelled", metadata: ["process_count": "\(uniqueProcesses.count)"])
            return
        }

        var failures: [String] = []
        for usage in uniqueProcesses {
            do {
                try killer.terminate(pid: usage.pid, owner: usage.user, processName: usage.processName)
            } catch {
                failures.append("\(usage.processName) (\(usage.pid)): \(error.localizedDescription)")
                logger.error("ui.kill.failed", metadata: [
                    "pid": "\(usage.pid)",
                    "process": usage.processName,
                    "error": error.localizedDescription
                ])
            }
        }

        if !failures.isEmpty {
            showError("终止失败", detail: failures.joined(separator: "\n"))
        }

        if !lastTargets.isEmpty {
            scan(urls: lastTargets)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === portInputField, commandSelector == #selector(NSResponder.insertNewline(_:)) else {
            return false
        }

        scanPortsFromInput()
        return true
    }

    @objc private func scanPortsFromInput() {
        performPortScan(cancelPendingRescan: true)
    }

    private func performPortScan(cancelPendingRescan: Bool) {
        if cancelPendingRescan {
            pendingPortRescan?.cancel()
            pendingPortRescan = nil
        }

        let input = portInputField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let ports = try portInputParser.parse(input)
            lastPortInput = input
            lastPorts = ports
            portStatusLabel.stringValue = "扫描中：\(ports.map(String.init).joined(separator: ", "))"
            logger.info("ui.ports.scan.requested", metadata: ["input": input, "port_count": "\(ports.count)"])

            let listeners = try portScanner.scan(ports: ports)
            portRows = makePortRows(ports: ports, listeners: listeners)
            reloadTable(portTableView, rowCount: portRows.count, logEvent: "ui.ports.table.layout")
            portHistoryStore.record(input)
            reloadPortHistoryButtons(selecting: input)

            let listenedPorts = Set(listeners.map(\.port)).count
            portStatusLabel.stringValue = listeners.isEmpty
                ? "这些端口当前未被监听。"
                : "发现 \(listeners.count) 个监听进程，覆盖 \(listenedPorts) 个端口。"
            logger.info("ui.ports.scan.rendered", metadata: [
                "listener_count": "\(listeners.count)",
                "row_count": "\(portRows.count)"
            ])
        } catch {
            showError("端口扫描失败", detail: error.localizedDescription)
            portStatusLabel.stringValue = "端口扫描失败：\(error.localizedDescription)"
            logger.error("ui.ports.scan.failed", metadata: ["error": error.localizedDescription])
        }
    }

    @objc private func rescanPorts() {
        if !lastPortInput.isEmpty {
            portInputField.stringValue = lastPortInput
            performPortScan(cancelPendingRescan: false)
        } else if !lastPorts.isEmpty {
            portInputField.stringValue = lastPorts.map(String.init).joined(separator: ",")
            performPortScan(cancelPendingRescan: false)
        } else {
            portStatusLabel.stringValue = "没有可重新扫描的端口。"
        }
    }

    @objc private func terminateSelectedPortProcesses() {
        let selectedRows = portTableView.selectedRowIndexes
        guard !selectedRows.isEmpty else {
            portStatusLabel.stringValue = "请先选择要终止的监听进程。"
            return
        }

        let selectedListeners = selectedRows.compactMap { index -> PortListeningProcess? in
            guard index < portRows.count else { return nil }
            return portRows[index].listener
        }
        let uniqueProcesses = Dictionary(grouping: selectedListeners, by: \.pid).compactMap { $0.value.first }
        guard !uniqueProcesses.isEmpty else {
            portStatusLabel.stringValue = "选中的端口当前没有监听进程。"
            return
        }
        guard confirmPortTermination(for: uniqueProcesses) else {
            logger.info("ui.ports.kill.cancelled", metadata: ["process_count": "\(uniqueProcesses.count)"])
            return
        }

        var failures: [String] = []
        for listener in uniqueProcesses {
            do {
                try killer.terminate(pid: listener.pid, owner: listener.user, processName: listener.processName)
            } catch {
                failures.append("\(listener.processName) (\(listener.pid)) - port \(listener.port): \(error.localizedDescription)")
                logger.error("ui.ports.kill.failed", metadata: [
                    "pid": "\(listener.pid)",
                    "process": listener.processName,
                    "port": "\(listener.port)",
                    "error": error.localizedDescription
                ])
            }
        }

        if !failures.isEmpty {
            showError("终止失败", detail: failures.joined(separator: "\n"))
        }

        schedulePortRescanAfterTermination(processCount: uniqueProcesses.count, failureCount: failures.count)
    }

    private func schedulePortRescanAfterTermination(processCount: Int, failureCount: Int) {
        pendingPortRescan?.cancel()

        portStatusLabel.stringValue = failureCount == 0
            ? "已发送终止信号给 \(processCount) 个监听进程，正在刷新端口状态..."
            : "已尝试终止 \(processCount) 个监听进程，失败 \(failureCount) 个，正在刷新端口状态..."

        let rescan = DispatchWorkItem { [weak self] in
            self?.pendingPortRescan = nil
            self?.rescanPorts()
        }
        pendingPortRescan = rescan

        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(500), execute: rescan)
    }

    @objc private func portHistorySelected(_ sender: PortHistoryButton) {
        portInputField.stringValue = sender.portInput
        window?.makeFirstResponder(portInputField)
    }

    @objc private func deletePortHistory(_ sender: PortHistoryButton) {
        let input = sender.portInput
        portHistoryStore.remove(input)
        reloadPortHistoryButtons()
        portStatusLabel.stringValue = "已删除历史记录：\(input)"
    }

    @objc private func revealLog() {
        if !FileManager.default.fileExists(atPath: FileUnlockLogger.defaultLogURL.path) {
            let bootstrapLine = "\(ISO8601DateFormatter().string(from: Date())) [INFO] log.created version=\(appDisplayVersion)\n"
            try? FileManager.default.createDirectory(
                at: FileUnlockLogger.defaultLogURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? bootstrapLine.write(to: FileUnlockLogger.defaultLogURL, atomically: true, encoding: .utf8)
        }
        NSWorkspace.shared.activateFileViewerSelecting([FileUnlockLogger.defaultLogURL])
    }

    private func makePortRows(ports: [Int], listeners: [PortListeningProcess]) -> [PortStatusRow] {
        let listenersByPort = Dictionary(grouping: listeners, by: \.port)
        return ports.flatMap { port -> [PortStatusRow] in
            let portListeners = listenersByPort[port] ?? []
            guard !portListeners.isEmpty else {
                return [PortStatusRow(port: port, listener: nil)]
            }
            return portListeners.map { PortStatusRow(port: port, listener: $0) }
        }
    }

    private func reloadPortHistoryButtons(selecting selectedInput: String? = nil) {
        portHistoryStack.arrangedSubviews.forEach {
            portHistoryStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        let history = portHistoryStore.load()
        guard !history.isEmpty else {
            let emptyLabel = NSTextField(labelWithString: "暂无历史记录")
            emptyLabel.textColor = .secondaryLabelColor
            portHistoryStack.addArrangedSubview(emptyLabel)
            return
        }

        for input in history {
            let itemStack = NSStackView()
            itemStack.orientation = .horizontal
            itemStack.alignment = .centerY
            itemStack.spacing = 2

            let selectButton = PortHistoryButton(portInput: input)
            selectButton.title = input
            selectButton.bezelStyle = selectedInput == input ? .rounded : .recessed
            selectButton.target = self
            selectButton.action = #selector(portHistorySelected(_:))
            selectButton.toolTip = "选择历史端口：\(input)"
            selectButton.lineBreakMode = .byTruncatingTail
            selectButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            let deleteButton = PortHistoryButton(portInput: input)
            deleteButton.image = NSImage(systemSymbolName: "xmark.circle", accessibilityDescription: "删除")
            deleteButton.imagePosition = .imageOnly
            deleteButton.bezelStyle = .texturedRounded
            deleteButton.target = self
            deleteButton.action = #selector(deletePortHistory(_:))
            deleteButton.toolTip = "删除历史端口：\(input)"
            NSLayoutConstraint.activate([
                deleteButton.widthAnchor.constraint(equalToConstant: 28),
                deleteButton.heightAnchor.constraint(equalToConstant: 24)
            ])

            itemStack.addArrangedSubview(selectButton)
            itemStack.addArrangedSubview(deleteButton)
            portHistoryStack.addArrangedSubview(itemStack)
        }
    }

    @objc private func themeChanged(_ sender: NSPopUpButton) {
        switch sender.indexOfSelectedItem {
        case 1:
            NSApp.appearance = NSAppearance(named: .aqua)
            logger.info("ui.theme.changed", metadata: ["theme": "light"])
        case 2:
            NSApp.appearance = NSAppearance(named: .darkAqua)
            logger.info("ui.theme.changed", metadata: ["theme": "dark"])
        default:
            NSApp.appearance = nil
            logger.info("ui.theme.changed", metadata: ["theme": "system"])
        }
    }

    @objc private func accentChanged(_ sender: NSPopUpButton) {
        switch sender.indexOfSelectedItem {
        case 1:
            accentColor = .systemBlue
        case 2:
            accentColor = .systemGreen
        case 3:
            accentColor = .systemOrange
        default:
            accentColor = .controlAccentColor
        }
        iconButtons.forEach { $0.contentTintColor = accentColor }
        logger.info("ui.accent.changed", metadata: ["index": "\(sender.indexOfSelectedItem)"])
    }

    private func confirmTermination(for usages: [OpenFileUsage]) -> Bool {
        let names = usages.map { "\($0.processName) (\($0.pid))" }.joined(separator: "\n")
        let alert = NSAlert()
        alert.messageText = "确认终止这些进程？"
        alert.informativeText = names
        alert.alertStyle = .warning
        alert.addButton(withTitle: "终止")
        alert.addButton(withTitle: "取消")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func confirmPortTermination(for listeners: [PortListeningProcess]) -> Bool {
        let names = listeners
            .map { "\($0.processName) (\($0.pid)) - port \($0.port)" }
            .joined(separator: "\n")
        let alert = NSAlert()
        alert.messageText = "确认终止这些端口监听进程？"
        alert.informativeText = names
        alert.alertStyle = .warning
        alert.addButton(withTitle: "终止")
        alert.addButton(withTitle: "取消")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func showError(_ title: String, detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.alertStyle = .critical
        alert.runModal()
    }
}

private struct PortStatusRow {
    let port: Int
    let listener: PortListeningProcess?
}

private final class PortHistoryButton: NSButton {
    let portInput: String

    init(portInput: String) {
        self.portInput = portInput
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private final class PortHistoryStore {
    private let key = "kill_ports.history"
    private let limit = 20
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> [String] {
        defaults.stringArray(forKey: key) ?? []
    }

    func record(_ input: String) {
        let normalized = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return }

        var history = load().filter { $0 != normalized }
        history.insert(normalized, at: 0)
        if history.count > limit {
            history = Array(history.prefix(limit))
        }
        defaults.set(history, forKey: key)
    }

    func remove(_ input: String) {
        let normalized = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return }
        defaults.set(load().filter { $0 != normalized }, forKey: key)
    }
}

private final class GlobalHotKey: @unchecked Sendable {
    private let keyCode: UInt32
    private let modifiers: UInt32
    private let action: @Sendable () -> Void
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?

    init(keyCode: UInt32, modifiers: UInt32, action: @escaping @Sendable () -> Void) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.action = action
    }

    func register() throws {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let event, let userData else { return noErr }

                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr, hotKeyID.signature == GlobalHotKey.signature else {
                    return noErr
                }

                let hotKey = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async(execute: hotKey.action)
                return noErr
            },
            1,
            &eventSpec,
            selfPointer,
            &eventHandlerRef
        )
        guard installStatus == noErr else {
            throw GlobalHotKeyError.registrationFailed(installStatus)
        }

        let hotKeyID = EventHotKeyID(signature: Self.signature, id: 1)
        let registerStatus = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        guard registerStatus == noErr else {
            if let eventHandlerRef {
                RemoveEventHandler(eventHandlerRef)
                self.eventHandlerRef = nil
            }
            throw GlobalHotKeyError.registrationFailed(registerStatus)
        }
    }

    deinit {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
    }

    private static let signature: OSType = 0x554D4B50
}

private enum GlobalHotKeyError: LocalizedError {
    case registrationFailed(OSStatus)

    var errorDescription: String? {
        switch self {
        case let .registrationFailed(status):
            return "Global hotkey registration failed with status \(status)."
        }
    }
}

private extension NSTabViewItem {
    convenience init(identifier: String, label: String, view: NSView) {
        self.init(identifier: identifier)
        self.label = label
        self.view = view
    }
}

final class ControlClickTableView: NSTableView {
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            let clickedRow = row(at: convert(event.locationInWindow, from: nil))
            if clickedRow >= 0 {
                if selectedRowIndexes.contains(clickedRow) {
                    deselectRow(clickedRow)
                } else {
                    selectRowIndexes(IndexSet(integer: clickedRow), byExtendingSelection: true)
                }
                return
            }
        }

        super.mouseDown(with: event)
    }
}

final class AdministratorPasswordStore {
    private let fileManager: FileManager
    private let passwordFileURL: URL
    private let magic = Data([0x55, 0x4C, 0x4D, 0x50, 0x57, 0x31, 0x00])
    private let mask = Array("unlock-ji-admin-password-store".utf8)

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
        let baseURL = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        self.passwordFileURL = baseURL
            .appendingPathComponent("UnlockJi", isDirectory: true)
            .appendingPathComponent("administrator-password.bin", isDirectory: false)
    }

    func hasPassword() -> Bool {
        loadPassword() != nil
    }

    func loadPassword() -> String? {
        guard let data = try? Data(contentsOf: passwordFileURL), data.starts(with: magic) else {
            return nil
        }
        let encoded = data.dropFirst(magic.count)
        let decoded = encoded.enumerated().map { index, byte in
            byte ^ mask[index % mask.count] ^ UInt8(index & 0xFF)
        }
        return String(bytes: decoded, encoding: .utf8)
    }

    func save(_ password: String) throws {
        let directory = passwordFileURL.deletingLastPathComponent()
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        let encoded = password.utf8.enumerated().map { index, byte in
            byte ^ mask[index % mask.count] ^ UInt8(index & 0xFF)
        }
        var data = magic
        data.append(contentsOf: encoded)
        try data.write(to: passwordFileURL, options: [.atomic])
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: passwordFileURL.path)
    }

    func delete() throws {
        guard fileManager.fileExists(atPath: passwordFileURL.path) else {
            return
        }
        try fileManager.removeItem(at: passwordFileURL)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()

# Kill Ports

## Scope

`Kill Ports` is a new AppKit tab in Unlock 纪 for checking TCP listening ports and terminating the processes that own those listeners.

The current app target is macOS-only (`Package.swift` declares `.macOS(.v13)` and the UI is AppKit). The implementation uses macOS tools and APIs:

- Port discovery: `/usr/sbin/lsof`
- Process termination: `/bin/kill`, `/usr/bin/sudo`, or AppleScript administrator authorization
- Global shortcut: Carbon `RegisterEventHotKey`
- History persistence: `UserDefaults`

Windows is not supported by this application target. A Windows port would need a separate UI/runtime and different discovery/kill commands, such as `netstat` or PowerShell plus `taskkill`.

## Key Files

- `Sources/UnlockMeCore/PortScanner.swift`
  - `PortInputParser`: parses single ports, comma-separated lists, and ranges.
  - `PortScanCommandBuilder`: builds the macOS `lsof` TCP LISTEN command.
  - `PortLsofRecordParser`: converts `lsof -F` records to typed listener records.
  - `PortListenerScanner`: executes scans and deduplicates results.
- `Sources/UnlockMeApp/main.swift`
  - Adds the `NSTabView` container.
  - Keeps the original file unlock UI in `Unlock Files`.
  - Adds the `Kill Ports` tab UI and actions.
  - Registers `Shift + Option + P` to focus the `Kill Ports` tab.
  - Stores and manages LRU port input history.
- `Tests/UnlockMeCoreTests/PortScannerTests.swift`
  - Covers port input parsing, invalid input, `lsof` command construction, and `lsof -F` parsing.

## User Flow

1. Open the app normally, or press `Shift + Option + P` while the app is running.
2. The app activates, opens the main window, switches to `Kill Ports`, and focuses the port input.
3. Enter a port expression:
   - `3000`
   - `3000,5173`
   - `3000,5000-5010`
4. Press Enter or click the scan button.
5. The table shows every requested port with either `监听中` or `未监听`.
6. Select listening rows and click the kill button.
7. Confirm termination. The app re-scans after attempting to kill the selected processes.

## Input History

History is stored in `UserDefaults` under `kill_ports.history`.

Rules:

- Successful scan input is recorded.
- Most recently used input moves to the top.
- Duplicate input is collapsed.
- Maximum retained entries: 20.
- The history popup can quickly fill the input field.
- The delete button removes the selected history item, or the current input if no history item is selected.

## Data Flow

```mermaid
flowchart TD
    A[User enters port input] --> B[PortInputParser]
    B --> C[Validated sorted ports]
    C --> D[PortListenerScanner]
    D --> E[PortScanCommandBuilder]
    E --> F[/usr/sbin/lsof]
    F --> G[PortLsofRecordParser]
    G --> H[PortListeningProcess records]
    H --> I[PortStatusRow table rows]
    I --> J[Kill Ports table]
    C --> K[PortHistoryStore]
    K --> L[UserDefaults LRU 20]
```

## Kill Sequence

```mermaid
sequenceDiagram
    participant User
    participant UI as Kill Ports Tab
    participant Killer as ProcessKiller
    participant OS as macOS

    User->>UI: Select listening rows and click kill
    UI->>UI: Deduplicate selected PIDs
    UI->>User: Confirm termination
    User-->>UI: Confirm
    UI->>Killer: terminate(pid, owner, processName)
    alt Current user owns process
        Killer->>OS: /bin/kill -TERM pid
    else Admin password configured
        Killer->>OS: sudo -S /bin/kill -TERM pid
    else Authorization required
        Killer->>OS: osascript with administrator privileges
    end
    OS-->>Killer: exit code
    Killer-->>UI: success or error
    UI->>UI: Re-scan last port input
```

## Data Model

```mermaid
erDiagram
    PORT_INPUT {
        string rawInput
        int[] parsedPorts
    }

    PORT_LISTENING_PROCESS {
        int pid
        string processName
        string user
        int port
        string networkProtocol
        string address
    }

    PORT_STATUS_ROW {
        int port
        string state
        optional listener
    }

    HISTORY {
        string[] recentInputs
        int limit
    }

    PORT_INPUT ||--o{ PORT_STATUS_ROW : renders
    PORT_LISTENING_PROCESS ||--o{ PORT_STATUS_ROW : populates
    PORT_INPUT ||--o{ HISTORY : records
```

## Architecture

```mermaid
flowchart LR
    subgraph App["UnlockMeApp"]
        A[UnlockWindowController]
        B[PortHistoryStore]
        C[GlobalHotKey]
    end

    subgraph Core["UnlockMeCore"]
        D[PortInputParser]
        E[PortListenerScanner]
        F[PortScanCommandBuilder]
        G[PortLsofRecordParser]
        H[ProcessKiller]
    end

    subgraph System["macOS"]
        I[lsof]
        J[kill sudo osascript]
        K[UserDefaults]
        L[Carbon HotKey]
    end

    C --> L
    A --> D
    A --> E
    E --> F
    F --> I
    E --> G
    A --> H
    H --> J
    A --> B
    B --> K
```

## Review Notes

- The feature reuses the existing `ProcessKiller` path, so process termination behavior stays consistent with the file unlock tab.
- The scan path is isolated in `UnlockMeCore` and covered by unit tests.
- The UI displays non-listening requested ports explicitly instead of omitting them.
- The global hotkey handler cleans up its Carbon event handler if hotkey registration fails.
- No new dependencies were added.

## Verification

Ran:

```bash
swift test
```

Result: 12 tests passed.

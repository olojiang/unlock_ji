# Unlock 纪

macOS AppKit utility for finding and terminating processes that keep files, folders, or TCP ports locked.

## Build and Install

```bash
./update_app.sh
```

The update script increments the local build number, builds and signs `dist/Unlock 纪.app`, removes the old `/Applications/Unlock Me.app` install if present, installs `/Applications/Unlock 纪.app`, registers Finder Services, verifies the code signature, and launches the app.

## Docs

- Usage: `local_docs/unlock_me_usage.md`
- Design: `local_docs/unlock_me_plan.md`
- Kill Ports: `local_docs/kill_ports.md`

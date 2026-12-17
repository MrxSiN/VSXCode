# VSXCode

**Familiar by design. Native by architecture.**

VSXCode aims to be a native, privacy-first, VS Code-compatible editor whose first-party code is written in
[XAX](https://github.com/MrxSiN/XAX). This repository is at its first vertical slice: a native Windows text editor
built from an XAX semantic graph. It is not yet a VS Code replacement. See
[IMPLEMENTATION_STATUS.md](IMPLEMENTATION_STATUS.md) for what works, what has been verified, and what is missing.

## What works today (Windows x86-64)

- A native window and message loop, rendered with GDI on the CPU into an off-screen frame; no GPU is required.
- Open a file from the command line, edit it, and save with **Ctrl+S**. A path that does not exist opens as a new
  file and is created when you save.
- Typing, Enter, Tab (four spaces), Backspace, Delete, the arrow keys, Home and End, and mouse-wheel scrolling.
- Ctrl+Left/Right by word, Ctrl+Home/End, PageUp/PageDown; Ctrl+Backspace and Ctrl+Delete delete a word.
- Selection with Shift plus any of those keys, click, Shift+click, drag, double-click (word) and triple-click (line);
  **Ctrl+A**.
- **Ctrl+C**, **Ctrl+X** and **Ctrl+V** through the system clipboard; with nothing selected they copy or cut the
  whole line, and pasting it inserts it above the caret's line.
- **Ctrl+F** find: type to search, **Enter**/**F3** next, **Shift+Enter**/**Shift+F3** previous, **Esc** to close;
  **Alt+C** match case, **Alt+W** whole word.
  **Ctrl+H** adds Replace: **Tab** switches fields, **Enter** replaces one, **Ctrl+Alt+Enter** replaces all.
- **Ctrl+Z** undo and **Ctrl+Y** / **Ctrl+Shift+Z** redo; typing undoes a word at a time, and undoing back
  to the saved text marks the file unmodified.
- Saves are atomic: VSXCode writes `<file>.vsxcode-recovery`, then moves it over the file.
- Closing with unsaved changes keeps the original file and leaves `<file>.vsxcode-recovery`.
- CRLF files keep CRLF line endings.
- Files of 8 MiB or more, and files that cannot be read, open read-only, so VSXCode never truncates them.
- No network code. The executable imports only `kernel32`, `user32` and `gdi32` (verified by the tests).

## Build

You need PowerShell 7 and an [XAX](https://github.com/MrxSiN/XAX) checkout at the commit pinned in
[xax-toolchain.json](xax-toolchain.json). By default the build looks for a sibling folder named `XAX`.

```powershell
./build.ps1                      # or: ./build.ps1 -XaxRoot <path to XAX>
./build/vsxcode.exe <file>
```

The build replays [src/vsxcode.batch](src/vsxcode.batch) through XAX's native transaction interface
(`xaxc edit`), verifies the graph, then resolves it and builds `build/vsxcode.exe`. Output is reproducible: the same
batch and pinned seed always give the same executable.

## Test

```powershell
./tests/run-tests.ps1            # exit code = number of failures
./benchmarks/startup.ps1         # baseline startup and memory
./benchmarks/keystroke-latency.ps1   # key-to-frame latency, small and 7.2 MB documents
```

## Documents

| Document | Contents |
|---|---|
| [ARCHITECTURE.md](ARCHITECTURE.md) | How the editor is built: functions, memory layout, the event loop |
| [IMPLEMENTATION_STATUS.md](IMPLEMENTATION_STATUS.md) | Verified state, evidence, known gaps, next steps |
| [PRIVACY.md](PRIVACY.md) | The zero-telemetry policy and how it is checked |
| [SECURITY.md](SECURITY.md) | How to report a vulnerability; current attack surface |
| [FEATURE_MATRIX.json](FEATURE_MATRIX.json) | Feature-by-feature parity status against VSCodium |
| [UPSTREAM_LOCK.json](UPSTREAM_LOCK.json) | Pinned reference projects |
| [DEPENDENCY_LEDGER.json](DEPENDENCY_LEDGER.json) | Everything the product and its build depend on |

VSXCode is an independent project. It is not affiliated with or endorsed by Microsoft, VSCodium, Zed Industries or
RSCode.

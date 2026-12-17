# Privacy

VSXCode collects nothing. It has no telemetry, analytics, crash reporting, experiments, identifiers or remote
configuration, and none can be switched on. This is a release-blocking rule, not a setting.

## What the current build does on the network

Nothing. The executable contains no networking code:

- Its import table names only `kernel32.dll`, `user32.dll` and `gdi32.dll`. It does not import `LoadLibrary` or
  `GetProcAddress`, so it cannot load a networking library later.
- It contains no URLs.
- It writes only the document you opened and that document's `.vsxcode-recovery` file, in the same folder. It keeps
  no logs, history, caches or settings. The one exception is opt-in: if, and only if, you set the environment
  variable `VSXCODE_LATENCY_LOG` to a file path, it writes keystroke timings there on exit (numbers only, no text or
  key identities).
- It reads the clipboard only when you press Ctrl+V and writes it only when you press Ctrl+C or Ctrl+X. It
  reads the clipboard's sequence number to recognise a line it copied itself. Undo history
  lives in memory and is discarded on exit.

## How this is checked

`tests/run-tests.ps1` checks the following on every run:

| Check | Method | Scope |
|---|---|---|
| `privacy.imports-allowlist` | Parses the PE import directory; fails on any DLL outside the allowlist | Static, whole image |
| `privacy.scanner-positive-control` | The same parser must find `ws2_32.dll` in `curl.exe` | Proves the scanner sees network imports |
| `privacy.no-dynamic-loading-or-urls` | Searches the image for `LoadLibrary`, `GetProcAddress`, `ws2_32`, `winhttp`, `wininet`, `http://` and `https://` | Static, whole image |
| `privacy.no-sockets-during-session` | Samples the TCP and UDP tables for sockets owned by the process 20 times while it edits and saves | Runtime, socket ownership |

Limits: the runtime check samples the socket tables; it is not a packet capture. A process-tree packet capture
(pktmon or ETW, covering DNS, IPv4 and IPv6) with a positive-control fixture is required before any release and is
not done yet. The checks cover Windows x86-64 only.

## Future network features

Later features such as extension search, update checks, Git remotes and AI providers will run only when you start
them or turn them on. Each will name its destination, send no identifiers, and appear in a network destination
inventory in this file. Extensions will run without network access unless you grant it. None of this exists yet.

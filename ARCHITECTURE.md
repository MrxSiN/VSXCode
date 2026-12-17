# Architecture

This document describes the code that exists. The target architecture (workbench, extension host, JS runtime and so
on) is in the project brief and [IMPLEMENTATION_STATUS.md](IMPLEMENTATION_STATUS.md); it is not built yet.

## Source and build

The source of truth is an XAX semantic graph. [src/vsxcode.batch](src/vsxcode.batch) is the native-workspace
transaction that installs that graph on XAX's pinned Windows base request (`compiler/integration/windows_helpers/hash_request.xax`,
root `7afd44ec…`). The batch defines Win32 foreign declarations (`object 6`), one heap-view region type (`object 4`)
and the editor's functions, then replaces the base request's entry (`F1`) with `@vsxcode_main`.

`build.ps1` runs `xaxc edit` → `verify` → `resolve` → `build`. The verifier enforces typing, linear resource flow
(the OS token, memory tokens and the view region), and checked memory bounds before any code is generated.

To change the program, use XAX's native workspace (`docs/09_AI_PROTOCOL.md` §16 in XAX): view a function with
`xaxc edit build/vsxcode.xax <selector>`, send a batch against that root, verify the candidate, then append the
batch to `src/vsxcode.batch` or regenerate it. The first version of the batch was numbered by a private authoring
aid that is not part of the repository; the batch itself is the reviewable source.

## Process and event loop

One process, one thread, one window. The window is a system `STATIC` control (XAX has no proven WndProc callback
path yet). `@vsxcode_main`:

1. Allocates one 14.4 MiB zero-filled heap view (`VirtualAlloc`) that holds all state.
2. Detaches the console (`FreeConsole`), because XAX's PE target always emits the console subsystem.
3. Reads the path from the command line (`@parse_cmd`), loads the file (`@load`, `@normalize_eol`) and creates the
   window.
4. Loops: drains `PeekMessageA` (with `TranslateMessage` and `DispatchMessageA`), routes `WM_CHAR`, `WM_KEYDOWN`,
   `WM_MOUSEWHEEL` and `WM_PAINT` to handlers, repaints when dirty, then blocks in `MsgWaitForMultipleObjects` (500 ms
   timeout). An idle editor uses no CPU.
5. When the window is gone, writes a recovery file if there are unsaved changes, frees the view and exits.

`@sync_title` runs before `@render` because a Static control repaints itself synchronously inside `SetWindowText`.

## Functions

| Function | Responsibility |
|---|---|
| `vsxcode_main` | Startup, the event loop, shutdown and hot-exit recovery |
| `parse_cmd` | First command-line argument, quoted or not, as the document path; derives the recovery path |
| `load` | Opens the document. Missing → new document; unreadable or ≥ 8 MiB → read-only |
| `normalize_eol` | Converts CRLF pairs to LF in the buffer and records that the file used CRLF |
| `on_char`, `key_down`, `wheel` | Input handling |
| `insert`, `delete_at`, `set_caret`, `touched` | Buffer edits and change flags |
| `line_start`, `line_end`, `caret_line`, `seek_line` | Line arithmetic over the byte buffer |
| `save`, `write_recovery`, `write_body`, `write_span` | Atomic save: write the recovery file, then `MoveFileExA(REPLACE_EXISTING, WRITE_THROUGH)` |
| `sync_title`, `render` | Title state, then background, visible lines and the caret |

## Memory layout (byte offsets in the heap view)

| Offset | Size | Contents |
|---:|---:|---|
| 0 | 48 | `MSG` |
| 64 | 16 | `RECT` (client area) |
| 96 | 4 | Bytes transferred by `ReadFile`/`WriteFile` |
| 128 | 4 each | Length, caret, dirty, modified (140), scroll top (144), reveal caret (148), read-only (152), has path (156), path offset (160), shown title (172), wanted title (176), CRLF (180) |
| 256–480 | — | Window class, the four titles, the recovery suffix, `"\r\n"` |
| 576 | 60 | `TEXTMETRICA` |
| 1024 | 2048 | Copy of the command line; the path is a slice of it |
| 3200 | 4096 | Recovery path |
| 8192 | 8 MiB | Document bytes, LF line endings |

The text buffer is a flat array: an edit moves the tail with `RtlMoveMemory`, so each keystroke costs O(n), and
reveal-caret counts lines from the start. That is fine for small files and is the first thing the text engine
milestone replaces (a rope or piece tree with snapshots).

## Limits of this slice

Text is single-byte (Latin-1 through the ANSI APIs). There is no UTF-8 or UTF-16, IME, bidi, grapheme handling,
selection, clipboard, undo, horizontal scrolling, or "sticky" desired column on Up/Down. Painting draws straight to
the window DC with no double buffering, so it can flicker. Untitled documents cannot be saved, because there is no
Save As dialog. The full list is in [FEATURE_MATRIX.json](FEATURE_MATRIX.json).

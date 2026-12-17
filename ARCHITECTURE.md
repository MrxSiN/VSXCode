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
   the left-button mouse messages, `WM_MOUSEWHEEL` and `WM_PAINT` to handlers (Shift and Ctrl come from `GetKeyState`), repaints when dirty, then blocks in `MsgWaitForMultipleObjects` (500 ms
   timeout). An idle editor uses no CPU.
5. When the window is gone, writes a recovery file if there are unsaved changes, frees the view and exits.

`@sync_title` runs before `@render` because a Static control repaints itself synchronously inside `SetWindowText`.

## Functions

| Function | Responsibility |
|---|---|
| `vsxcode_main` | Startup, the event loop, shutdown and hot-exit recovery |
| `parse_cmd` | First command-line argument, quoted or not, as the document path; derives the recovery path |
| `load` | Opens the document. Missing → new document; unreadable or ≥ 8 MiB → read-only |
| `normalize_eol` | Converts CRLF pairs to LF in a byte range (the loaded file or pasted text) |
| `on_char`, `key_down`, `wheel` | Keyboard input, Ctrl shortcuts and scrolling |
| `mouse_down`, `mouse_move`, `pos_from_point` | Click, Shift+click, drag, double-click (word) and triple-click (line) selection; maps a client point to a position |
| `char_class`, `run_start`, `run_end`, `word_left`, `word_right`, `select_word` | Word boundaries: newline, spaces, word characters (letters, digits, `_`, bytes ≥ 128) and other punctuation |
| `set_sel`, `sel_lo`, `sel_hi` | Caret and anchor; the desired column for Up/Down |
| `begin_action`, `log_record`, `edit_insert`, `edit_delete`, `undo`, `redo` | Recorded edits and the undo and redo stacks |
| `raw_insert`, `raw_delete`, `view_copy`, `touched` | Unrecorded buffer moves and change flags |
| `delete_selection`, `type_bytes` | Replace the selection with typed or pasted bytes |
| `copy_sel`, `copy_out`, `count_lf`, `paste`, `open_clip`, `line_hi` | `CF_TEXT` clipboard: copy in the document's line endings (the whole line when nothing is selected), paste with CRLF folded to LF; `OpenClipboard` is retried for up to about 100 ms |
| `lat_init`, `lat_mark`, `lat_frame`, `lat_dump` | Opt-in keystroke latency recording (see below) |
| `open_find`, `open_replace`, `find_char`, `find_toggle`, `find_run`, `find_scan`, `match_at`, `count_matches`, `replace_one`, `replace_all`, `compose_bar`, `compose_repl`, `utoa`, `draw_find` | Find and replace bar (see below) |
| `mark_state` | Modified flag and title from the document state id versus the saved one |
| `line_start`, `line_end`, `caret_line`, `seek_line`, `seek_fwd`, `back_nl`, `count_lf` | Line arithmetic over the byte buffer, using the line cache |
| `save`, `write_recovery`, `write_body`, `write_span` | Atomic save: write the recovery file, then `MoveFileExA(REPLACE_EXISTING, WRITE_THROUGH)` |
| `sync_title`, `render` | Title state, then a memory-DC frame (background, selection, text, caret) copied with `BitBlt` |

## Memory layout (byte offsets in the heap view)

| Offset | Size | Contents |
|---:|---:|---|
| 0 | 48 | `MSG` |
| 64 | 16 | `RECT` (client area) |
| 96 | 4 | Bytes transferred by `ReadFile`/`WriteFile` |
| 128 | 4 each | Length, caret, dirty, modified (140), scroll top (144), reveal caret (148), read-only (152), has path (156), path offset (160), shown title (172), wanted title (176), CRLF (180), anchor (184), desired column (188), undo top (192), redo top (196), undo group (200), typing run (204), dragging (208), one-byte scratch (212), line height (216), character width (220) |
| 224 | 8 | Font handle |
| 232 | 4 each | Document state id, last issued state id (236), saved state id (240), clipboard sequence number of the last line copy (244), last click time (248), last click position (252) |
| 256–496 | — | Window class, the four titles, the recovery suffix, `"\r\n"`, four spaces (480), `"Consolas"` (488) |
| 576 | 60 | `TEXTMETRICA` |
| 640 | 8 | Find toggle labels `"Aa"`, `"ab"` (644) |
| 504 | 20 | `"VSXCODE_LATENCY_LOG"` |
| 528–575 | — | Find bar strings: `"Find: "`, `" of "` (536), `"No results"` (544), `"Find:    "` (556), `"Replace: "` (566) |
| 1024 | 2048 | Copy of the command line; the path is a slice of it |
| 3200 | 2176 | Recovery path (at most 2,065 bytes: the command line is capped at 2,048) |
| 5376 | 256 | Find query |
| 5600 | 16 | Digit scratch for the match count |
| 5632 | 512 | Find bar text |
| 6144 | 256 | Replacement |
| 6400 | 512 | Replace row text |
| 7296 | 32 | Latency state: pending counter value, counter frequency (7304), sample count (7312), enabled (7316), scratch (7320) |
| 7328 | 8 | Line cache: a line number and the offset where it starts (7332) |
| 7336 | 4 | Click count of the current multi-click (1–3) |
| 7340 | 4 each | Find bar open, query length (7344), match count (7348), current match index (7352), replacement length (7356), focus 0 find / 1 replace (7360), replace row shown (7364), match case (7368), whole word (7372) |
| 7424 | 768 | Latency output path |
| 8192 | 8 MiB | Document bytes, LF line endings |
| 8396800 | 3 MiB | Undo records |
| 11542528 | 2 MiB | Redo records |
| 13639680 | 1 MiB | Paste staging |
| 14688256 | 256 KiB | Latency samples (u32 microseconds, at most 65536) |

The text buffer is a flat array: an edit moves the tail with `RtlMoveMemory`, so each keystroke costs O(n) in bytes
moved. Measured at 7.2 MB this costs well under a millisecond (see IMPLEMENTATION_STATUS.md), so there is no piece tree.

Line numbers come from a one-entry line cache: a line number and the offset where that line starts. `caret_line` and
`seek_line` scan from whichever is nearer, the cache (forward or backward) or the document start, then store their
answer as the new cache. The caret and the first visible line are within a screen of each other, so each frame
scans only nearby text. An edit before the cached line's start resets the cache to line 0; edits at or after it
cannot move that start.

## Find

Ctrl+F opens a bar drawn into the frame at the top right: `Find: <query>`, a caret, and `k of n` or `No results`.
A selection within one line of up to 255 bytes becomes the query; otherwise the previous query is kept. While the
bar is open, characters edit the query and the search runs from the selection start (incremental), Enter or F3 goes
to the next match and Shift+Enter or Shift+F3 to the previous, both wrapping. Esc closes the bar and leaves the match
selected. Other keys are ignored and Ctrl shortcuts other than Ctrl+S do nothing; a click in the text closes the bar.
F3 and Shift+F3 also work with the bar closed. Matching is ASCII case-insensitive unless match case is on, and cannot
span lines. With the bar open, Alt+C toggles match case and Alt+W whole word; the event loop takes their
`WM_SYSCHAR` itself and does not dispatch it, so the system does not beep for a missing menu mnemonic. Whole word
rejects a match whose first character continues a word on its left, or whose last character continues one on its
right (the Ctrl+Left/Right word classes). The bar shows `Aa` and `ab`, highlighted when on; both settings stay until
toggled again. Each search
and each count is one pass over the document.

Ctrl+H opens the bar with a Replace row (focus in Replace when there is already a query). Ctrl+H and Backspace are
both `WM_CHAR` 8; the event loop reads Ctrl with `GetKeyState` and passes Ctrl+H to `on_char` as 264. Tab moves
between the fields. Enter in the Replace field replaces the selection if it is a match, then selects the next match;
Ctrl+Alt+Enter replaces every match left to right as one undo group. Both are refused on read-only documents.
Replace all makes one edit per match, so it moves the rest of the document once per match.

## Keystroke latency

When the environment variable `VSXCODE_LATENCY_LOG` names a file, the editor records, for each `WM_CHAR` or
`WM_KEYDOWN`, the time from taking it off the queue to the `BitBlt` of the next frame, using
`QueryPerformanceCounter`. If several keys arrive before one frame, the oldest is measured. A key that changes nothing
on screen is not recorded. On exit the samples are written to that file as little-endian u32 microseconds. Without
the variable nothing is recorded or written. [benchmarks/keystroke-latency.ps1](benchmarks/keystroke-latency.ps1)
drives the scenarios and reports percentiles.

## Edit history

Every edit goes through `edit_insert` or `edit_delete`, which append a record to the undo stack and clear redo. A
record is `[group, kind (1 insert, 2 delete), position, length, caret before, anchor before, state before, state after,
bytes…, record size]`; the trailing size lets the stack be walked from the top. Every edit gives the document a new
state id; undo and redo restore the record's before or after id, and the document is modified exactly when its id
differs from the id recorded at the last save. So undoing back to the saved text shows it clean, and closing then
writes no recovery file. `begin_action` starts a new group for every command except a run
of typed non-space characters, so one undo removes a typed word. Undo pops every record of the newest group, reverses
it and moves it to the redo stack; redo does the opposite. When a record would not fit, older history is dropped
rather than refusing the edit; an edit too large for the undo region is applied without history.

## Limits of this slice

Text is single-byte (Latin-1 through the ANSI APIs). There is no UTF-8 or UTF-16, IME, bidi, grapheme handling,
or horizontal scrolling. Double- and triple-clicks are detected from the message time and position, because the system
Static class has no `CS_DBLCLKS`. Pasted text of 1 MiB or more is ignored.
Untitled documents cannot be saved, because there is no Save As dialog. The full list is in [FEATURE_MATRIX.json](FEATURE_MATRIX.json).

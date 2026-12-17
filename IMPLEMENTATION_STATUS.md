# Implementation status

Dated sections are records. Add a new section for new work; do not rewrite old ones.

## 2026-12-18: M0 audit and the first native editor slice (Windows x86-64)

### Summary

VSXCode now builds from an XAX semantic graph into a 10,240-byte native PE that opens, edits and saves text files.
It covers the "first vertical slice" in the brief: window, input, open/edit/save, rendering, local-only operation,
with automated correctness and privacy tests. It is a plain-text editor, not a VS Code-equivalent workbench.
Everything from M3 onward has not started.

### Toolchain (EXECUTED)

| Item | Value |
|---|---|
| XAX commit | `b567cb1aa7486b229ecb723259e75e3a085200bd` (equal to `origin/main` on 2026-12-18) |
| Windows seed | release 0055, SHA-256 `1c4641974f24f5925d68a7f79194e3f662740844b2058ecc5163e8dc934b77b9`, matches `compiler/bootstrap/RELEASES` |
| Base request | `compiler/integration/windows_helpers/hash_request.xax`, root `7afd44ec…` |
| Toolchain probe | Rebuilding the existing XAX Pixel Engine GUI batch with seed 0055 gave exit 0 for edit, verify, resolve and build |

### Commands and results

| Command | Result |
|---|---|
| `./build.ps1` | exit 0; `build/vsxcode.exe` 10,240 bytes, SHA-256 `3BD3E87BCC50C332CBE6F7E04D0744D816F38A74A19E9D7265AF655AAC919608` |
| `./build.ps1`, run again | Same SHA-256. Earlier revisions were also reproducible across three builds |
| `./tests/run-tests.ps1` | exit 0, **17 passed, 0 failed** ([evidence/2026-12-18/test-results.json](evidence/2026-12-18/test-results.json)) |
| `./benchmarks/startup.ps1` | MEASURED, 30 runs after 3 warm-ups ([evidence/2026-12-18/startup-baseline.json](evidence/2026-12-18/startup-baseline.json)) |

Screenshot: [evidence/2026-12-18/m2-editor-window.png](evidence/2026-12-18/m2-editor-window.png).

### Baseline measurements (MEASURED, this build only)

| Metric | Median | p95 | Range |
|---|---:|---:|---:|
| Process start → top-level window exists | 472 ms | 495 ms | 440–501 ms |
| Private memory, idle, 88 KB document | 21.3 MiB | — | — |
| Working set, idle | 20.5 MiB | — | — |

Caveats: the time includes PowerShell `Start-Process` and console-host startup (the image is console-subsystem),
and it marks window creation, not first painted frame. Almost all private memory is the 14.4 MiB heap view committed up
front. **No competitor comparison was run.** VSCodium 1.143.17232 is installed on this machine, but the harness has to
separate its own overhead and measure first paint before a same-machine comparison would mean anything (NOT RUN).

### Privacy and security status

- Zero first-party telemetry: **verified for this build's scope** by import allowlist, a scanner positive control, a
  search for strings that would allow dynamic loading, and runtime socket sampling. A packet capture has **not** been done.
- Data safety: atomic save, a recovery file on close with unsaved changes, read-only mode for large or unreadable
  files. Each has a test.
- Open risks: device and UNC paths are accepted as given; the recovery file name is fixed per document.

### Decisions

1. **Static control + PeekMessage loop instead of a registered window class.** XAX has not demonstrated a 4-parameter
   `win64-c` callback (WndProc); polling is the only proven route (XAX Pixel Engine).
2. **One heap view holds all state.** Checked accesses give bounds safety; layout in [ARCHITECTURE.md](ARCHITECTURE.md).
3. **LF in memory, CRLF restored on save,** as VS Code does, so the caret cannot split a line ending. A test found
   that bug in the first version.
4. **Write a recovery file, then move it over the target** for saves and hot exit, never truncate-then-write.
5. **The batch is the committed source.** The first version was numbered by a private authoring aid that is not
   committed, because the repository's rule is XAX-only and an invented text format must not become the source.
   Later changes go through `xaxc edit` views and batches.
6. **`FreeConsole` at startup** until XAX can emit GUI-subsystem executables.

### Upstream XAX gaps found (filed later: see "Upstream issues filed" below)

| Gap | Evidence | Effect here |
|---|---|---|
| PE executables are always console subsystem | `compiler/reference/xax_pe.py:237`; built image has subsystem 3 | A console appears when VSXCode starts from Explorer |
| Seed 0055 does not elide borrowed-view returns on `call.direct` with 5 machine operands (the trigger is narrower; see below) | `NATIVE-CALL-ARITY` `[5, 2]` on `write_span`; the same signature with 4 operands builds | Helpers must take at most 4 machine arguments |
| No demonstrated WndProc-style callback | No GUI or callback example in the XAX repository at the pinned commit | No custom window class, so no proper paint, IME or accessibility handling |
| No UTF-16 or Unicode text facilities | Survey; `xax.text` has no encoding conversion | ANSI-only text and paths |

### Not done (by milestone)

- **M0:** Code - OSS command, settings and API inventory; `spec/` documents (parity, benchmark, extension API,
  privacy test); license decision (no LICENSE file: the owner must choose); trademark check of the name.
- **M1:** Linux x86-64 target; GPU path; accessibility (UIA); font shaping and Unicode; mixed-DPI handling; probes
  for threads, process spawning, IPC and sockets.
- **M2:** text engine (rope or piece tree, snapshots), undo/redo, selection, clipboard, UTF-8, syntax highlighting,
  large-file editing, latency instrumentation.
- **M3–M9:** not started (workbench, services, extension platform with an XAX JS engine and Node runtime, parity
  suites, competitive benchmarks, strict release).

### Next executable steps

1. Get the owner's go-ahead to file the four upstream XAX issues above; fix the subsystem flag upstream if it is small.
2. Text engine slice: piece table in the heap view with undo/redo and selection, plus clipboard (`OpenClipboard`,
   `CF_TEXT`). Add per-keystroke latency instrumentation before optimizing.
3. Double-buffered rendering (`CreateCompatibleDC` / `BitBlt`) to remove flicker, and Consolas through `CreateFontA`.
4. Benchmark harness v2: first-paint detection and a GUI-subsystem launch path, then same-machine baselines against
   VSCodium.

## 2026-12-18: Upstream issues filed

The four gaps above are filed in MrxSiN/XAX:

| Issue | Gap |
|---|---|
| [MrxSiN/XAX#444](https://github.com/MrxSiN/XAX/issues/444) | PE executables cannot choose the GUI subsystem |
| [MrxSiN/XAX#445](https://github.com/MrxSiN/XAX/issues/445) | `NATIVE-CALL-ARITY` on a five-operand call |
| [MrxSiN/XAX#446](https://github.com/MrxSiN/XAX/issues/446) | No window-procedure (`WNDPROC`) callback path |
| [MrxSiN/XAX#447](https://github.com/MrxSiN/XAX/issues/447) | No UTF-8 / UTF-16 conversion for wide-string APIs |

The call-arity entry in the table above states the trigger too broadly. A minimal reproduction (EXECUTED, seed 0055)
shows that five machine operands alone build, and so does a five-operand callee that only loads. The rejection needs
five machine operands **and** a callee that passes the borrowed view's memory to a `call.foreign`. The same callee
with four operands builds, and its executable exits 0. The VSXCode workaround (at most four machine operands for such
helpers) is unchanged.

## 2026-12-18: Text engine slice

Branch `text-engine-slice`, stacked on `first-native-editor-slice` (PR #1, still open).

### What changed

- Undo and redo stacks of edit records in the heap view (3 MiB and 2 MiB), grouped so that one undo removes a typed
  word, a paste, a cut or a deletion. A new edit clears redo. See [ARCHITECTURE.md](ARCHITECTURE.md#edit-history).
- Selection: an anchor beside the caret, extended by Shift with the arrows, Home and End, by Shift+click and by
  dragging with the mouse captured. Typing, Enter, Tab, Backspace, Delete and paste replace the selection. Up and Down
  keep the column the caret had before (the remembered column).
- Clipboard: Ctrl+C and Ctrl+X put `CF_TEXT` on the clipboard in the document's line endings; Ctrl+V takes text
  under 1 MiB and folds CRLF to LF. Ctrl+A selects everything.
- Rendering: each frame is drawn into a memory DC and copied with `BitBlt`; text uses Consolas (14 px, ClearType),
  the selection is #264F78.
- 11 new tests. Shift is injected by attaching the test thread to the editor's input queue and setting the keyboard
  state while the posted keys are processed (`Send-VsxShiftKey`); the user's clipboard text is restored afterwards.

### Results

| Item | Status | Result |
|---|---|---|
| Build | EXECUTED | `xaxc verify`/`build` pass; 18,432 bytes; SHA-256 `A7D5AB71C97AFF6EC073E37117DDF8103FC59E7C3A935E3A9F6EE8B03AEC6530`; identical on rebuild |
| Tests | EXECUTED | 28 passed, 0 failed ([test-results-text-engine.json](evidence/2026-12-18/test-results-text-engine.json)) |
| Imports | EXECUTED | Still only `kernel32`, `user32`, `gdi32` |
| Screenshot | EXECUTED | [m2-text-engine.png](evidence/2026-12-18/m2-text-engine.png): selection across lines, Consolas, caret |
| Startup | MEASURED | 30 runs: median 731 ms, range 609–1504 ms ([startup-text-engine.json](evidence/2026-12-18/startup-text-engine.json)). The machine was noisier than for the first baseline: two interleaved 15-run pairs gave previous build 965 / 536 ms and this build 817 / 501 ms (medians), so no regression is attributable to this change |
| Flicker | NOT RUN | Double buffering is implemented; there is no flicker measurement |
| Keystroke latency | NOT RUN | No instrumentation yet |

### Known gaps

- No save point: undoing back to the saved text still shows the document as modified.
- An empty selection copies nothing (VS Code copies the line); no word-wise movement, double-click selection,
  PageUp/PageDown or Ctrl+Home/End.
- Clipboard is `CF_TEXT` only, so non-ANSI text is lost until UTF-16 support exists
  ([MrxSiN/XAX#447](https://github.com/MrxSiN/XAX/issues/447)); UTF-8 files show as mojibake.
- The buffer is still a flat array (O(n) per edit). A piece tree waits until large-file editing is measured.

### XAX notes

No new toolchain gaps. Two verifier rules shaped the code: a function that returns a borrowed view after a foreign call
must re-establish the view's effect with a checked load (`HEAP-VIEW-RETURN-WHOLE`), and helpers that pass the view's
memory to a foreign call keep to four machine operands ([MrxSiN/XAX#445](https://github.com/MrxSiN/XAX/issues/445)).

### Next executable steps

1. Save point in the undo stack, and line copy/cut with an empty selection.
2. Word-wise movement and selection, PageUp/PageDown, Ctrl+Home/End, double-click word selection.
3. Per-keystroke latency instrumentation, then a measured decision on a piece tree.
4. Unicode once [MrxSiN/XAX#447](https://github.com/MrxSiN/XAX/issues/447) lands.

## 2026-12-18: Save point and line clipboard

Same branch (`text-engine-slice`, PR #2). Closes the first item of the text engine slice's next steps.

### What changed

- Save point: every edit gives the document a new state id, stored in its undo record with the previous one. Undo and
  redo restore the id, and the document is modified exactly when its id differs from the id at the last save. Undoing
  to the saved text clears the modified title, and closing then leaves no recovery file.
- With nothing selected, Ctrl+C and Ctrl+X take the caret's whole line, newline included; cutting the last line also
  removes the newline before it. Pasting such a line inserts it above the caret's line, as VS Code does. A line copy
  is recognised by the clipboard sequence number recorded right after copying, so text copied elsewhere pastes at the
  caret as usual.
- `OpenClipboard` is retried up to 20 times, 5 ms apart. A test showed it failing intermittently right after a copy;
  Windows clipboard history (on for this machine) opens the clipboard after every change.
- 7 new tests.

### Results

| Item | Status | Result |
|---|---|---|
| Build | EXECUTED | 20,480 bytes; SHA-256 `2D6777EF0112B5103CE29A9A4B6A13F9F4CA22E90A2EB633A809DDD053A3C7B1`; identical on rebuild |
| Tests | EXECUTED | 35 passed, 0 failed, on two consecutive runs ([test-results-save-point-line-clipboard.json](evidence/2026-12-18/test-results-save-point-line-clipboard.json)) |
| Clipboard contention | EXECUTED | Before the retry, `engine.line-copy-paste` and `engine.line-cut-paste` failed once (the paste did nothing); a manual sequence of copy, Down, paste reproduced it once in four runs |

### Next executable steps

1. Word-wise movement and selection, PageUp/PageDown, Ctrl+Home/End, double-click word selection.
2. Per-keystroke latency instrumentation, then a measured decision on a piece tree.
3. Unicode once [MrxSiN/XAX#447](https://github.com/MrxSiN/XAX/issues/447) lands.

## 2026-12-18: Word, page and document navigation

Same branch (`text-engine-slice`, PR #2). Closes the first item of the previous section's next steps.

### What changed

- Ctrl+Left and Ctrl+Right move by word, with Shift to select. A character is a newline, a space or tab, a word
  character (letters, digits, `_`, bytes ≥ 128) or punctuation. Ctrl+Right skips spaces and then one run of word or
  punctuation characters, so `foo.bar` takes three steps, as in VS Code; at a line end it moves to the next line.
- Ctrl+Home and Ctrl+End go to the document's start and end.
- PageUp and PageDown move the caret and the view by the number of visible lines, keeping the remembered column.
- Double-click selects the word under the pointer (or just before it), otherwise the run of spaces or punctuation.
  The system Static class has no `CS_DBLCLKS`, so the editor compares each press's message time and position with the
  previous press against `GetDoubleClickTime`.
- Key handling now receives Shift and Ctrl as bits. The test driver sets Ctrl the same way as Shift
  (`Send-VsxModKey`). 5 new tests.

### Results

| Item | Status | Result |
|---|---|---|
| Build | EXECUTED | 26,624 bytes; SHA-256 `31D5353889435845C667C6452A770CB03A8F919B28D8A7FAC64B8C1E8AA3A46A`; identical on rebuild |
| Tests | EXECUTED | 40 passed, 0 failed, on two consecutive runs ([test-results-navigation.json](evidence/2026-12-18/test-results-navigation.json)). One PageDown moved 42 lines in the 1100×760 window |

### Known gaps

- Word boundaries are fixed classes; there is no `editor.wordSeparators` setting.
- No triple-click line selection, Ctrl+Backspace or Ctrl+Delete word deletion, or Ctrl+Up/Down scrolling.

### Next executable steps

1. Per-keystroke latency instrumentation, then a measured decision on a piece tree.
2. Ctrl+Backspace/Ctrl+Delete and triple-click, reusing the word boundaries.
3. Unicode once [MrxSiN/XAX#447](https://github.com/MrxSiN/XAX/issues/447) lands.

## 2026-12-18: Keystroke latency

Same branch (`text-engine-slice`, PR #2). Closes the first item of the previous section's next steps.

### What changed

- Opt-in recording: with `VSXCODE_LATENCY_LOG` set, the editor times each key from taking it off the queue to the
  `BitBlt` of the next frame (`QueryPerformanceCounter`) and writes the samples to that file on exit. See
  [ARCHITECTURE.md](ARCHITECTURE.md#keystroke-latency). Without the variable nothing is recorded or written.
- [benchmarks/keystroke-latency.ps1](benchmarks/keystroke-latency.ps1) posts 200 keys 25 ms apart (one frame each) in
  four scenarios and reports percentiles.
- 2 new tests.

### Results (MEASURED, this machine, one run; [keystroke-latency.json](evidence/2026-12-18/keystroke-latency.json))

| Scenario | Document bytes | Samples | Median ms | p95 ms | p99 ms | Max ms |
|---|---:|---:|---:|---:|---:|---:|
| `small-type` | 4,799 | 200 | 1.43 | 2.355 | 2.553 | 3.274 |
| `small-arrow` | 4,799 | 200 | 1.428 | 2.454 | 3.081 | 10.69 |
| `large-type-at-start` | 7,199,999 | 200 | 2.246 | 4.349 | 5.512 | 7.475 |
| `large-type-at-end` | 7,199,999 | 200 | 9.291 | 10.571 | 11.724 | 12.645 |

`large-type-at-start` moves 7.2 MB with `RtlMoveMemory` on every key and `large-type-at-end` moves nothing, yet the
second is about four times slower. The cost is line arithmetic, not the flat buffer: every frame counts newlines
from the start of the document to find the caret's line (`caret_line`) and the first visible line (`seek_line`).

Not measured: time in the input queue before the key is taken, DWM composition and display scan-out, and keys from a
real keyboard rather than `PostMessage`. No other editor was measured (NOT RUN), so there is no comparison.

Other results: build 27,648 bytes, SHA-256 `BA3B3B59B63DB0E2EAACDCFF2ECC0361A468014F9F8AD2F96D1F230E2D9F74FC`, identical
on rebuild (EXECUTED); tests 42 passed, 0 failed ([test-results-latency.json](evidence/2026-12-18/test-results-latency.json)).

### Decision

No piece tree for now: the measurements do not show the flat buffer as the bottleneck at the 8 MiB limit. The next
optimization, if any, is to stop rescanning from the start: keep the byte offset of the first visible line and the
caret's line number up to date as edits and moves happen.

### Next executable steps

1. Incremental line tracking (top-line offset and caret line), measured with the same benchmark.
2. Ctrl+Backspace/Ctrl+Delete and triple-click, reusing the word boundaries.
3. Unicode once [MrxSiN/XAX#447](https://github.com/MrxSiN/XAX/issues/447) lands.

## 2026-12-18: Line cache

Same branch (`text-engine-slice`, PR #2). Closes the first item of the previous section's next steps.

### What changed

- A one-entry line cache (a line number and its start offset). Finding the caret's line and the first visible line
  now scans from the cache, forward or backward, or from the document start when that is nearer, instead of always
  from the start. An edit before the cached line's start resets it. See
  [ARCHITECTURE.md](ARCHITECTURE.md#memory-layout-byte-offsets-in-the-heap-view).
- The latency benchmark gained `large-pageup-from-end`, which takes the backward path.
- 1 new test, `nav.line-cache-consistency`: it positions by Ctrl+End, a click, PageDown and PageUp before and after an
  edit above the cached line, and compares the saved text with a model. It passes on the previous build too, so it
  checks behaviour, not the cache's internals.

### Results (MEASURED, same session, 200 keys per scenario)

| Scenario | Previous build median / p99 ms | Line cache median / p99 ms |
|---|---:|---:|
| `small-type` | 1.30 / 2.33 | 1.35 / 2.47 |
| `small-arrow` | 1.31 / 2.19 | 1.29 / 2.36 |
| `large-type-at-start` (7.2 MB) | 2.00 / 3.33 | 1.95 / 3.07 |
| `large-type-at-end` (7.2 MB) | 9.75 / 16.16 | 1.49 / 2.97 |
| `large-pageup-from-end` (7.2 MB) | 15.94 / 22.53 | 1.47 / 2.19 |

Line-cache numbers: [keystroke-latency-line-cache.json](evidence/2026-12-18/keystroke-latency-line-cache.json). The
previous build's run in this session is the table's left column only (not saved separately); it is consistent with
the earlier [keystroke-latency.json](evidence/2026-12-18/keystroke-latency.json).

Other results (EXECUTED): build 28,160 bytes, SHA-256 `84D21F4E6C2CCD62826AC032967E5EDD03115CFAF0B0EE72673A7D5A6E37DA56`,
identical on rebuild; tests 43 passed, 0 failed ([test-results-line-cache.json](evidence/2026-12-18/test-results-line-cache.json)).

### Remaining large-file costs

- A jump far from both the cache and the start (Ctrl+End, or a click after scrolling far with the wheel) still scans
  up to the whole document once; later frames are cheap.
- `line_start` scans back to the previous newline, so a very long single line is still O(line length) per frame.

### Next executable steps

1. Ctrl+Backspace/Ctrl+Delete and triple-click, reusing the word boundaries.
2. Unicode once [MrxSiN/XAX#447](https://github.com/MrxSiN/XAX/issues/447) lands.

## 2026-12-18: Word deletion and triple-click

Same branch (`text-engine-slice`, PR #2). Closes the first item of the previous section's next steps.

### What changed

- Ctrl+Backspace (the `WM_CHAR` 127 that `TranslateMessage` produces for it) deletes back to the previous word
  boundary; Ctrl+Delete deletes forward to the next. Both use the Ctrl+Left/Right boundaries, delete the selection
  instead when there is one, are refused on read-only documents, and are one undo step each.
- Triple-click selects the caret's line including its newline. The click count resets after three, so a fourth quick
  click places the caret, as in VS Code.
- 6 new tests. The Ctrl+Backspace tests post `WM_CHAR` 127 directly rather than a real key press.

### Results (EXECUTED)

| Item | Result |
|---|---|
| Build | 28,672 bytes; SHA-256 `CDF0D324A2B7027A43F66FC49E017398AC4178EB794AD2F15342DB9612A6A2C3`; identical on rebuild |
| Tests | 48 passed, 0 failed, on two consecutive runs ([test-results-word-delete.json](evidence/2026-12-18/test-results-word-delete.json)) |

### Next executable steps

1. Unicode once [MrxSiN/XAX#447](https://github.com/MrxSiN/XAX/issues/447) lands.
2. Find (Ctrl+F) in the document, which needs a text input surface without a WndProc
   ([MrxSiN/XAX#446](https://github.com/MrxSiN/XAX/issues/446)) or drawn in the editor's own frame.

## 2026-12-18: Find

Same branch (`text-engine-slice`, PR #2). Closes the second item of the previous section's next steps without a
WndProc: the find bar is drawn into the editor's own frame and its input is handled by the editor.

### What changed

- Ctrl+F opens the bar, seeded from a one-line selection. Typing searches incrementally; Enter/F3 and
  Shift+Enter/Shift+F3 go to the next and previous match, wrapping; Esc closes it with the match selected. The bar
  shows the match index and count, or "No results". See [ARCHITECTURE.md](ARCHITECTURE.md#find).
- The recovery-path region is documented at its real maximum (2,065 bytes) to make room for the query and bar text.
- 8 new tests ([m2-find.png](evidence/2026-12-18/m2-find.png) shows the bar on this repository's ARCHITECTURE.md).
- Test driver fix: `Send-VsxModKey` and `Send-VsxShiftChar` now wait 200 ms before setting Shift or Ctrl. Without it,
  keys posted just before were read with the modifier held. `engine.undo-backspace-and-shift-redo` failed once this
  way; an isolated repeat failed 10 or 9 of 12 times on the previous and the new build alike, and 0 of 12 after the fix.

### Results

| Item | Status | Result |
|---|---|---|
| Build | EXECUTED | 33,280 bytes; SHA-256 `803985BFC2C2D1D6202F3E12CC9C0BF40AAA8186773B85D515E98407D8E090BF`; identical on rebuild |
| Tests | EXECUTED | 56 passed, 0 failed, on two consecutive runs ([test-results-find.json](evidence/2026-12-18/test-results-find.json)) |
| Find cost on 7.2 MB | MEASURED | One probe with `VSXCODE_LATENCY_LOG`: about 14 ms per query keystroke (search from the current match plus a full count) and about 28 ms per Enter (a full wrap-around search plus a count). Not saved as a file; rerun by typing a query in a large file with the variable set |

### Known gaps

- No Replace, match-case, whole-word or regex options, and other matches are not highlighted.
- The query cannot be edited except at its end, and cannot be pasted into.
- Each step recounts all matches, a full pass over the document.

### Next executable steps

1. Replace (Ctrl+H) in the same bar.
2. Unicode once [MrxSiN/XAX#447](https://github.com/MrxSiN/XAX/issues/447) lands.

## 2026-12-18: Replace

PRs #1 and #2 were merged into `main` at the owner's request. Branch `find-replace` from `main`.

### What changed

- Ctrl+H opens the find bar with a Replace row; Tab switches fields; Enter in Replace replaces the current match and
  selects the next; Ctrl+Alt+Enter replaces all matches as one undo step. See [ARCHITECTURE.md](ARCHITECTURE.md#find).
- Ctrl is now passed for `WM_CHAR` so Ctrl+H (264) and Backspace (8) differ, and Alt is passed to key handling.
- Ctrl+F always opens the bar without the Replace row.
- The test driver can hold Alt (`Send-VsxModKey -Alt`) and send Ctrl characters (`Send-VsxCtrlChar`). 6 new tests.

### Results

| Item | Status | Result |
|---|---|---|
| Build | EXECUTED | 36,352 bytes; SHA-256 `A75816F651B54060EF042A3093D899E071D065E597CA1418DD4335C43418536D`; identical on rebuild |
| Tests | EXECUTED | 62 passed, 0 failed, on two consecutive runs ([test-results-replace.json](evidence/2026-12-18/test-results-replace.json)) |
| Screenshot | EXECUTED | [m2-replace.png](evidence/2026-12-18/m2-replace.png) |
| Replace all on 7.2 MB | MEASURED | One probe with `VSXCODE_LATENCY_LOG`: 100 matches replaced in 101 ms (key to frame), all 100 present in the saved file; about 1 ms per match, so 10,000 matches would take about 10 s. Not saved as a file |

### Known gaps

- No preserve-case, regex or capture groups.
- Replace all is O(matches × document size); the fix is to build the result in one pass if it matters in practice.

### Next executable steps

1. Unicode once [MrxSiN/XAX#447](https://github.com/MrxSiN/XAX/issues/447) lands.
2. Match-case and whole-word toggles (Alt+C, Alt+W) in the bar.

## 2026-12-18: Match case and whole word

PR #3 (Replace) was merged at the owner's request. Branch `find-toggles` from `main`. Closes the second item of the
previous section's next steps.

### What changed

- With the find bar open, Alt+C toggles match case and Alt+W toggles whole word, as in VS Code; the search reruns from
  the current match. Both apply to find, F3, the match count, replace and replace all. The bar shows `Aa` and `ab`,
  highlighted when on. See [ARCHITECTURE.md](ARCHITECTURE.md#find).
- The event loop handles `WM_SYSCHAR` itself while the bar is open instead of dispatching it, so Alt+C and Alt+W do not
  make the system beep; with the bar closed, Alt keys reach the system as before.
- 5 new tests (they post `WM_SYSCHAR`); the test driver gained `Send-VsxSysChar`.

### Results (EXECUTED)

| Item | Result |
|---|---|
| Build | 36,864 bytes; SHA-256 `F6E20B361B3A2D3640FAE4C31CC6BEE13C2C14A4CDC6FC512A2728B7752BD681`; identical on rebuild |
| Tests | 67 passed, 0 failed, on two consecutive runs ([test-results-find-toggles.json](evidence/2026-12-18/test-results-find-toggles.json)) |
| Key path | A posted `WM_SYSKEYDOWN` for C went through `TranslateMessage` and toggled match case ([m2-find-toggles.png](evidence/2026-12-18/m2-find-toggles.png)). Whether a physical Alt+C beeps was not checked (NOT RUN) |

### Next executable steps

1. Unicode once [MrxSiN/XAX#447](https://github.com/MrxSiN/XAX/issues/447) lands.
2. Highlight the other visible matches while the bar is open.

# Security

Report vulnerabilities privately, through GitHub's private vulnerability reporting on this repository once it is
published. Do not open a public issue. Never include real secrets in a report.

## Current attack surface

The current build reads one file named on the command line and writes that file and its `.vsxcode-recovery` file. It
runs no code from the document, has no network access, no extensions and no plugins.

- **Memory safety.** All state lives in one heap view. Every load and store goes through XAX checked accesses, which
  trap on an out-of-bounds offset. Foreign calls receive explicit lengths: reads are capped at the 8 MiB buffer and
  the command-line copy at 2,048 bytes.
- **Data integrity.** Saves write a temporary file and move it into place with write-through. Files the editor could
  not read completely open read-only and cannot be saved over.
- **Known risks.** A path argument is passed to `CreateFileA` as given, including device and UNC paths. The recovery
  file name is fixed, so a second editor on the same file would overwrite it. Both are tracked in
  [IMPLEMENTATION_STATUS.md](IMPLEMENTATION_STATUS.md).

The threat model for extensions, webviews, workspaces and updates will be written with those features.

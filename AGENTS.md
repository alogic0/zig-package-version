# Working on zig-package-version

Use the exact compiler in .zigversion and read DESIGN.md before changing update
semantics. Keep project file/marker lists, compiler selection and bump decisions
in consumers. Preserve owned buffers, complete preflight, per-file atomic replace,
permission handling, returned status and reverse rollback diagnostics.

Format touched Zig, run `zig build test check` in Debug and ReleaseSafe, and
exercise `tests/package` separately. CLI acceptance uses synthetic files in
disposable directories. Never test a setter against another project's files.
Record actual commands and distinguish rollback from crash-safe transactions.

Commit verified slices with a temporary complete message and `git commit -F`.
Remove temporary files using plain `rm -- path`, without force flags. Preserve
unrelated edits. Do not push, publish or change consumer major versions.

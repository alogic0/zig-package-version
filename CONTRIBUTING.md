# Contributing

Use the exact Zig version in [.zigversion](.zigversion). Tests and tools use Zig's
standard library; release checks also need Git.
Run permission tests as an ordinary user: the CLI suite skips rollback permission
checks when run as root. Current qualification is Linux x86_64.

Read [DESIGN.md](DESIGN.md) before changing update semantics. File lists, marker
choices, compiler selection and bump policy belong to consumers. Preserve borrowed
extraction, owned replacement buffers, complete preflight, per-file atomic
replacement, permissions, returned status and reverse rollback diagnostics.

From the repository root, run:

```sh
test "$(zig version)" = "$(cat .zigversion)"
zig fmt --check build.zig build.zig.zon src tests tools
zig build test check --summary all
zig build test check -Doptimize=ReleaseSafe --summary all
(cd tests/package && zig build test --summary all)
(cd tests/package && zig build test -Doptimize=ReleaseSafe --summary all)
git diff --check
```

Format changed Zig files with `zig fmt` before running the checks. The root test
step runs both the library tests and the actual CLI acceptance suite. The
separate package caller checks the exported module through `b.dependency`.
CLI tests must use synthetic files in disposable directories; never exercise a
setter against another project's files.

After committing a clean checkout, also verify the source distribution:

```sh
zig build test-release --summary all
```

This checks reproducible archives and receipts, then tests the extracted source
and an independent archive dependency in both build modes with isolated caches.
It does not create a tag or publish anything. See [RELEASING.md](RELEASING.md).

For a bug report, include the commit or package version, `zig version`, operating
system, architecture, exact command, expected result and actual output. Provide
a small synthetic configuration and file contents when the issue involves
markers or updates.

Keep pull requests focused on one behavior or documentation change. Explain the
problem and resulting behavior, record the actual commands run and any skipped
checks, and update the changelog for user-visible changes. Preserve the MIT
license and extraction notice. Describe rollback accurately; do not claim
crash-safe transactions or support for untested platforms.

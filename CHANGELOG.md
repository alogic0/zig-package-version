# Changelog

## Unreleased

Initial `0.1.0` source preparation; no published release is recorded here yet.

- Export `package_version` with bounded release-version validation, borrowed
  marker extraction, owned replacement, configuration checks and a returned-status
  runner.
- Provide a JSON-configured CLI for checking and setting explicit version markers.
- Prepare all replacements before writing, preserve ordinary permission bits
  under restrictive umasks, and roll back earlier writes after a later failure.
- Include Debug and ReleaseSafe library, CLI and independent package tests.
- Use Zig for CLI acceptance and release tooling, including isolated umask checks,
  SHA-256 receipts and archive extraction.
- Prepare reproducible source archives with SHA-256 checksums and Zig package
  identity receipts; verify extracted sources and archive dependencies in CI.
- Document library integration, standalone wrappers, contribution scope and
  source distribution procedures for GitHub use.

# zig-package-version

A dependency-free Zig library and CLI for keeping release versions in sync across
source files, manifests and documentation. You choose the files, exact text
markers and next version. The library validates and prepares every replacement
before writing, preserves file permissions, and rolls back earlier writes if a
later write fails.

Versions are canonical `MAJOR.MINOR.PATCH`, with each component in `0..65535`.
Leading zeros, prerelease labels and build metadata are rejected. There is no
automatic bump policy, file discovery, Git operation or publication.

## Requirements

Use **Zig 0.17.0**, pinned in [.zigversion](.zigversion), from the
[official Zig downloads](https://ziglang.org/download/). Tests and release tooling
are written in Zig using its standard library. Git is also needed to prepare and
verify source distributions.

Qualification covers Linux x86_64 in Debug and ReleaseSafe. Other platforms and
compiler versions have not been qualified.

## Use as a library

For a local checkout, add a dependency to your `build.zig.zon`, adjusting the path
relative to that manifest:

```zig
.dependencies = .{
    .package_version = .{ .path = "../zig-package-version" },
},
```

In your `build.zig`, import the exported module into your executable or test
module. Here `target`, `optimize` and `exe` are your existing build values:

```zig
const dependency = b.dependency("package_version", .{
    .target = target,
    .optimize = optimize,
});
exe.root_module.addImport("package_version", dependency.module("package_version"));
```

The pure API works on in-memory buffers:

```zig
const std = @import("std");
const version = @import("package_version");

test "replace a release version" {
    const source = "release=1.2.3;";
    const pattern: version.Pattern = .{ .prefix = "release=", .suffix = ";" };
    try version.validateVersion("1.2.4");
    const current = try version.extractVersion(source, pattern);
    const updated = try version.replaceVersion(std.testing.allocator, .{
        .contents = source,
        .pattern = pattern,
        .expected = current,
        .replacement = "1.2.4",
    });
    defer std.testing.allocator.free(updated);
    try std.testing.expectEqualStrings("release=1.2.4;", updated);
}
```

| API | Contract |
| --- | --- |
| `validateVersion(text)` | Accept only bounded, canonical release versions. |
| `extractVersion(contents, pattern)` | Borrow the text between exact markers; does not validate version syntax. |
| `replaceVersion(allocator, request)` | Validate expected/new versions and return a new owned buffer; free it with the same allocator. |
| `validateFiles(files)` | Check paths, uniqueness, marker counts and the primary-file rule without reading files. |
| `run(init, options)` | Read/check or set configured files, print diagnostics, and return status `0` or `1`; unexpected allocation/output failures propagate as errors. |

See [the independent package caller](tests/package) for a complete buildable
example and [the public source](src/root.zig) for types and documentation.

### Pin a source distribution

A prepared distribution contains `zig-package-version-0.1.0.tar.gz`,
`SHA256SUMS` and `PACKAGE_INFO.txt`. In the distribution directory, run:

```sh
sha256sum -c SHA256SUMS
zig fetch zig-package-version-0.1.0.tar.gz
```

Compare the printed package hash with `package_hash` in `PACKAGE_INFO.txt`.
Copy the archive into your project's `vendor/` directory, then pin both the
relative URL and that hash in its manifest:

```zig
.dependencies = .{
    .package_version = .{
        .url = "file:vendor/zig-package-version-0.1.0.tar.gz",
        .hash = "PACKAGE_HASH_FROM_PACKAGE_INFO",
    },
},
```

Replace the hash placeholder with the verified value. Direct `zig fetch` takes
a filesystem path; the manifest uses a `file:` URL. When a release is hosted on
GitHub, you can instead pass its source-archive asset URL to
`zig fetch --save=package_version URL`. See [RELEASING.md](RELEASING.md) for local
preparation and verification.

## Use the CLI

Build from the library checkout:

```sh
zig build install -Doptimize=ReleaseSafe
zig-out/bin/zig-package-version --help
```

Create `versions.json` in the project you want to update. This example selects
the `.version` field in `build.zig.zon` and a constant in `src/version.zig`:

```json
{
  "files": [
    {
      "path": "build.zig.zon",
      "patterns": [{"prefix": "    .version = \"", "suffix": "\","}]
    },
    {
      "path": "src/version.zig",
      "patterns": [{"prefix": "pub const version = \"", "suffix": "\";"}]
    }
  ]
}
```

Run the built executable from that project's working directory. Configured paths
are relative to the **working directory**, even if the config is elsewhere:

```sh
/path/to/zig-package-version/zig-out/bin/zig-package-version --config versions.json
/path/to/zig-package-version/zig-out/bin/zig-package-version --config versions.json get
/path/to/zig-package-version/zig-out/bin/zig-package-version --config versions.json set 1.2.4
```

The first file is authoritative and must have exactly one marker. Other files
may have several. Default/`get` checks synchronization and prints the current
version; `set` also repairs differing valid versions. Missing or duplicate
markers and malformed existing versions prevent a setter from writing.

Status is `0` for success and `1` for usage, configuration or version/file errors.
Errors go to stderr; successful reads and updates go to stdout.

### Standalone typed wrapper

To keep a consumer's `zig run tools/package_version.zig` command, copy
`src/root.zig` to `tools/vendor/package_version.zig`, preserving its MIT notice.
Put the file list in `tools/package_version.zig`:

```zig
const std = @import("std");
const package_version = @import("vendor/package_version.zig");

const files = [_]package_version.FileSpec{
    .{
        .path = "build.zig.zon",
        .patterns = &.{.{ .prefix = "    .version = \"", .suffix = "\"," }},
    },
};

pub fn main(init: std.process.Init) !void {
    const status = try package_version.run(init, .{ .files = &files });
    if (status != 0) std.process.exit(status);
}
```

Run it from the consumer root with `zig run tools/package_version.zig -- get` or
`zig run tools/package_version.zig -- set 1.2.4`. Record the upstream revision and
source digest when vendoring. Compiler selection and bump decisions stay in the
consumer.

## Update guarantees and limits

All selected files are read and every replacement is prepared before writing.
Each file is replaced atomically, with its ordinary permission bits restored
even under a restrictive umask. A later write failure triggers rollback in
reverse order; rollback failure is reported. This is **not a crash-safe
multi-file transaction** or a concurrent-writer lock.

Use a trusted configuration and a stable source tree. Paths must be unique,
canonical relative paths; parent symlinks can still lead outside the tree.
Replacement does not preserve owner/group, hard-link identity or extended
metadata. The CLI allows 1 MiB of configuration, up to 256 files of 1 MiB each,
and up to 256 markers per file. [DESIGN.md](DESIGN.md) describes the full contract.

## Development and license

See [CONTRIBUTING.md](CONTRIBUTING.md) for test commands and contribution scope,
[CHANGELOG.md](CHANGELOG.md) for changes, and [RELEASING.md](RELEASING.md) for
distribution checks.

Licensed under [MIT](LICENSE). [NOTICE](NOTICE) records the original engine's
provenance. The public source retains the complete license for consumers that
vendor that file alone.

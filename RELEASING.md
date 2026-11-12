# Source distribution

Use the compiler in [.zigversion](.zigversion). Run the checks in
[CONTRIBUTING.md](CONTRIBUTING.md), including the independent package caller in
Debug and ReleaseSafe. Review the version in `build.zig.zon` and the changelog,
then commit a clean tree. Preparing a distribution does not bump versions,
create a tag or publish anything.

Prepare locally:

```sh
zig build prepare-release
```

The Zig tool archives clean `HEAD` with the manifest at the archive root. It writes
these files under `zig-out/dist/` (or an optional output-directory argument):

| File | Contents |
| --- | --- |
| `zig-package-version-VERSION.tar.gz` | Source, tests, documentation and license notices. |
| `PACKAGE_INFO.txt` | `version`, Git `revision`, exact `zig` version, `archive` filename and `package_hash`, one `key=value` per line. |
| `SHA256SUMS` | SHA-256 checksums of the archive and package receipt. |

The build passes its own compiler path to the tool and nested tests, so invoking
the pinned Zig by its absolute path also selects that compiler for all subprocesses.
Preparation rejects a compiler mismatch or a dirty tree.
Use a new output directory for each release candidate to retain earlier artifacts.
Keep generated files outside tracked source; `zig-out/` is ignored.

Verify the distribution from the clean checkout:

```sh
zig build test-release --summary all
(cd zig-out/dist && sha256sum -c SHA256SUMS)
```

The Zig test prepares two distributions and compares all three files byte for byte.
It verifies their checksums and identity, extracts one archive, and runs provider
and independent package tests in Debug and ReleaseSafe. It then copies the
package caller outside the extracted source tree and builds it using only the archived
dependency, its recorded hash, and an initially empty global cache. Both the
archive and fetched package must retain the license and provenance notices.

Checksum verification and archive extraction in the test use the Zig standard
library. The optional `sha256sum` command above independently checks the retained
artifacts. To choose an output directory, use
`zig build prepare-release -- zig-out/release-candidate`.

These checks run locally and in GitHub Actions. They do not prove another
consumer's configured files or wrapper behavior; test those separately using
synthetic fixtures. Updates provide per-file atomic replacement and reverse
rollback, not a crash-safe multi-file transaction.

## GitHub release handoff

Choose the repository owner and visibility before the first publication. Set
the repository description to "Zig library and CLI for synchronizing explicit
release-version markers" and use `main` as the default branch. The repository
already includes CI and issue/pull-request templates. Once it is hosted, require
both CI matrix checks before merging changes to `main`.

When publication is authorized, finalize the changelog with a version and date,
repeat the checks at that commit, and create an annotated `vVERSION` tag there.
Attach the prepared tarball, `SHA256SUMS` and `PACKAGE_INFO.txt` together to the
GitHub release. Use the prepared asset for the recorded checksum; GitHub's
automatically generated source downloads are separate artifacts.

Recipients verify the checksum and package hash using the
[README procedure](README.md#pin-a-source-distribution). Keep an existing tagged
distribution unchanged and correct released defects in a new version. No public
remote, hosted CI result or publication is implied by local preparation.

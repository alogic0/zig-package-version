#!/bin/sh
set -eu
version_repo_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$version_repo_dir"
version_zig_exe=${PACKAGE_VERSION_ZIG_EXE:-zig}
version_compiler=$(cat .zigversion)
if [ "$("$version_zig_exe" version)" != "$version_compiler" ]; then
    printf 'requires Zig %s\n' "$version_compiler" >&2
    exit 1
fi
if [ "$#" -gt 1 ] || [ -n "$(git status --porcelain --untracked-files=all)" ]; then
    printf '%s\n' 'usage: tools/prepare-release.sh [OUTPUT_DIRECTORY]; requires clean Git HEAD' >&2
    exit 1
fi
version_number=$(sed -n 's/^    \.version = "\([^"]*\)",$/\1/p' build.zig.zon)
case "$version_number" in
    ''|*[!0-9.]*) printf '%s\n' 'invalid package version' >&2; exit 1 ;;
esac
version_revision=$(git rev-parse --verify HEAD)
version_dist=${1:-zig-out/dist}
mkdir -p -- "$version_dist"
version_dist=$(CDPATH= cd -- "$version_dist" && pwd)
version_archive="zig-package-version-$version_number.tar.gz"
git archive --format=tar.gz --output="$version_dist/$version_archive" "$version_revision"
version_package_hash=$("$version_zig_exe" fetch "$version_dist/$version_archive")
case "$version_package_hash" in
    "package_version-$version_number-"*) ;;
    *) printf '%s\n' 'unexpected package identity' >&2; exit 1 ;;
esac
printf 'version=%s\nrevision=%s\nzig=%s\narchive=%s\npackage_hash=%s\n' \
    "$version_number" "$version_revision" "$version_compiler" "$version_archive" \
    "$version_package_hash" > "$version_dist/PACKAGE_INFO.txt"
(cd "$version_dist" && sha256sum "$version_archive" > SHA256SUMS)
printf 'Prepared %s/%s\n%s\n' "$version_dist" "$version_archive" "$version_package_hash"

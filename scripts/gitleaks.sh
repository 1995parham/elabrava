#!/bin/sh
# Installs gitleaks for CI from its GitHub release, checked against a pinned
# SHA-256, and scans every commit of the repository for secrets. To move
# gitleaks, change the version and the SHA-256 of the linux_x64 archive, from
# the release's gitleaks_<version>_checksums.txt.
set -eu

version=8.30.1
sha256=551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb
name="gitleaks_${version}_linux_x64.tar.gz"

root=$(cd "$(dirname "$0")/.." && pwd)
# gitleaks passes with "0 commits scanned" outside a repository, and a
# shallow clone scans only the last commit.
test "$(git -C "$root" rev-parse --is-shallow-repository)" = false
dir="${RUNNER_TEMP:?}/gitleaks"
mkdir -p "$dir"
curl -fsSL --retry 5 -o "$dir/$name" "https://github.com/gitleaks/gitleaks/releases/download/v$version/$name"
echo "$sha256  $dir/$name" | shasum -a 256 -c -
tar -xzf "$dir/$name" -C "$dir" gitleaks
"$dir/gitleaks" version
"$dir/gitleaks" git --redact --no-banner "$root"

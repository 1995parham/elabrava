#!/bin/sh
# Installs Zig for CI from ziglang.org, checked against a pinned SHA-256,
# and puts it on GITHUB_PATH. It replaces mlugg/setup-zig, which still runs
# on Node.js 20. The version is the one Ghostty's build.zig.zon asks for, at
# least; take the shasum from https://ziglang.org/download/index.json.
set -eu

version=0.17.1
sha256=75f1bc7a1e9852f17ec9a0c1895f767c4ec56d46bc8a834920eece1d0359dd8d
name="zig-aarch64-macos-$version"

cd "${RUNNER_TEMP:?}"
curl -fsSL --retry 5 -o zig.tar.xz "https://ziglang.org/download/$version/$name.tar.xz"
echo "$sha256  zig.tar.xz" | shasum -a 256 -c -
tar -xJf zig.tar.xz
rm zig.tar.xz
echo "$RUNNER_TEMP/$name" >> "${GITHUB_PATH:?}"
"$RUNNER_TEMP/$name/zig" version

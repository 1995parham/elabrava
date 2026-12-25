#!/bin/sh
# Signs an app bundle with the hardened runtime and checks it: `just app`
# and `scripts/sign.sh` both call it, so no build goes out without it.
# Without the hardened runtime any program of the person can load its code
# into the app (DYLD_INSERT_LIBRARIES) and act as it, also to the keychain.
set -eu

app=${1:?the app bundle}
identity=${2:?the signing identity, or - for ad hoc}
here=$(cd "$(dirname "$0")" && pwd)

codesign --force --options runtime --entitlements "$here/../Support/Elabrava.entitlements" --sign "$identity" "$app"
codesign --verify --strict "$app"
codesign -d -v "$app" 2>&1 | grep -q 'flags=0x[0-9a-f]*(.*runtime.*)' ||
    { echo "$app has no hardened runtime" >&2; exit 1; }
# The proof: a library that the environment names is not loaded.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
echo '#include <unistd.h>
__attribute__((constructor)) static void loaded(void) { _exit(42); }' > "$work/probe.c"
clang -dynamiclib -o "$work/probe.dylib" "$work/probe.c"
code=0
DYLD_INSERT_LIBRARIES="$work/probe.dylib" "$app/Contents/MacOS/Elabrava" --print-config > /dev/null 2>&1 || code=$?
[ "$code" = 0 ] || { echo "$app loads foreign code, or does not run (exit $code)" >&2; exit 1; }

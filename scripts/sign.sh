#!/bin/sh
# Signs a release on Parham's Mac and publishes it: `just sign 0.17.0`.
# CI builds the app from source and leaves the release as a draft with
# Elabrava-<version>-unsigned.zip; this script waits for that zip, checks it
# against the digest GitHub keeps, signs the app with "Elabrava Firma 2026"
# from the login keychain and the hardened runtime (scripts/codesign.sh),
# checks the signature, puts Elabrava-<version>.zip
# in place of the unsigned zip and publishes the release. The key never
# leaves the Mac; its backup is the 1Password item of the same name.
set -eu

version=${1:?the version, as 0.17.0}
identity="Elabrava Firma 2026"
# The SHA-1 of the identity's certificate: the designated requirement names it.
root=885bdd29ba3dc58b1c7784bab315b20da5f9612b
repo=1995parham/elabrava
tag="v$version"
unsigned="Elabrava-$version-unsigned.zip"
zip="Elabrava-$version.zip"

security find-identity -p codesigning | grep -qi "$root \"$identity\"" ||
    { echo "the login keychain has no \"$identity\" with the SHA-1 $root" >&2; exit 1; }

digest() { gh release view "$tag" -R "$repo" --json assets -q ".assets[] | select(.name == \"$1\") | .digest"; }

# CI takes about ten minutes after `just release`.
want=""
for _ in $(seq 1 120); do
    want=$(digest "$unsigned" 2>/dev/null || true)
    [ -n "$want" ] && break
    echo "waiting for $unsigned on the draft of $tag"
    sleep 15
done
[ -n "$want" ] || { echo "no $unsigned on $tag after 30 minutes; look at the ci run" >&2; exit 1; }
[ "$(gh release view "$tag" -R "$repo" --json isDraft -q .isDraft)" = true ] ||
    { echo "$tag is already published" >&2; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
gh release download "$tag" -R "$repo" -p "$unsigned" -D "$work"
[ "sha256:$(shasum -a 256 "$work/$unsigned" | cut -d' ' -f1)" = "$want" ] ||
    { echo "$unsigned does not match the digest on the release" >&2; exit 1; }
ditto -x -k "$work/$unsigned" "$work"
app="$work/Elabrava.app"
[ "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" = "$version" ] ||
    { echo "the app in $unsigned is not $version" >&2; exit 1; }

"$(dirname "$0")/codesign.sh" "$app" "$identity"
codesign -d -r- "$app" 2>&1 | grep -q "certificate root = H\"$root\"" ||
    { echo "the app is not signed with $identity" >&2; exit 1; }

(cd "$work" && ditto -c -k --keepParent Elabrava.app "$zip")
gh release upload "$tag" -R "$repo" "$work/$zip" --clobber
[ "$(digest "$zip")" = "sha256:$(shasum -a 256 "$work/$zip" | cut -d' ' -f1)" ] ||
    { echo "$zip on the release is not the zip signed here" >&2; exit 1; }
gh release delete-asset "$tag" "$unsigned" -R "$repo" --yes
# The brew workflow starts when the release is published.
gh release edit "$tag" -R "$repo" --draft=false --latest
echo "$tag is published with $zip"

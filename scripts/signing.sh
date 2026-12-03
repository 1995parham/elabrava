#!/bin/sh
# Puts the "Elabrava Signing" identity in a keychain of its own for CI, so
# `just app` signs a release with it and macOS keeps a person's folder
# permissions across updates. The PKCS#12 file and its password come from
# the secrets ELABRAVA_SIGNING_P12 (base64) and ELABRAVA_SIGNING_PASSWORD;
# their source is gopass `macos/elabrava-signing`.
set -eu

: "${ELABRAVA_SIGNING_P12:?the secret ELABRAVA_SIGNING_P12 is not set}"
: "${ELABRAVA_SIGNING_PASSWORD:?the secret ELABRAVA_SIGNING_PASSWORD is not set}"

keychain="${RUNNER_TEMP:?}/signing.keychain-db"
password=$(uuidgen)
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$password" "$keychain"

printf '%s' "$ELABRAVA_SIGNING_P12" | base64 -d > "$RUNNER_TEMP/signing.p12"
security import "$RUNNER_TEMP/signing.p12" -k "$keychain" -f pkcs12 -P "$ELABRAVA_SIGNING_PASSWORD" -T /usr/bin/codesign
rm "$RUNNER_TEMP/signing.p12"
# codesign may use the key without a dialog.
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" > /dev/null
# The keychain joins the search list, where `security find-identity` looks.
existing=$(security list-keychains -d user | tr -d '" ')
# One keychain path per line, with no spaces on a runner: split them.
# shellcheck disable=SC2086
security list-keychains -d user -s "$keychain" $existing
security find-identity -p codesigning "$keychain" | grep -q '"Elabrava Signing"'

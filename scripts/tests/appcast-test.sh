#!/bin/zsh
# scripts/appcast.sh writes a valid feed whose one item carries the signature, size and URL.
set -euo pipefail
ROOT=${0:A:h:h:h}
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
zsh "$ROOT/scripts/appcast.sh" 0.5.0 5 "https://example.invalid/r/v0.5.0/Heirloom-0.5.0.zip" \
    'sparkle:edSignature="c2lnbmF0dXJl" length="12345"' > "$T/appcast.xml"
xmllint --noout "$T/appcast.xml" && echo "ok   well-formed"
check() { grep -qF -- "$1" "$T/appcast.xml" && echo "ok   $2" || { echo "FAIL $2"; exit 1; } }
check '<sparkle:version>5</sparkle:version>' "build number"
check '<sparkle:shortVersionString>0.5.0</sparkle:shortVersionString>' "version"
check 'url="https://example.invalid/r/v0.5.0/Heirloom-0.5.0.zip"' "download URL"
check 'sparkle:edSignature="c2lnbmF0dXJl" length="12345"' "signature and size"
check '<sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>' "macOS floor"
# A signature line that is not sign_update's output is refused.
if zsh "$ROOT/scripts/appcast.sh" 0.5.0 5 "https://x/y.zip" 'garbage' >/dev/null 2>&1; then
    echo "FAIL accepted a bad signature line"; exit 1
fi
echo "ok   bad signature refused"

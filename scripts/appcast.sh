#!/bin/zsh
# Prints the Sparkle update feed (appcast.xml) for one release.
#
#   scripts/appcast.sh VERSION BUILD ZIP_URL 'sparkle:edSignature="…" length="…"'
#
# The last argument is what Sparkle's sign_update prints for the zip. The feed is uploaded to
# the GitHub release next to the zip; the app reads releases/latest/download/appcast.xml.
set -euo pipefail
(( $# == 4 )) || { echo "usage: appcast.sh VERSION BUILD ZIP_URL SIGNATURE_ATTRIBUTES" >&2; exit 2; }
VERSION=$1 BUILD=$2 URL=$3 SIGNED=$4
[[ $SIGNED =~ '^sparkle:edSignature="[A-Za-z0-9+/=]+" length="[0-9]+"$' ]] \
    || { echo "Not sign_update output: $SIGNED" >&2; exit 1; }
[[ $VERSION =~ '^[0-9]+(\.[0-9]+)*$' && $BUILD =~ '^[0-9]+$' ]] || { echo "Bad version or build." >&2; exit 1; }
DATE=$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")
cat <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Heirloom</title>
    <item>
      <title>Heirloom $VERSION</title>
      <pubDate>$DATE</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>
      <enclosure url="$URL" $SIGNED type="application/octet-stream"/>
    </item>
  </channel>
</rss>
XML

#!/bin/bash
# Sets version and sha256 in a Homebrew cask file: update-cask.sh <cask.rb> <version> <sha256>.
# The release workflow runs it on Linux, on a checkout of the tap. Only those two lines change.
set -euo pipefail
(( $# == 3 )) || { echo "usage: $0 <cask.rb> <version> <sha256>" >&2; exit 2; }
CASK="$1" VERSION="$2" SHA="$3"
[[ -f "$CASK" ]] || { echo "$CASK not found" >&2; exit 1; }
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]] || { echo "bad version: $VERSION" >&2; exit 1; }
[[ "$SHA" =~ ^[0-9a-f]{64}$ ]] || { echo "bad sha256: $SHA" >&2; exit 1; }
# Both lines must exist, or sed would succeed without changing anything.
grep -q '^  version "' "$CASK" && grep -q '^  sha256 "' "$CASK" || { echo "$CASK has no version or sha256 line" >&2; exit 1; }
# GNU and BSD sed agree on -i only when it has a suffix.
sed -i.bak -E -e "s/^  version \".*\"/  version \"$VERSION\"/" -e "s/^  sha256 \".*\"/  sha256 \"$SHA\"/" "$CASK"
rm "$CASK.bak"

#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NODE_VERSION="24.22.3"
ARCHIVE="node-v${NODE_VERSION}-darwin-x64.tar.gz"
DEST="$ROOT/.build/node-${NODE_VERSION}"

if [[ -x "$DEST/node" ]]; then
  echo "Node already available: $DEST/node ($("$DEST/node" --version))"
  exit 0
fi

BASE_URL="https://nodejs.org/dist/v${NODE_VERSION}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "Downloading Node v${NODE_VERSION} (darwin-x64) and checksums..."
/usr/bin/curl -fsSL --max-time 120 "$BASE_URL/SHASUMS256.txt" -o "$TMP/SHASUMS256.txt"
/usr/bin/curl -fsSL --max-time 300 "$BASE_URL/$ARCHIVE" -o "$TMP/$ARCHIVE"

EXPECTED="$(awk -v file="$ARCHIVE" '$2 == file { print $1 }' "$TMP/SHASUMS256.txt" | head -1)"
ACTUAL="$(/usr/bin/shasum -a 256 "$TMP/$ARCHIVE" | awk '{ print $1 }')"
if [[ -z "$EXPECTED" || "$EXPECTED" != "$ACTUAL" ]]; then
  echo "SHA-256 verification failed for $ARCHIVE" >&2
  exit 1
fi

/usr/bin/tar -xzf "$TMP/$ARCHIVE" -C "$TMP"
mkdir -p "$DEST"
cp "$TMP/node-v${NODE_VERSION}-darwin-x64/bin/node" "$DEST/node"
cp "$TMP/node-v${NODE_VERSION}-darwin-x64/LICENSE" "$DEST/LICENSE"
chmod 755 "$DEST/node"
"$DEST/node" --version
echo "Prepared $DEST/node"

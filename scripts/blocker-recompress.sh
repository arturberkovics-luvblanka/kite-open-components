#!/bin/bash
# Recompresses Resources/Blocker/*.lzma with stronger xz settings than Apple's encoder
# (level 6, 8 MiB dictionary) offers: a 16 MiB dictionary covers a whole rule list, which
# makes the bundled data ~190 KB (5.5 %) smaller. The decompressed bytes are unchanged
# (checked here, and manifest.json holds their sha256), and Apple's decoder
# (NSData.decompressed(using: .lzma), DataCodec.read) reads the result at the same speed.
# Run by scripts/blocker-build-data.sh; safe to run again (keeps a file unless it shrinks).
#
#   bash scripts/blocker-recompress.sh [folder]      needs `xz` (brew install xz)
set -euo pipefail
DIR="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/Resources/Blocker}"
command -v xz >/dev/null 2>&1 || { echo "note: xz not found; $DIR keeps Apple's LZMA output (~190 KB larger)" >&2; exit 0; }
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
before=0; after=0
for file in "$DIR"/*.lzma; do
  [ -f "$file" ] || continue
  size="$(stat -f %z "$file")"; before=$((before + size)); best="$size"
  xz -dc "$file" > "$TMP/raw"
  # Two literal models: xz's default, and lc=4/pb=0 (better for some of the JSON lists).
  for options in "preset=9e,dict=16MiB" "preset=9e,dict=16MiB,lc=4,pb=0"; do
    xz --format=xz --check=none --lzma2="$options" -c "$TMP/raw" > "$TMP/try"
    try="$(stat -f %z "$TMP/try")"
    if [ "$try" -lt "$best" ] && xz -dc "$TMP/try" | cmp -s - "$TMP/raw"; then
      cp "$TMP/try" "$TMP/best"; best="$try"
    fi
  done
  if [ "$best" -lt "$size" ]; then cat "$TMP/best" > "$file"; fi
  after=$((after + best))
done
echo "Blocker data: $before -> $after bytes"

#!/bin/bash
# Prints the profile selected in .dotter/local.toml (a directory under profiles/).
set -euo pipefail

REPO="${REPO:-$(cd "$(dirname "$0")/.." && pwd)}"
LOCAL="$REPO/.dotter/local.toml"

if [ ! -f "$LOCAL" ]; then
  echo "no $LOCAL: create it with 'packages = [\"work\"]' or 'packages = [\"personal\"]'" >&2
  exit 1
fi

found=()
for dir in "$REPO"/profiles/*/; do
  name="$(basename "$dir")"
  if grep -E '^packages' "$LOCAL" | grep -qE "\"$name\""; then
    found+=("$name")
  fi
done

if [ "${#found[@]}" -ne 1 ]; then
  echo "$LOCAL must select exactly one profile from profiles/ (found: ${found[*]:-none})" >&2
  if [ "${#found[@]}" -eq 0 ]; then
    echo "profiles/work is gitignored: on a new work machine, restore it from your private backup first" >&2
  fi
  exit 1
fi

echo "${found[0]}"

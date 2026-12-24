#!/bin/bash
# Prints "source<TAB>target<TAB>type" for every file mapping that applies to a
# profile: the [base.files] and [<profile>.files] sections of global.toml.
# Handles `"src" = "~/t"` and inline tables with target/type in any order.
# Usage: mappings.sh <global.toml> <profile>
set -euo pipefail

awk -F'"' -v profile="$2" '
  /^\[/ {
    section = $0
    sub(/^\[/, "", section)
    sub(/\].*$/, "", section)
    next
  }
  section != "base.files" && section != profile ".files" { next }
  /^"[^"]+" *= */ {
    type = ""
    if (match($0, /type *= *"[^"]+"/)) {
      type = substr($0, RSTART, RLENGTH)
      sub(/^type *= *"/, "", type)
      sub(/"$/, "", type)
    }
    if (match($0, /target *= *"[^"]+"/)) {
      target = substr($0, RSTART, RLENGTH)
      sub(/^target *= *"/, "", target)
      sub(/"$/, "", target)
    } else {
      target = $4
    }
    print $2 "\t" target "\t" type
  }
' "$1"

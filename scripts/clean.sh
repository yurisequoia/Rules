#!/usr/bin/env bash
# 用法：clean.sh <file>

set -euo pipefail

if [[ $# -ne 1 ]]; then
    echo "用法：clean.sh <file>" >&2
    exit 1
fi

FILE="$1"

awk '
    # SukkaW/Surge Build/constants/description.ts defines the marker used in
    # bare domain lists and DOMAIN rules. Match the full signature after
    # normalizing its historical digit substitutions and separators.
    function is_upstream_marker(line) {
        line = tolower(line)
        sub(/^[[:space:]]*(domain[[:space:]]*,[[:space:]]*)?/, "", line)
        if (!sub(/\.skk\.moe\.?[[:space:]]*$/, "", line)) {
            return 0
        }

        gsub(/1/, "i", line)
        gsub(/3/, "e", line)
        gsub(/4/, "a", line)
        gsub(/5/, "s", line)
        gsub(/7/, "t", line)
        gsub(/[._-]+/, "_", line)
        return line ~ /^this_ruleset_is_made_by_sukkaw(_ruleset)?$/
    }

    /^#/                     { next }
    /^[[:space:]]*$/         { next }
    is_upstream_marker($0)   { next }
    !seen[$0]++
' "$FILE" > "${FILE}.tmp" && mv "${FILE}.tmp" "$FILE"

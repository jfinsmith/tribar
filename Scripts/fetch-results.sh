#!/bin/bash
# Pulls the end-to-end results out of a CI run's logs. Usage: Scripts/fetch-results.sh <run id> <output dir>
set -euo pipefail
RUN="$1"; OUT="$2"; REPO="${TRIBAR_REPO:-jfinsmith/tribar}"
mkdir -p "$OUT"
gh run view "$RUN" -R "$REPO" --json jobs --jq '.jobs[] | select(.name | startswith("smoke")) | "\(.databaseId) \(.name)"' |
while read -r id name; do
    label=$(echo "$name" | sed -E 's/.*\((.*)\)/\1/; s/, /-/g')
    mkdir -p "$OUT/$label"
    gh run view --job "$id" -R "$REPO" --log 2>/dev/null > "$OUT/$label/job.log" || true
    awk -F'\t' '{print $3}' "$OUT/$label/job.log" | sed -E 's/^[^ ]+ //' |
        sed -n '/^=====BEGIN-RESULTS=====$/,/^=====END-RESULTS=====$/p' | grep -v '=====' > "$OUT/$label/results.b64" || true
    if [ -s "$OUT/$label/results.b64" ]; then
        base64 -d "$OUT/$label/results.b64" | tar -C "$OUT/$label" -xzf - && rm "$OUT/$label/results.b64"
    fi
    awk -F'\t' '$2 ~ /End-to-end/ {print $3}' "$OUT/$label/job.log" | cut -c30- | grep -E "PASS|FAIL|passed,|note:" > "$OUT/$label/summary.txt" || true
    echo "== $label: $(grep -E 'passed,' "$OUT/$label/summary.txt" || echo 'no summary')"
    grep FAIL "$OUT/$label/summary.txt" || true
done

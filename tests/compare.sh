#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
for version in beta84 beta85; do
  mkdir "$tmp/$version"
  cp "tests/$version/"package*.json tests/compare.mjs "$tmp/$version/"
  (
    cd "$tmp/$version"
    npm ci --legacy-peer-deps --ignore-scripts --no-audit --no-fund
    node compare.mjs rows.json
  )
done
cmp "$tmp/beta84/rows.json" "$tmp/beta85/rows.json"
cp "$tmp/beta85/rows.json" tests/compare.zig "$tmp/"
cd "$tmp"
zig test --dep alchemy_output -Mroot=compare.zig -Malchemy_output="$root/src/root.zig"

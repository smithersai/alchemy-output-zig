#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp examples/preview.zig "$tmp/"
compile() {
  zig build-exe --dep alchemy_output -Mroot="$tmp/preview.zig" -Malchemy_output=src/root.zig -femit-bin="$tmp/preview"
}
check() {
  compile
  "$tmp/preview" >"$tmp/actual"
  printf '%s\n' "$1" | diff -u - "$tmp/actual"
}
check 'alpha,beta'
sed -i 's/"beta"/"gamma"/' "$tmp/preview.zig"
check 'alpha,gamma'
sed -i 's/\.key = "engine"/.key = "other"/' "$tmp/preview.zig"
compile
if "$tmp/preview" >"$tmp/stdout" 2>"$tmp/error"; then
  echo "An absent input must fail" >&2
  exit 1
fi
test ! -s "$tmp/stdout"
grep -qF 'MissingSource' "$tmp/error"
cp examples/preview.zig "$tmp/"
check 'alpha,beta'
echo "PASS standalone consumer, edit, missing resource, restoration"

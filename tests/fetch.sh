#!/bin/sh
set -eu
cd "$(dirname "$0")"
# Each renderer gets its own React peer. Use the root package entry from
# npm's lockfile to avoid maintaining a duplicate dependency manifest.
for version in 19.3.1 19.3.0 19.2.7; do
  dir="node_modules/reference-$version"
  mkdir -p "$dir"
  cp "package-lock-$version.json" "$dir/package-lock.json"
  node -p "JSON.stringify(require('./$dir/package-lock.json').packages[''])" >"$dir/package.json"
  npm ci --prefix "$dir" --ignore-scripts --no-audit --no-fund
done

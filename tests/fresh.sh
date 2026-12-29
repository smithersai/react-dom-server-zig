#!/bin/sh
# Force a test run when the library has not changed since the previous build.
set -eu
cache=$(mktemp -d)
trap 'rm -rf -- "$cache"' EXIT
zig build test --summary all --cache-dir "$cache"

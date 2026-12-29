#!/bin/sh
# Three commands inherit a file position instead of three fresh pipes.
set -eu
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

render() {
    printf '{"mode":"static","root":{"element":{"tag":"p","children":[{"text":"%s"}]}}}\n' "$1" | ./zig-out/bin/react-markup
}

render first >"$dir/first"
render second >"$dir/second"
test -s "$dir/first"
test -s "$dir/second"
if cmp -s "$dir/first" "$dir/second"; then
    echo "Expected distinct command outputs" >&2
    exit 1
fi
cat "$dir/first" "$dir/second" "$dir/first" >"$dir/expected"
{
    render first
    render second
} >"$dir/actual"
render first >>"$dir/actual"
cmp "$dir/expected" "$dir/actual"

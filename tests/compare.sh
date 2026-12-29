#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
node tests/compare.mjs
node tests/cli.mjs

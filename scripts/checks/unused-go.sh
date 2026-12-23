#!/usr/bin/env bash
set -euo pipefail

cd "$(git rev-parse --show-toplevel)/go-server"
unused="$(go run golang.org/x/tools/cmd/deadcode@v0.54.0 ./cmd/...)"
unused="$(grep -v '^internal/gen/' <<< "$unused" || true)"
if [ -n "$unused" ]; then
  printf '%s\n\nDelete these functions and their tests. The server never calls them.\n' "$unused" >&2
  exit 1
fi
echo "No unused Go functions found."

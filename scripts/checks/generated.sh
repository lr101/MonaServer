#!/usr/bin/env bash
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"
paths=(go-server/internal/gen flutter/api flutter/lib)
before="$(git status --porcelain -- "${paths[@]}"; git diff -- "${paths[@]}")"
bash scripts/generate.sh "${1:-all}"
after="$(git status --porcelain -- "${paths[@]}"; git diff -- "${paths[@]}")"
if [ "$before" != "$after" ]; then
  { git diff --name-only -- "${paths[@]}"; git ls-files --others --exclude-standard -- "${paths[@]}"; } >&2
  echo "Generated code was out of date. It is regenerated now: commit the changes. Change the source or template, never the generated file." >&2
  exit 1
fi
echo "Generated code is up to date."

#!/usr/bin/env bash
set -euo pipefail

problems="$(jq --raw-output '
  .changes as $changes
  | to_entries[]
  | .key as $job
  | .value.result as $result
  | select($result != "success" and ($result != "skipped" or $changes.result != "success" or $changes.outputs[$job] != "false"))
  | "\($job): \($result)"
' <<< "$NEEDS")"
if [ -n "$problems" ]; then
  printf 'These checks did not pass:\n%s\n' "$problems" >&2
  exit 1
fi
echo "Every check that applies to this pull request passed."

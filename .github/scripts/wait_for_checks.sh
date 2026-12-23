#!/usr/bin/env bash
set -euo pipefail

: "${REPOSITORY:?}" "${HEAD_SHA:?}" "${SELF:?}"
runs() {
  gh api --paginate "repos/$REPOSITORY/actions/runs?head_sha=$HEAD_SHA&event=pull_request&per_page=100" \
    --jq '.workflow_runs[] | [.workflow_id, .run_number, .status, (.conclusion // ""), .name] | @tsv' |
    sort -t "$(printf '\t')" -k1,1 -k2,2nr | awk -F '\t' -v self="$SELF" '$5 != self && !seen[$1]++'
}

sleep "${SETTLE_SECONDS:-30}"
for _ in $(seq "${ATTEMPTS:-160}"); do
  if ! current="$(runs)"; then sleep "${POLL_SECONDS:-30}"; continue; fi
  if ! awk -F '\t' '$3 != "completed" { found = 1 } END { exit !found }' <<< "$current"; then
    failed="$(awk -F '\t' 'NF && $4 != "success" && $4 != "skipped" { print $5 ": " $4 }' <<< "$current")"
    if [ -n "$failed" ]; then
      printf 'These workflows did not pass:\n%s\nFix them, then rerun this check.\n' "$failed" >&2
      exit 1
    fi
    echo "Every workflow that applies to this pull request passed."
    exit 0
  fi
  sleep "${POLL_SECONDS:-30}"
done
echo "The other workflows did not finish in time. Rerun this check when they have." >&2
exit 1

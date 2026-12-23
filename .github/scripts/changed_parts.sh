#!/usr/bin/env bash
set -euo pipefail

base="$1" head="$2"
part() {
  local name="$1"
  shift
  local status=0
  git diff --quiet "$base" "$head" -- "$@" .github/workflows/pull-request.yml .github/scripts .github/actions || status=$?
  case "$status" in
    0) echo "$name=false" ;;
    1) echo "$name=true" ;;
    *) exit "$status" ;;
  esac
}

part admin go-server/VERSION admin-web api mise.toml .github/workflows/build-admin-web.yml
part app go-server/VERSION flutter api scripts mise.toml codemagic.yaml .github/workflows/build-flutter.yml
part server go-server api scripts mise.toml .github/workflows/build-go-docker.yml .github/workflows/publish-go-docker.yml
part browser flutter go-server api testdata scripts/e2e.sh compose.yaml mise.toml .github/workflows/e2e.yml
part deployment Dockerfile .dockerignore compose.yaml .env.example deploy admin-web go-server flutter api .github/workflows/build-deployment.yml

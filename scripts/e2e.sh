#!/usr/bin/env bash
set -euo pipefail

if [ -z "${E2E_DATABASE_URL:-}" ]; then
  echo "Set E2E_DATABASE_URL to a disposable PostGIS database, for example postgres://test:test@127.0.0.1:5432/e2e?sslmode=disable" >&2
  exit 2
fi

cd "$(git rev-parse --show-toplevel)"
api_url=http://127.0.0.1:8081
ports=(8081 8090 9100 4173)
fixture_dir=""
if [ "${1:-}" = serve ]; then
  E2E_SKIP_WEB_BUILD=1
  ports=(8081 8090 9100)
  fixture_dir="$PWD/testdata"
fi
for port in "${ports[@]}"; do
  if (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then
    echo "Port $port is in use. Stop the process that owns it first." >&2
    exit 2
  fi
done

work_dir="$(mktemp -d)"
logs="${E2E_LOG_DIR:-$work_dir}"
mkdir -p "$logs" "$work_dir/objects"
processes=()
container=""
stop() {
  [ "${#processes[@]}" -eq 0 ] || kill "${processes[@]}" 2>/dev/null || true
  [ -z "$container" ] || docker rm --force "$container" >/dev/null
  wait
  rm -rf "$work_dir"
}
trap stop EXIT

wait_for() {
  for _ in $(seq 60); do
    if curl --fail --silent --output /dev/null "$1"; then return; fi
    sleep 1
  done
  echo "$1 did not become ready; see $logs" >&2
  tail -n 20 "$logs"/*.log >&2
  exit 1
}

export RUSTFS_ACCESS_KEY RUSTFS_SECRET_KEY REPORT_HMAC_KEY TESTDATA_PASSWORD
RUSTFS_ACCESS_KEY="$(openssl rand -hex 16)"
RUSTFS_SECRET_KEY="$(openssl rand -hex 32)"
REPORT_HMAC_KEY="$(openssl rand -hex 32)"
TESTDATA_PASSWORD="$(openssl rand -hex 12)"
export RUSTFS_CORS_ALLOWED_ORIGINS=http://127.0.0.1:4173,http://localhost:4173

if [ -z "${E2E_SKIP_WEB_BUILD:-}" ]; then
  E2E_API_URL="$api_url" mise run flutter-build-web &
  web_build=$!
fi
(cd go-server && mise exec -- go build -o "$work_dir/server" ./cmd/server)

if command -v rustfs >/dev/null; then
  RUSTFS_ADDRESS=127.0.0.1:9100 RUSTFS_CONSOLE_ENABLE=false \
    rustfs server "$work_dir/objects" >"$logs/rustfs.log" 2>&1 &
  processes+=($!)
else
  image="$(sed -n 's/^ *image: \(rustfs\/rustfs:.*\)$/\1/p' compose.yaml)"
  container="$(docker run --detach --publish 127.0.0.1:9100:9000 \
    --env RUSTFS_ACCESS_KEY --env RUSTFS_SECRET_KEY --env RUSTFS_CORS_ALLOWED_ORIGINS \
    --env RUSTFS_VOLUMES=/data --env RUSTFS_CONSOLE_ENABLE=false "$image")"
fi
wait_for http://127.0.0.1:9100/health/ready

DATABASE_URL="$E2E_DATABASE_URL" PORT=8081 ADMIN_LISTEN_ADDR=127.0.0.1:8090 \
  RUSTFS_ENDPOINT=127.0.0.1:9100 RUSTFS_EXTERNAL_ENDPOINT=127.0.0.1:9100 RUSTFS_BUCKET=monaserver \
  "$work_dir/server" >"$logs/server.log" 2>&1 &
processes+=($!)
wait_for "$api_url/public/api-docs"

psql "$E2E_DATABASE_URL" --quiet --set ON_ERROR_STOP=1 --set password="$TESTDATA_PASSWORD" --file testdata/accounts.sql
TEST_API_URL="$api_url" TESTDATA_OUTPUT_DIR="${fixture_dir:-$work_dir}" node testdata/seed.mjs
if [ "${1:-}" = serve ]; then
  echo "API $api_url and storage http://127.0.0.1:9100 are running. Press Ctrl+C to stop them."
  wait "${processes[@]}"
fi
set -a
# shellcheck source=/dev/null
source "$work_dir/.env.test"
set +a
[ -z "${web_build:-}" ] || wait "$web_build"

cd flutter/e2e
E2E_API_URL="$api_url" E2E_DATA_PATH="$work_dir/test-data.json" npx playwright test "$@"

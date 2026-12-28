#!/usr/bin/env bash
set -euo pipefail

die() {
  echo "render-nginx-master-config: $*" >&2
  exit 1
}

output_file=${1:-${DEV_NGINX_CONFIG_FILE:-}}
[[ -n "$output_file" ]] || die 'pass an output file or set DEV_NGINX_CONFIG_FILE'

runtime_dir=${DEV_NGINX_RUNTIME_DIR:-/tmp/serve-dev-worktree/nginx}
case "$runtime_dir" in
  /*) ;;
  *) die 'DEV_NGINX_RUNTIME_DIR must be an absolute path' ;;
esac
case "$runtime_dir" in
  *[!A-Za-z0-9_./-]*) die 'DEV_NGINX_RUNTIME_DIR contains shell-special characters' ;;
esac

nginx_port=${DEV_NGINX_PORT:-18080}
case "$nginx_port" in
  ''|*[!0-9]*) die 'DEV_NGINX_PORT must be a TCP port' ;;
esac
normalized_port=$(printf '%s' "$nginx_port" | sed 's/^0*//')
normalized_port=${normalized_port:-0}
if [[ "$normalized_port" == 0 || ${#normalized_port} -gt 5 || ( ${#normalized_port} -eq 5 && "$normalized_port" > 65535 ) ]]; then
  die 'DEV_NGINX_PORT must be between 1 and 65535'
fi
nginx_port=$normalized_port

worktree_dir="$runtime_dir/worktrees"
log_dir="$runtime_dir/logs"
mkdir -p -- "$worktree_dir" "$log_dir" "$(dirname -- "$output_file")"
if [[ ! -e "$worktree_dir/.empty.conf" ]]; then
  printf '# Kept so nginx can load an empty worktree registry.\n' > "$worktree_dir/.empty.conf"
fi

temporary_file="$output_file.tmp.$$"
cleanup() {
  rm -f -- "$temporary_file"
}
trap cleanup EXIT HUP INT TERM

cat > "$temporary_file" <<EOF
user nobody nogroup;
worker_processes 1;
pid $runtime_dir/nginx.pid;
error_log $log_dir/error.log warn;

events {
    worker_connections 1024;
}

http {
    server_names_hash_bucket_size 128;
    include /etc/nginx/mime.types;
    default_type application/octet-stream;

    types {
        application/javascript mjs;
        application/json map;
        font/ttf ttf;
        font/otf otf;
    }

    map \$http_x_forwarded_proto \$dev_forwarded_proto {
        default \$http_x_forwarded_proto;
        "" \$scheme;
    }

    sendfile on;
    tcp_nopush on;
    tcp_nodelay on;
    gzip on;
    gzip_static on;
    gzip_vary on;
    gzip_comp_level 5;
    gzip_min_length 256;
    gzip_proxied any;
    gzip_types
        text/plain
        text/css
        text/javascript
        application/javascript
        application/json
        application/manifest+json
        application/wasm
        image/svg+xml
        font/ttf
        font/otf;
    client_max_body_size 25m;
    log_format dev_safe '\$remote_addr [\$time_local] "\$request_method \$uri \$server_protocol" \$status \$body_bytes_sent';
    access_log $log_dir/access.log dev_safe;

    server {
        listen $nginx_port default_server;
        server_name _;
        return 404;
    }

    include $worktree_dir/*.conf;
}
EOF

mv -- "$temporary_file" "$output_file"
trap - EXIT HUP INT TERM

# syntax=docker/dockerfile:1
FROM --platform=$BUILDPLATFORM golang:1.27.5-alpine AS api-build
WORKDIR /src
RUN apk add --no-cache git ca-certificates
COPY go-server/go.mod go-server/go.sum ./
RUN --mount=type=cache,target=/go/pkg/mod go mod download
COPY go-server/ ./
ARG TARGETOS
ARG TARGETARCH
RUN --mount=type=cache,target=/root/.cache/go-build CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH go build -trimpath -ldflags='-s -w' -o /out/monaserver ./cmd/server
RUN --mount=type=cache,target=/root/.cache/go-build CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH go build -trimpath -ldflags='-s -w' -o /out/backfill-thumbnails ./cmd/backfill-thumbnails

FROM --platform=$BUILDPLATFORM node:26.15.1-alpine AS admin-build
WORKDIR /app
COPY admin-web/package.json admin-web/package-lock.json ./
RUN --mount=type=cache,target=/root/.npm npm ci --no-audit --no-fund
COPY admin-web/ ./
RUN npm run build && \
    find dist -type f \( -name '*.js' -o -name '*.css' -o -name '*.html' -o -name '*.json' -o -name '*.svg' \) -size +256c -exec gzip -9 -k {} +

FROM --platform=$BUILDPLATFORM debian:trixie-slim AS web-build
ARG FLUTTER_VERSION=3.50.4
ARG FLUTTER_SHA256=42e2c5ae1fb14b1653570b17d5f7b30d11cc3fb412d03e695ef8150bb8abf468
ENV FLUTTER_ROOT=/opt/flutter
ENV PATH=${FLUTTER_ROOT}/bin:${FLUTTER_ROOT}/bin/cache/dart-sdk/bin:${PATH}
RUN set -eux; apt-get update; apt-get install -y --no-install-recommends bash ca-certificates curl git libglu1-mesa unzip xz-utils zip; \
    curl --fail --silent --show-error --location "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${FLUTTER_VERSION}-stable.tar.xz" --output /tmp/flutter.tar.xz; \
    echo "${FLUTTER_SHA256}  /tmp/flutter.tar.xz" | sha256sum --check; \
    tar --no-same-owner -xJf /tmp/flutter.tar.xz -C /opt; flutter config --enable-web; flutter precache --web; \
    rm -f /tmp/flutter.tar.xz; rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY flutter/pubspec.* ./
COPY flutter/api ./api
RUN flutter pub get
COPY flutter/ ./
RUN flutter build web --wasm --release --no-pub --dart-define=API_HOST_FROM_PAGE=true && \
    dart run tool/generate_offline_web.dart build/web && \
    test -s build/web/main.dart.js && test -s build/web/main.dart.mjs && test -s build/web/main.dart.wasm && \
    find build/web -type f \( -name '*.js' -o -name '*.mjs' -o -name '*.wasm' -o -name '*.css' -o -name '*.html' -o -name '*.json' -o -name '*.svg' -o -name '*.ttf' -o -name '*.otf' \) -size +256c -exec gzip -9 -k {} +

FROM nginx:1.31-alpine
RUN mkdir -p /tmp/nginx/client /tmp/nginx/proxy /tmp/nginx/fastcgi /tmp/nginx/uwsgi /tmp/nginx/scgi /tmp/nginx/cache && \
    chown -R nginx:nginx /tmp/nginx
COPY --from=api-build /out/monaserver /app/monaserver
COPY --from=api-build /out/backfill-thumbnails /app/backfill-thumbnails
COPY --from=web-build /app/build/web/ /srv/web/
COPY --from=admin-build /app/dist/ /srv/admin/
COPY deploy/nginx.conf /etc/nginx/nginx.conf
COPY deploy/entrypoint.sh /app/entrypoint.sh
RUN chmod +x /app/entrypoint.sh
USER nginx
EXPOSE 8081 8082 8083
HEALTHCHECK --interval=15s --timeout=3s --start-period=30s --retries=3 CMD wget -q -O /dev/null http://127.0.0.1:8081/healthz || exit 1
ENTRYPOINT ["/app/entrypoint.sh"]

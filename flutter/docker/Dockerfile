# ==========================================
# Stage 1: Build the Flutter Web App
# ==========================================
# Install the exact stable SDK used by the repository.
FROM debian:trixie-slim AS build

ARG FLUTTER_VERSION=3.50.4
ARG FLUTTER_SHA256=42e2c5ae1fb14b1653570b17d5f7b30d11cc3fb412d03e695ef8150bb8abf468

ENV FLUTTER_ROOT=/opt/flutter
ENV PATH=${FLUTTER_ROOT}/bin:${FLUTTER_ROOT}/bin/cache/dart-sdk/bin:${PATH}

# The SDK archive contains a Git repository owned by its archive UID. Extract
# it without preserving that ownership so Git accepts it when Flutter runs as
# root during the image build.
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
      bash \
      ca-certificates \
      curl \
      git \
      libglu1-mesa \
      unzip \
      xz-utils \
      zip; \
    archive="/tmp/flutter.tar.xz"; \
    curl --fail --silent --show-error --location \
      "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${FLUTTER_VERSION}-stable.tar.xz" \
      --output "$archive"; \
    echo "${FLUTTER_SHA256}  ${archive}" | sha256sum --check; \
    tar --no-same-owner -xJf "$archive" --directory /opt; \
    flutter config --enable-web; \
    flutter precache --web; \
    rm -f "$archive"; \
    rm -rf /var/lib/apt/lists/*

# Set the working directory inside the container
WORKDIR /app

# Copy pubspec files first to leverage Docker cache for dependencies
COPY pubspec.* ./
COPY api ./api
RUN flutter pub get

# Copy the rest of your app's source code
COPY . .

# Flutter's --wasm build includes both the Wasm build and a dart2js fallback.
# flutter_bootstrap.js selects the first compatible build in the browser.
ARG API_HOST=https://stick-it.lr-projects.de
RUN flutter build web --wasm --release --no-pub --dart-define=API_HOST="${API_HOST}" && \
    dart run tool/generate_offline_web.dart build/web

# Fail the image build if a future Flutter/toolchain change drops either
# browser variant or the runtime configuration assets.
RUN set -eux; \
    test -s build/web/main.dart.js; \
    test -s build/web/main.dart.mjs; \
    test -s build/web/main.dart.wasm; \
    test -s build/web/assets/config; \
    test -s build/web/assets/config.dev; \
    find build/web -type f \( -name '*.js' -o -name '*.mjs' -o -name '*.wasm' -o -name '*.css' -o -name '*.html' -o -name '*.json' -o -name '*.svg' -o -name '*.ttf' -o -name '*.otf' \) -size +256c -exec gzip -9 -k {} +

# ==========================================
# Stage 2: Serve the App with Nginx
# ==========================================
# Use a lightweight Nginx image
FROM nginx:alpine

# Copy the static-file Nginx configuration.
COPY docker/nginx.conf /etc/nginx/nginx.conf

# Copy the compiled web files from the 'build' stage to Nginx's public folder
COPY --from=build /app/build/web /usr/share/nginx/html

# Expose port 80 to the outside world
EXPOSE 80

CMD ["nginx", "-g", "daemon off;"]

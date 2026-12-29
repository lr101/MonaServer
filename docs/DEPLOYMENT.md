# Compose deployment

The root `compose.yaml` builds the Go API, Flutter web app, and admin web app
into one image. The Go API listens internally on port 8080, the public UI on
8081, the loopback admin UI on 8082, and the private Traefik admin UI on 8083.
PostGIS and RustFS remain separate stateful containers.
Traefik routes port 8081 publicly at `app.lr-projects.de` and port 8083 only
through its private entrypoint at `admin.thinkpad.lr-project.de`. The Go
listener is never published. A second admin web listener binds to host
loopback at `127.0.0.1:8082` for local access and answers only to `localhost`
and `127.0.0.1`. Both proxy `/api/v3/admin/` to a separate Go admin listener on
port 8090 inside the container. The public web listener proxies consumer `/api/`
requests, rejects admin API paths, and serves signed object downloads at
`/monaserver/` on the same public origin.

**The admin UI has no login.** Everyone who can open it can read user emails,
change accounts, and send emails. Only the network protects it: bind
`ADMIN_TRAEFIK_ENTRYPOINT` to the VPN address, never to a public one. Other
containers on `TRAEFIK_NETWORK` can also reach port 8083 directly, so attach
only trusted services to that network.

1. Create a Docker network shared with your existing Traefik instance:
   `docker network create traefik` (skip if it already exists). Set
   `TRAEFIK_NETWORK` if its name differs. Traefik needs its Docker provider,
   a public `websecure` entrypoint and a separate `websecure-internal`
   entrypoint bound only to the VPN address. Configure TLS
   certificates for both hostnames. Private DNS alone is insufficient to
   restrict access to the admin router. Keep
   Traefik's default forwarding-header trust policy, so untrusted clients
   cannot supply their own `X-Forwarded-For`. The app trusts only its local
   nginx proxy when interpreting that header.
2. Copy `.env.example` to `.env`, replace every example credential, and set
   `WEB_HOST` to the public HTTPS hostname. Keep `.env` private and back it up
   with the database and RustFS volumes. Use URL-safe characters in the
   database password because it appears in `DATABASE_URL`. Set that variable
   to the address of your PostGIS service; the image uses it as supplied. When
   unset, it builds a URL for the bundled `db` service. Both services and the
   app read values from the ignored `.env` file. Compose derives the email
   login callback as `https://${WEB_HOST}/#/email-login/callback`, so email
   links use the same public hostname as the consumer web app.
3. Run `docker compose pull app db rustfs` followed by
   `docker compose up -d --wait`. CI publishes the combined app image to
   `ghcr.io/lr101/monaserver-app:develop`; main publishes the current version
   tag and `latest`. Set `APP_IMAGE` to a version tag for a fixed release. To
   build locally, run
   `docker compose up --build -d --wait`. The first local build downloads the
   pinned Flutter SDK and compiles the Wasm and JavaScript web variants.
4. Open `https://app.lr-projects.de` publicly and
   `https://admin.thinkpad.lr-project.de` on the private network. The local
   loopback port remains available for troubleshooting.

Set `DATABASE_URL` in `.env` to use a PostGIS service outside this Compose
project; the image honors an explicit URL and only builds a URL for the bundled
`db` service when it is unset. The server creates the `monaserver` bucket and
applies migrations at startup.
Presigned image URLs use `https://WEB_HOST/monaserver/...`; the proxy preserves
the signed Host and path. The public object route permits GET and HEAD only.
The API needs the RustFS credentials from `.env`; the RustFS container receives
only its own keys. Keep `REPORT_HMAC_KEY` stable.

To send emails with 24-hour sign-in links from the admin UI, set
`PUBLIC_EMAIL_LOGIN=true` with the email login, delivery, and `MAIL_*` settings
shown in `.env.example`.

When upgrading from a version with an admin login, the existing
`ADMIN_SESSION_HMAC_KEY` keeps working as the report key. Remove
`ADMIN_TOTP_ENCRYPTION_KEY` and any `ADMIN_BOOTSTRAP_*` values from `.env`.

For upgrades, run `docker compose pull` and `docker compose up -d --wait`.
Back up both named volumes before replacing the image. Do not run
`docker compose down -v` on a live deployment.

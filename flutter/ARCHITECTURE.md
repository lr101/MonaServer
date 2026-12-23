# Flutter architecture

Status: incremental migration in progress. This page records the current
architecture and remaining migration work; implemented reliability work does
not mean the target feature layers exist yet.

Start here for ownership and design decisions. Use [README.md](README.md) for
setup, [AGENTS.md](AGENTS.md) for change and verification rules, and
[the local stack guide](../docs/AGENT_LOCAL_STACK.md) for services.

## Current implementation

The behavior-hardening work and architecture quick wins below are implemented
in the existing structure. Auth and groups remain the **planned first
feature-layer migrations**, not completed `domain`/`data`/`presentation` slices.

| Area | Implemented behavior and source | Regression coverage in `test/` |
| --- | --- | --- |
| Session HTTP | [`openapi_config.dart`](lib/data/config/openapi_config.dart) owns a client and in-memory token manager per host/user/refresh credential. Refresh is serialized; a request gets one refresh/replay on 401, not on 403. Disposal fences queued work and response streams and closes the refresh transport. | `openapi_config_test.dart` |
| Account cleanup | [`global_data_service.dart`](lib/data/service/global_data_service.dart) coordinates logout, account switching, and successful account deletion. [`AccountCleanup`](lib/data/service/account_cleanup_service.dart) clears all Drift tables, including likes and offline pictures, plus platform caches. Cleanup failure blocks login until cleanup succeeds. | `account_cleanup_test.dart`, `global_data_repository_test.dart` |
| Sign in and signup | [`auth.dart`](lib/features/auth/presentation/auth.dart) provides an animated sign-in card with email-link and username/password options, plus signup with username, password, one email field, and required Terms and Privacy acknowledgements. Email signup stays pending until its confirmation link is opened; the check-email screen can resend or correct the address using the original signup credentials. Confirmation links expire after 24 hours. Username/email sign-in requests navigate to a six-character code screen; a rate-limited code or the secondary email link uses the same one-time account admission. Usernames cannot contain `@`, so the email-link field infers identifier type. The app shows a specific unavailable message when the server's email-login flag is off. Signup and password sign-in retain the v2 API contract; link delivery and callback admission retain the public email-login flow. Android App Links capture email callbacks before bootstrap and handle incoming links while the app is running. | `email_login_domain_test.dart`, `email_login_screen_test.dart`, `email_login_data_test.dart`, `email_login_code_test.dart`, `email_login_code_screen_test.dart` |
| Android group invites | Public and private group invite links open the group route with the invite code held in memory through sign-in. The group screen submits the code only after the user taps Join; group invite controls copy a shareable link for either visibility. Android link verification also requires the production domain to serve `.well-known/assetlinks.json` containing the release signing certificate fingerprint. | `features/group_overview/pop_up_menu_leave_test.dart` |
| Local session isolation | [`AccountSession`](lib/data/database/account_session.dart) revokes old database access; [`accountDatabaseProvider`](lib/data/repository/drift_repo.dart) supplies disposable facades over the bootstrap connection. Services capture `accountOperation(ref)` before async work to suppress stale follow-up actions. | `account_cleanup_test.dart` |
| Sync lifecycle | [`AppSyncLifecycle`](lib/app/lifecycle/sync_lifecycle.dart) owns session/resume subscriptions; the pure Dart [`SyncCoordinator`](lib/core/sync/sync_coordinator.dart) serializes triggers and revokes superseded runs. Sync provider construction is idle. | `app/sync_coordinator_test.dart`, `app/sync_lifecycle_test.dart`, `syncing_service_test.dart` |
| Groups and sync | Group updates are awaited and preserve local activation. [`group_details_service.dart`](lib/data/service/group_details_service.dart) shares metadata, pins, and image state across entry points. Public unjoined groups load from search; media loading/failure does not block metadata or membership actions. | `group_service_test.dart`, `syncing_service_test.dart`, `group_search_test.dart`, `user_group_overview_test.dart` |
| Feed and images | `PhotoLibrary` owns normalized photo records by stable photo ID, persisted last-good metadata, and deduplicated gallery, history, and URL requests. Sync, accepted uploads, detail history, profile/group galleries, and image renewal share this owner. Gallery discovery uses the authenticated cursor API, and expired URLs resolve in batches of at most 100 instead of one history request per pin. A transient refresh failure preserves known records and pixels; confirmed deletion or access loss clears affected records. Providers subscribe before local hydration and remote refresh, so cached entries remain visible while network metadata updates. `features/pin/data/pin_entries.dart` projects original pins and later photographs into separate feed/profile entries while map providers retain one location per pin. Profile and group pin totals count locations, not photos, and profile grids omit the update label. Feed and pin details share `FeedCardImage` for photo attribution, dates, captions, per-photo likes, and map switching. The card keeps the original photo first, shows the author badge and resolved place (coordinates only as fallback) in its overlay, overlaps user/group avatars at the overlay's upper left, and places likes with group/time below the image. Display images share `RemoteImageReference`, the asset adapters in `remote_image_source.dart`, and the `RemoteImage` package-backed widget. `RemotePinImage` is a pin convenience adapter. Grids, feed thumbnails, camera/hidden-post/map preview photos, compact avatars, and profile headers use this path. Grid/compact displays stop after the first usable thumbnail; large user/group image lists, feed/detail carousels, and profile headers retain the preview until the full image decodes, with independent bounded renewal and a preview that survives full-image failure. Flutter's lazy grid mounts visible tiles and a small nearby cache window. User and group profiles load one page of photo metadata, display the grid immediately, and request the next page as the user scrolls near the end; mounted tiles load and fade in independently. The first page carries the pin count of the whole gallery, so headers never need all pages. Original URLs and user/group variants use the authenticated batch coalescer; photo updates renew by stable photo ID through the shared batch resolver. The bounded session URL registry distinguishes freshly renewed photo metadata and lets failed mounted displays recover when sync supplies URLs later. Full and thumbnail URLs stay independent. `cached_network_image` owns loading; native file reuse belongs to `flutter_cache_manager`, web loading to the browser, and decoded frames to Flutter's `ImageCache`. Known image URLs resolve synchronously so cached grid remounts have no placeholder frame. New thumbnails fade in over 320 ms; metadata and content replacements retain the decoded frame during loading, failure, and late sync retries. Signed-query changes preserve cache keys; persisted-login namespaces isolate accounts and logins. User/group uploads publish a persisted content revision so mutable object paths replace mounted and cached pixels across restarts. Group details own metadata and pin state, while image loading belongs to widgets. Obsolete progressive/grid display-byte providers are removed. Byte adapters and repositories remain for editing, custom marker/appearance composition, explicitly retained offline pins, and native/local image inputs. Photo saving fetches bytes on demand rather than starting a second display download. See [image loading](IMAGE_LOADING.md) for policies and migration boundaries. Profile and group tiles open pin details directly, selecting the tapped photo by ID; legacy feed routes remain supported. The grid stays usable while images load. Byte streams used for composition still subscribe before refresh and preserve byte identity on metadata-only updates. | `pin_user_service_test.dart`, `features/pin/pin_entries_test.dart`, `syncing_service_test.dart`, `feed_layout_test.dart`, `image_grid_test.dart`, `image_service_test.dart`, `image_repository_test.dart`, image widget tests |
| Map and camera | Animation/zoom callbacks have lifecycle guards. Camera flows handle permission, empty device/group lists and device selection. After capture, the normal approval screen lets users select a synced nearby pin in the selected group for a photo update, or mark that pin gone with the photo. Native and web previews use a centered 3:4 frame with a cover crop, matching the normalized pin image. The group carousel has bounded width and a centered shutter target across phone and tablet layouts. Web stream resize remains supported and zoom is optional. A conditional camera platform adapter requests video permission once and enumerates devices without opening every lens. | `map_camera_lifecycle_test.dart`, `camera_layout_test.dart`, `camera_permissions_test.dart`, `camera_selector_test.dart`, `camera_web_capture_test.dart`, `camera_values_test.dart`, `browser/camera_preview_test.dart` |
| Web and diagnostics | Web ships Wasm plus JavaScript fallback, with artifact/serving checks and safe-area handling. Local Playwright verifies login/group flows. PostHog integration was removed. | `web_shell_test.dart`, `docker/test_web_build.sh`, `e2e/` |

These are coverage locations, not a claim that tests ran for this documentation
update or that every production failure path is covered.

XP providers report confirmed totals to a session-scoped ledger in
`features/progression`. The ledger ignores initial loads, repeated totals, and
older responses. Pin delivery and achievement claims make best-effort XP reads
before and after server confirmation. The app-level `XpGainBannerHost` keeps the
signed-in user's XP subscribed and combines pending personal/group gains in a
notice above the route. Account changes clear the ledger and notices. Missing XP
responses never prevent a saved pin or reward claim; unavailable baselines skip
celebration rather than estimating a gain. Profile headers own XP summaries,
while achievement tabs own collectible rewards.

The shared `AchievementTrackBrowser<T>` owns compact track ordering and catalog
selection; personal/group adapters retain reward data and claim commands.
Milestone details expose full requirements without repeating them on every
card. Group admin Settings owns the group pin builder: it combines earned
colors and geometric shapes, persists the catalog with its revision, then applies
the selected style through the group service. Achievements retains reward
collection and describes colors/shapes; it no longer edits pin appearance.
`CustomAvatarScaffold` accepts measured toolbar/profile heights so group names,
large text and relocated actions do not overlap tabs.

## Where code lives now

```text
flutter/
  lib/main.dart            binding initialization and launch
  lib/app/                 configuration, bootstrap, rendering, router and sync lifecycle
  lib/core/async/          shared future continuations
  lib/core/diagnostics/    failure sites, categories, deduplication and `reportFailure`
  lib/core/session/        pure Dart session status
  lib/core/sync/           pure Dart sync trigger coordination
  lib/data/
    config/               generated API client wiring and HTTP lifecycle
    database/             Drift schema and account-session query guards
    diagnostics/          maps exceptions to failure categories
    entity/               cache models and DTO conversion
    repository/           cache persistence, images, credentials/preferences
    service/              feature workflows, synchronization and global state
  lib/features/           route screens, feature state and some services
  lib/widgets/            shared-looking UI, often with feature state/workflows
  lib/util/               routing, theme, cache abstractions and helpers
  api/                    generated Dart OpenAPI package
  test/                   app regression tests
  e2e/                    local Playwright flow verification
```

`main.dart` now delegates to `app/bootstrap.dart`, which validates the API
origin before initializing storage/plugins, waits for restored dependencies, and
renders a generic startup failure screen without exposing exception details.
`app/app_configuration.dart` accepts HTTP(S) origins, including local ports, and
rejects missing/invalid hosts, user info, paths, queries and fragments. The
`API_HOST` build override takes precedence over the bundled configuration.
The combined deployment enables `API_HOST_FROM_PAGE` so its browser client
uses the current page origin; standalone Flutter web builds retain the
configured API host.

`main.dart` starts the app through `launchWithFailureReporting`. On the web it
runs binding initialization and `runApp` in one guarded zone, because the web
engine never calls `PlatformDispatcher.onError`; elsewhere only the hook runs, so
no failure is reported twice.
`app/failure_reporting.dart` sets `FlutterError.onError` and
`PlatformDispatcher.instance.onError` and owns the single output function.
Release output holds only the site, the category and the error's runtime type;
other builds add the error and stack locally and keep Flutter's own output.
`reportFailure` in `core/diagnostics/failure_reporter.dart` reports a site and
category at most once per five minutes. `data/diagnostics/failure_classifier.dart`
returns no category for routine failures (offline, timeout, rate limit, gateway
errors, cancellation, session expiry), which are therefore not reported. There is
no external reporting provider.

`test/architecture_test.dart` rejects empty `catch`, `catchError`, `handleError`
and `onError` handlers in `lib/`, also when they only return null. Handle, propagate or report the failure. Use
`settled` from `core/async/settled.dart` for queue continuations whose failure the
original caller receives. A block that must stay silent states why inside it:
`// ignore: silent_catch, <reason>`. The same test bans `print`, `debugPrint`,
`dart:developer` and `package:logger` outside `app/failure_reporting.dart`.

Web release builds run `tool/generate_offline_web.dart` after Flutter compiles.
It versions a service worker from the complete static build so a previously
opened app can start without a network connection. The custom Flutter bootstrap
avoids Flutter's legacy service-worker registration. The worker caches only
static app files; API responses, object-store images and map tiles are outside
its scope. The first visit must finish installing the worker. User data and
drafts remain in Drift, under the account cleanup rules below.

Deployments reach open and cached apps through `app-version.json`, which holds
the build's content hash and is served `no-store`. The page reads it with a
unique query on startup, when it becomes visible, when it comes online and
every 15 minutes, then registers `offline-sw.js?v=<hash>`. The new worker
downloads files under `?v=<hash>` URLs, reuses unchanged files from the old
cache, and rejects any file whose SHA-256 does not match the build, so a stale
browser, proxy or CDN cache cannot produce a mixed build; a failed install is
retried at the next check. The installed worker waits until the page has not
drawn its first frame yet or is hidden, then activates and every open tab
reloads onto the new build. A visible running app is not reloaded under the
user; the page script instead reports the ready build through
`window.__stickItAppUpdate`, and `app/update/app_update_guard.dart` shows a
popup whose "Reload now" action activates it. On Android the same guard asks
Google Play for an update at startup and on resume (at most hourly) and offers
Play's update screen, or the store page when that is unavailable. "Later"
silences the popup for four hours. Workers from before this protocol are
replaced immediately and reload their pages once. All other static files are served `Cache-Control: no-cache`
because their names are not content-hashed; `web-update.test.mjs` covers the
update flow in a browser.

`app/production_bootstrap.dart` loads configuration, opens Drift, runs legacy
cache cleanup, selects secure storage, initializes native map tiles/Firebase,
and wires Riverpod. It closes Drift if a later startup step fails. It bridges the
validated host into dotenv for existing consumers. `app/app.dart` owns `MyApp`,
the existing theme/router wiring, web shell, `AppLinkLifecycle` and
`AppSyncLifecycle`. Fake startup tests live in
`test/app/bootstrap_test.dart`; native plugin initialization still needs device
verification. `GlobalDataService` still combines session and platform concerns.
Screens still import repositories; map state still contains `flutter_map` markers.
Only `data` folders may import `package:openapi`. `test/architecture_test.dart`
lists the exact files that still break this rule and fails for new files and for
entries that no longer apply. It scans directives only, so screens can still
receive generated types through provider results. The same test checks imports, exports and
conditional imports using the Dart analyzer. It enforces the initial app split and rules for
`core/`, `shared/` and registered migrated features. Existing feature folders
are not migrated just because they already use data/presentation names: add
features to `migratedFeatures` as their migration completes. Rule fixtures cover
the future domain/data/presentation boundaries; repository ports must use the
`*_repository.dart` naming convention for the presentation import check.
`core/session/session_status.dart` defines post-bootstrap session status.
The router is owned in `app/routing/`; the previous `util/routing/` entry
point re-exports it for existing callers. It listens to session status and
disposes both its router and refresh notifier with its provider. Cross-component
session, cache, media, and sync behavior is summarized in the repository
[knowledgebase](../docs/KNOWLEDGEBASE.md).

Drift remains the local cache, using hashed IDs, TTL/hit counts and keep-alive
flags. The bootstrap database owns migrations and the physical connection;
repositories use account-scoped facades. This is session isolation over a shared
cache, not a durable multi-account database design. The legacy `hiveVersion`
cleanup marker is not a Drift schema migration mechanism.

## Rules for the next change

Keep Flutter, Riverpod, Drift, the generated OpenAPI client, and a single Flutter
package. Migrate behavior and tests together, one feature at a time; do not
create empty layers or combine unrelated fixes with directory moves.

Target dependency flow:

```text
presentation -> domain <- data
                  ^
          app wires implementations
```

| Target location | Responsibility and dependency boundary |
| --- | --- |
| `app/` | Bootstrap, configuration, dependency wiring, router, shell and lifecycle. Own cross-cutting startup, not feature business rules. |
| `features/<feature>/domain/` | Pure Dart models, repository ports, meaningful use cases, validation and retry policies. No Flutter, Riverpod, Drift, OpenAPI or plugin imports. |
| `features/<feature>/data/` | Remote/local sources, mappers, repository implementations and cache policy. Implements domain ports; no widgets, navigation or snackbars. |
| `features/<feature>/presentation/` | Controllers, view state, screens and UI effects. Uses domain models/use cases, Flutter, Riverpod and shared UI; no repository ports/implementations, DTOs, database rows, HTTP or platform adapters. |
| `core/` | Small cross-cutting foundations, typed failures, network/storage infrastructure and pure platform capability ports. Plugin adapters belong in `app/adapters/` or feature data. |
| `shared/` | Visual components, theme and formatting using data/callbacks; no feature repositories or providers. |
| `api/` | Wire clients/models generated from `../api/openapi.yaml`; no hand-written application behavior. |

These boundaries apply to new and migrated code. Existing violations are
migration debt, not patterns to extend. Add import checks with the first target
folders. Keep database rows and DTO conversion at data boundaries; avoid trivial
use cases that merely rename repository methods.

Riverpod conventions:

- `Provider`: dependency or derived value; `StreamProvider`: stable observation;
  `AsyncNotifier`: async screen query/command; `Notifier`: synchronous UI state.
- Keep providers alive only for deliberate session/cache lifetimes. Own and
  dispose every client, subscription, timer and platform controller.
- Use immutable view state and explicit controller commands/listeners for UI
  effects. Do not start untracked feature work in provider/widget `build()`.
- For media, subscribe before refreshing, use stable IDs and `select`, preserve
  equal byte identity, and test metadata-only updates. `gaplessPlayback` is a
  visual safeguard, not a replacement for stable providers.
- Use the account database facade for repositories; reserve the bootstrap
  database for setup/cleanup. Capture session guards before async gaps and
  recheck before provider reads or follow-up effects. Never reuse old credentials.

## Session, cache and sync policy

The server is the remote source of truth. Drift supplies local reads, cache data
and current offline drafts. Document freshness, stale reads, miss fetching,
eviction/size limits, offline behavior and logout retention for each repository
as it migrates. Use collision-safe product identities and real Drift migrations
for schema changes; await cache initialization and cleanup.

Access tokens stay in memory, starting with the one returned by login; refresh credentials use the platform secure-storage
wrapper. Invalid refresh credentials clear the token manager; refresh endpoint
401/403 responses are credential failures. Transient refresh errors propagate.
`GlobalDataDto.sessionStatus` derives signed-out, signed-in or expired state
from restored account identity and refresh credentials. Bootstrap finishes
restoration before publishing that state. A unified session repository and an
observable restoring state remain future work.

A refresh rejection now expires the captured session once, stops further
refresh attempts in that token manager, revokes account database work and
marks expiry in preferences and removes the stored refresh credential without
erasing drafts or account identity. Restoration ignores a marked credential even
when secure-storage deletion failed; successful reauthentication clears the
marker after writing credentials. The router returns to login with an expiry
notice; reload remains expired.
Transient refresh failures leave credentials and session status intact. Late
rejections are fenced by client disposal and the account generation.

Same-account reauthentication preserves drafts, including credential-write
failure. A different-account login awaits the existing destructive cleanup
before accepting new credentials. Explicit logout/account deletion retain their
cleanup policy. The transitions still live in the legacy service while auth
migrates. Typed, validated route arguments also remain future work.

Logout removes account-owned cache and pending payloads; successful account
deletion uses the same local cleanup. Preserve this policy in future outbox work.
Token expiry/transient refresh failure should pause future outbox processing,
not delete its payloads. No production analytics or third-party crash reporting;
keep operational diagnostics minimal and redact credentials, headers, payloads,
images, precise coordinates and personal data. Sync no longer logs raw errors,
account identifiers or pin payloads.

[`AppSyncLifecycle`](lib/app/lifecycle/sync_lifecycle.dart), mounted at the app
root, owns session and Flutter lifecycle subscriptions. It triggers sync when a
restored or newly authenticated session becomes active and on resume, with a
one-minute cooldown between automatic attempts. Rebuilding navigation or
observing sync state does not start network work. Widget disposal removes both
subscriptions and revokes pending follow-up work; provider-scope disposal also
disposes the coordinator.

The pure Dart [`SyncCoordinator`](lib/core/sync/sync_coordinator.dart) shares an
in-flight run between concurrent triggers. A replacement session waits for old
transport work to settle and invalidates its follow-up guard. Manual refresh
bypasses the cooldown. A failed run is repeated after 3, 10, 30
and 120 seconds, then waits for the next resume or manual refresh.
Automatic failures are contained, while manual callers receive errors and
`SyncState.failed` remains available to the UI. Every run also refreshes the
signed-in user's own details, so the profile does not depend on a screen having
loaded them. The first success after a failure also reloads the profile's XP,
likes and achievements, whose own retries may have run out.

Clearing cached data keeps the user signed in but starts a new account session:
`GlobalDataService.clearCaches` retires the old one, erases the Drift tables,
platform caches and sync watermarks, then increments `sessionEpoch`.
`accountSessionProvider` and `SessionIdentity` include that epoch, so in-flight
work is fenced, session-scoped providers rebuild, and the lifecycle starts a full
sync as it does after login. Sync watermarks must never outlive the data they
describe: an incremental sync over an empty database returns no old pins. A sync
therefore also ignores its watermark when no local groups exist.
[`SyncingService`](lib/data/service/syncing_service.dart) captures the operation's
provider/account/run guards before asynchronous work and checks them before
follow-up writes. Revocation does not cancel an already-started network request
or make already-started writes atomic with session changes.

New posts use a shared Drift outbox on Android and Web. Its row contains the
complete request and image bytes. The camera flow starts the durable save and
returns without waiting for its commit, cache updates, or upload. Upload starts
only after the outbox transaction commits. Cache projection and one foreground
upload attempt then continue in the background. The local pin UUID is also the
stable `Idempotency-Key`. Startup and resume sync pull remote changes before
retrying outbox rows, and still attempt those rows if the pull fails. Older
Android drafts are migrated into the outbox when their retained image is
available. A failed upload keeps the row and leaves the sync checkpoint
unchanged. A `409` keeps the draft for inspection instead of deleting it.
Explicit logout clears the account's outbox with the other Drift tables.

## Durable offline upload follow-up

The first delivery slice covers one immediate upload attempt after local save
and retry on startup or resume. Closed-browser delivery, online-transition
triggers, scheduled retries, Android background workers, persistent attempt
status and backoff remain planned work.

- Persist an operation ID, account/group, immutable draft, durable image key,
  media type/size/checksum, status, attempts, next retry, lease owner/expiry,
  typed failure, resulting server pin ID and creation/update/expiry times.
- Write the image to app-owned persistent storage before inserting the outbox
  row. Temporary camera paths, browser object URLs and memory buffers are not
  durable. Reconcile orphan images and missing references at startup; missing
  images become permanent failures. Clean images after completion, permanent
  failure, expiry or account cleanup.
- Use `pending -> uploading -> completed`, returning to `pending` for retryable
  failure/expired leases, or `failed` for permanent failure. Claim due rows with a
  transactional conditional update and unique lease owner. Completion/retry/lease
  extension must still match that owner; stale workers cannot commit results.
- Android uses an OS background worker where supported. Web starts the first
  upload while the app is active and retries on next launch or resume;
  closed-tab execution and online-transition retries are not promised. Schedule
  due retries with an owned lifecycle and bounded backoff.

The server now accepts an optional `Idempotency-Key` on pin creation and returns
the original pin for a matching retry. The key is scoped to the authenticated
caller. Existing clients without the header keep their prior behavior.

The server stores a versioned hash of the scalar request and image digest,
plus the resulting pin ID, under a unique caller/key pair. Pin, XP and result
commit together. Matching retries return the original pin; changed requests
or deleted results conflict. The result row is retained until account deletion,
so key reuse cannot silently create another pin. A bounded retention policy
still needs a privacy-reviewed decision.

Further resilience work needs tests for lease ownership, missing images,
account changes, and interruption between each local write and remote result.

## Remaining migration order

1. **Composition root and guardrails (started):** bootstrap/app rendering split,
   API-origin validation, safe startup failure UI, initial import checks and
   fake-startup tests are implemented. Session expiry, safe reauthentication and
   an owned reactive router and serialized session/resume sync lifecycle are now
   implemented too. Remaining: a unified session
   repository/observable restoring state, shared typed failures and platform
   ports. Failure reporting is redacted. Native startup adapters remain in their
   existing structure; connectivity, scheduled retry and worker sync triggers
   await the durable upload work.
2. **Auth and groups:** move login/signup/recovery/logout and group queries,
   commands/membership into domain/data/presentation. Reuse current session fences
   and shared group loading behavior; add controller/use-case/source-policy tests.
3. **Pins, feed and upload:** build the outbox/server idempotency contract above;
   separate reads, mutations, likes, image storage and feed query policies.
4. **Map, camera and platform:** store marker data rather than widgets, move
   camera/location/EXIF/notification/review behind ports, and debounce/cancel stale
   queries. Preserve permission and lifecycle regressions.
5. **Profile, settings and shared UI:** centralize settings/account flows; remove
   feature dependencies from reusable widgets; add localization/accessibility.
6. **Release hardening:** verify real artifacts, storage persistence, cache bounds,
   migration paths, performance, rollout/rollback and diagnostic ownership.

The original high-risk fixes have regression coverage now; do not reopen them as
unimplemented tasks. Their broader architectural replacements above remain open.

## Verification and release constraints

For changed Dart behavior, run focused regression tests plus
`mise run flutter-analyze` and `mise run flutter-test` from the repository root.
Run `mise run flutter-api-test` when generated client behavior changes, and the
relevant web/APK build for platform changes. Analysis tasks currently allow
warnings/infos; report them rather than treating the task as a strict lint gate.
For docs-only changes, check links, source accuracy and `git diff --check`.

CI runs analysis/app/generated API tests, Android debug, web release, and iOS
release compilation in independent jobs. Web compiles once, and its packaged
image passes artifact/serving checks before that same image is published.
Dependency and compiler caches reduce repeat setup/build work; see
[BUILD_SPEED.md](../docs/BUILD_SPEED.md).
Browser flow tests run in CI and locally
through `mise run e2e`. The [browser image probe](test/browser/README.md) covers browser
image-processing behavior. Report what actually ran and any unavailable services
or device capabilities; test-file presence is not release evidence.

Android and web are first-class; iOS is outside the first production scope.
Web builds include Wasm and JavaScript fallback: Wasm-only browser support is no
longer the policy. Record tested browser versions, selected renderer and persistent
storage behavior, including fallback. Resolve the Android minimum from the actual
Flutter/package build; use Samsung Galaxy S26 on Android 16 as the first real
Android target and record its installed build/One UI patch. Also test the resolved
Android lower bound and supported browser lower/current versions.

`mise.toml` pins the Flutter version for every build. Web production release remains
independent of Android testing/promotion; staging is optional.
Existing German privacy and retention requirements remain in force.

Open product decisions: the first-release performance budget (startup, map,
feed or upload) and maximum pending-upload lifetime/idempotency retention.
Production readiness still requires measured performance/cache limits, durable
upload recovery, deterministic session failures, localization/accessibility,
release smoke evidence, and documented rollout/rollback ownership.

### Compact achievement goals and group actions

`AchievementTrackBrowser<T>` owns presentation-only prioritization and the
all-tier catalog. It receives claim/readiness/progress selectors and existing
tier builders; personal/group providers remain responsible for fetching,
claims and role permissions. `AchievementTrackScope` supplies category identity
to compact milestone rows. These expose a single semantic button and open
requirements/reward details before collection. The unscoped card remains
available for existing read-only/profile uses.

Group members reach `GroupSettingsPage` from the profile's top-right settings
button at `/groups/:id/settings`. `GroupOverview` has three fixed content tabs
and its toolbar measurement reserves the settings action width. Group settings
owns full name/description/link/season presentation, member-only Share, and
role-gated `GroupActionButton` rows. Direct settings links also require
membership before rendering group information. `GroupInviteShareButton` can
render a labeled settings row while retaining native sharing and clipboard
fallback. Successful Leave from this page returns home instead of reopening
the departed group; the existing pending-route protection is retained.

Admins edit directly within `GroupSettingsPage` via an embedded `GroupEdit`
and the shared `GroupEditTemplate`. Embedded mode supplies a single scrollable
form, Save changes and settings footer actions without a nested Scaffold;
standalone create/edit routes retain their existing shell. Successful inline
saves stay on Settings, and ownership changes switch the former admin to the
read-only settings view. Admin selection is local to each form, initialized
from the group, and the template is keyed by group ID to isolate drafts.
Existing group photos may arrive asynchronously; that image only initializes
an empty photo draft and never replaces a chosen photo.

### Floating compact navigation

`AdaptiveNavigation` overlays `FloatingNavigationDock` in its body Stack,
rather than reserving an opaque Scaffold footer. The content MediaQuery
provides dock and safe-bottom clearance for lists and controls. Scrollable
content consumes this clearance as trailing padding rather than clipping its
viewport above the dock. MapHome paints its tiles full bleed and offsets
the FAB/attribution above the moving rankings tray. An extent notifier updates
only these controls during a drag, preserving the map subtree. The rankings sheet
shares the compact dock’s width and bottom edge, with reserved navigation
clearance inside the tray. Wide layouts retain an edge-anchored sheet.
`NavigationPages` owns and disposes the PageController, animates selection,
and keeps visited pages alive with inactive tickers muted. Camera activation
still follows navigation selection. Reduced-motion selection is immediate;
wide/short layouts retain the scrollable rail.


### Photo approval action

`ImageUpload` owns a floating action over its scrollable form. It measures the
action/error group to reserve trailing scroll clearance, including safe bottom
insets, and stays visible in the keyboard-resized Scaffold body. Approval owns
its busy/error state and releases the lock in a finally block on failure; a
successful save retains the lock while the route closes. Inputs and target
selection freeze during save. Errors stay within approval for retry. The
existing durable outbox and photo-update retry ownership are unchanged.

### Photo history lookup cost

`PhotoLibrary` groups photo metadata by parent pin once per in-memory revision.
Gallery publication and persistence reuse that index rather than scanning the
entire library for each pin. Hydration invalidates the index after loading saved
photos; mutations advance the revision. History callers still receive independent
lists sorted by observation date. This reduces synchronous response-processing
work; Android frame timing and the reported gallery failure still need device
evidence.

Gallery loads now treat local cache reads/writes as best effort: cache errors
are reported and do not prevent remote pagination. Completed pages
are persisted before requesting the next page so a later-page failure retains
usable metadata across restart. Transport failures (including generated-client
wrapped I/O failures), HTTP 408, 429 and 5xx receive one immediate retry, then
background retries with backoff while the gallery is retained. Other HTTP 4xx
responses without a transport cause are not retried. `ImageGrid` shows no banner
when a refresh fails over cached photos; only an empty grid reports an error.

`PhotoLibrary` keeps one contiguous newest-first run of loaded pages per scope.
Each page reconciles only the date range it covers, so a deletion is applied
when its page loads. A refresh reads the newest page and keeps the older loaded
pages if they still connect; otherwise it restarts from that page. Cached photos
older than the loaded run stay hidden until their page arrives, because showing
them would leave gaps. `loadEntireGallery` exists only for the feed links that
address an arbitrary photo. Group revocation still
purges known in-memory photos and supplied URLs if cached-pin enumeration fails.
A targeted deletion of cached parent pins by group also prevents unhydrated
revoked photos from being restored on restart.

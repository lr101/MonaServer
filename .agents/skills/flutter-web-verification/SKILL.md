---
name: flutter-web-verification
description: Verify MonaServer Flutter Web changes using a connected hot-reload debug session, local login, Playwright, and screenshots. Use for rendered UI or browser-flow validation; it does not replace release or Android device checks.
---

# Flutter Web verification

Read `flutter/AGENTS.md` and `docs/AGENT_LOCAL_STACK.md`. For visual judgments also use the Flutter visual-review guidance and `flutter/DESIGN_LANGUAGE.md`. Follow the user's requested routes and states; a screenshot is evidence for its captured state, not proof of interaction, contrast, or Android system behavior.

## Local services and debug session

Run `mise run stack` in a persistent terminal and keep it open; [the local stack guide](../../../docs/AGENT_LOCAL_STACK.md) lists what it needs. Foreground processes can end between turns: check `http://127.0.0.1:8081/public/api-docs` before each run and restart the stack if it stopped.

Install the pinned dependencies with `mise run flutter-setup` and `mise run flutter-playwright-setup` when missing. In a persistent interactive terminal at `flutter/`, start:

```bash
E2E_API_URL=http://127.0.0.1:8081 ./e2e/debug_web.sh
```

The script starts a Flutter Chrome **debug** device on loopback port 4173 using pinned Playwright Chromium. It prints a private debug-session state directory and requires the terminal to stay open. After a separate Playwright browser run, reconnect Flutter’s own tab with `mise exec -- node debug_reconnect.mjs <state-directory>` from `flutter/e2e`; wait for startup to settle, then use `r` in the Flutter terminal and verify `Reloaded application`. Use `R` for initialization changes. A `No client connected` message is not proof of hot reload; reconnect and retry. Playwright captures use a separate browser, so open a fresh page after changes. Never kill a listener owned by another session.

## Login and screenshots

From `flutter/e2e`, use a fresh private directory for each run. For a single post-login capture:

```bash
umask 077
run_dir="$(mktemp -d "${TMPDIR:-/tmp}/monaserver-web-check.XXXXXXXX")"
set -a; source ../../testdata/.env.test; set +a
PLAYWRIGHT_BASE_URL=http://127.0.0.1:4173 \
E2E_API_URL=http://127.0.0.1:8081 \
E2E_DATA_PATH="$run_dir/test-data.json" \
PLAYWRIGHT_OUTPUT_DIR="$run_dir/artifacts" \
PLAYWRIGHT_REPORT_DIR="$run_dir/report" \
E2E_SCREENSHOT_DIR="$run_dir/screenshots" \
E2E_VISUAL_CAPTURE=1 E2E_VISUAL_DESTINATION=Map \
mise exec -- npx playwright test tests/debug-visual.spec.ts
```

Destinations: `Groups`, `Camera`, `Map`, `Feed`, `Profile`. Set `E2E_VIEWPORT_WIDTH`, `E2E_VIEWPORT_HEIGHT`, and `E2E_COLOR_SCHEME=light|dark` for relevant states. The test enables Flutter semantics, signs in through the actual form, checks browser errors, and prints the screenshot path. Inspect the image; extend or write a focused Playwright test for a specific flow or transient state rather than inferring behavior from the screenshot. Run tests serially against shared fixtures, and use separate private data and artifact directories for separate invocations; simultaneous runs can conflict over both fixture state and output files. Screenshots, traces, and videos may contain personal data or signed URLs; do not print secrets or publish artifacts without authorization.

Run the automated browser tests separately with `mise run e2e`; `tests/android-web.spec.ts` covers touch input with a Pixel profile. Debug web does not test offline caching. Chromium is not Android: do not mark TalkBack, system insets, real camera, predictive back, or Android lifecycle checks as passed from Web evidence. Report the services used, actual commands/results, screenshots and any skipped or failing checks. Keep the user's requested live session open when useful; otherwise stop only processes you started.

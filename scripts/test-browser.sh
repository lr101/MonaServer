#!/usr/bin/env bash
set -euo pipefail

cd "$(git rev-parse --show-toplevel)/flutter"
browser="${CHROME_EXECUTABLE:-$(command -v google-chrome || command -v chromium || true)}"
if [ -z "$browser" ]; then
  echo "Install Chrome or set CHROME_EXECUTABLE to its path." >&2
  exit 2
fi
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT
printf '#!/usr/bin/env bash\nexec %q --use-fake-device-for-media-stream --use-fake-ui-for-media-stream "$@"\n' "$browser" > "$work_dir/chrome"
chmod +x "$work_dir/chrome"
CHROME_EXECUTABLE="$work_dir/chrome" flutter test --no-pub --platform chrome test/browser

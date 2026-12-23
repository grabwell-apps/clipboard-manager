#!/bin/zsh
# Unit tests plus the app's off-screen self-test. The self-test uses a private pasteboard, an in-memory history and
# a scratch settings domain: it never reads or changes what you copied, shows nothing, and pastes nowhere.
set -euo pipefail
cd "$(dirname "$0")/.."
JOBS="${BUILD_JOBS:-2}"
nice -n 15 swift test -j "$JOBS" 2>&1 | grep -E "Executed .* tests|error|failed" | tail -3
nice -n 15 swift build -j "$JOBS" 2>&1 | grep -E "error" || true
SCRATCH=$(mktemp -d /tmp/grabwell-clipboard-selftest.XXXXXX)
trap 'rm -rf "$SCRATCH"' EXIT
GRABWELL_CLIPBOARD_SUPPORT_DIR="$SCRATCH" "$(swift build --show-bin-path)/MacApp" --selftest

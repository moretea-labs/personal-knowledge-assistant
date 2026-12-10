#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PLIST_SRC="$REPO_ROOT/scripts/com.moretea.leafspan.nightly.plist"
PLIST_DST="$HOME/Library/LaunchAgents/com.moretea.leafspan.nightly.plist"
LABEL="com.moretea.leafspan.nightly"
UID_NUM="$(id -u)"

usage() {
  cat <<EOF
Usage: $(basename "$0") [--install | --uninstall | --status | --run-now]

Manages the unattended Leafspan nightly full-regression LaunchAgent (03:30 daily,
routed through Forge resource_coordinator.py).
EOF
}

cmd="${1:---status}"
case "$cmd" in
  --install)
    mkdir -p "$HOME/Library/LaunchAgents"
    mkdir -p "$REPO_ROOT/.forge/leafspan/nightly-regression"
    cp "$PLIST_SRC" "$PLIST_DST"
    launchctl bootout "gui/$UID_NUM/$LABEL" >/dev/null 2>&1 || true
    launchctl bootstrap "gui/$UID_NUM" "$PLIST_DST"
    echo "[leafspan-nightly] Installed and bootstrapped $LABEL -> $PLIST_DST"
    launchctl print "gui/$UID_NUM/$LABEL" | head -n 25
    ;;
  --uninstall)
    launchctl bootout "gui/$UID_NUM/$LABEL" >/dev/null 2>&1 || true
    rm -f "$PLIST_DST"
    echo "[leafspan-nightly] Uninstalled $LABEL"
    ;;
  --run-now)
    launchctl kickstart -k "gui/$UID_NUM/$LABEL"
    echo "[leafspan-nightly] Triggered immediate run for $LABEL"
    ;;
  --status)
    if launchctl print "gui/$UID_NUM/$LABEL" >/dev/null 2>&1; then
      echo "[leafspan-nightly] Loaded: $LABEL"
      launchctl print "gui/$UID_NUM/$LABEL" | grep -E "state =|last exit code =|path =|runs =" || true
    else
      echo "[leafspan-nightly] Not loaded. Run '$0 --install' to activate daily 03:30 automated runs."
    fi
    if [ -f "$REPO_ROOT/.forge/leafspan/nightly-regression/latest-report.md" ]; then
      echo ""
      echo "=== Latest Nightly Report ==="
      head -n 30 "$REPO_ROOT/.forge/leafspan/nightly-regression/latest-report.md"
    fi
    ;;
  *)
    usage
    exit 2
    ;;
esac

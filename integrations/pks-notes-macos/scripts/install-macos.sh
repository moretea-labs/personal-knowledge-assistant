#!/bin/bash
set -euo pipefail
source_root="$(cd "$(dirname "$0")/.." && pwd)"
python3 "$source_root/scripts/verify-app-icon.py"
python3 "$source_root/scripts/verify-localization.py"
binary="$source_root/.build/release/PKSNotes"
icon="$source_root/Resources/AppIcon.icns"
if [[ ! -f "$icon" ]]; then
  echo "Generate the icon first: cd $source_root && swift scripts/generate-app-icon.swift" >&2
  exit 1
fi
"$source_root/scripts/build-pks-core-xcframework.sh"
(cd "$source_root" && swift build -c release --jobs 2)
if [[ ! -x "$binary" ]]; then
  echo "Release build did not produce $binary" >&2
  exit 1
fi
destination="$HOME/Applications/Leafspan.app"
staging="$HOME/Applications/.Leafspan-install.app"
# Gracefully quit any running Leafspan/PKS app before replacing the bundle.
running_pids="$(ps -axo pid=,command= | grep -E '[/](Leafspan|PKS Notes[^/]*)[.]app/Contents/MacOS/' | grep -v grep | awk '{print $1}' || true)"
if [[ -n "$running_pids" ]]; then
  echo "Gracefully quitting running Leafspan/PKS app(s): $running_pids"
  kill -TERM $running_pids 2>/dev/null || true
  for _ in 1 2 3 4 5; do
    sleep 1
    still="$(ps -axo pid=,command= | grep -E '[/](Leafspan|PKS Notes[^/]*)[.]app/Contents/MacOS/' | grep -v grep || true)"
    [[ -z "$still" ]] && break
  done
  still="$(ps -axo pid=,command= | grep -E '[/](Leafspan|PKS Notes[^/]*)[.]app/Contents/MacOS/' | grep -v grep || true)"
  if [[ -n "$still" ]]; then
    echo "Leafspan/PKS app did not exit after SIGTERM:" >&2
    echo "$still" >&2
    exit 5
  fi
fi
for legacy in "$HOME/Applications/PKS Notes.app" "$HOME/Applications/PKS Notes QA.app" "$HOME/Applications/PKS Notes QA Fixture.app"; do
  if [[ -e "$legacy" ]]; then
    echo "Legacy app still installed: $legacy. Verify owner/data and retire it before installing the single canonical Leafspan.app." >&2
    exit 6
  fi
done
mkdir -p "$HOME/Applications"
if [[ -d "$staging" ]]; then
  echo "Unexpected staging app already exists: $staging" >&2
  exit 2
fi
mkdir -p "$staging/Contents/MacOS" "$staging/Contents/Resources"
cp "$icon" "$staging/Contents/Resources/AppIcon.icns"
if [[ -d "$source_root/Sources/PKSNotes/Resources/RichRender" ]]; then
  cp -R "$source_root/Sources/PKSNotes/Resources/RichRender" "$staging/Contents/Resources/RichRender"
fi
for bundle in "$source_root/.build/release/"*.bundle; do
  [[ -d "$bundle" ]] || continue
  [[ "$(basename "$bundle")" == *Tests.bundle ]] && continue
  cp -R "$bundle" "$staging/Contents/Resources/"
done
# Bundle.module traps if its SwiftPM resource bundle is absent after packaging.
rich_assets="$staging/Contents/Resources/LeafspanShared_LeafspanShared.bundle/Contents/Resources/RichRender"
for asset in mermaid.min.js katex.min.js katex.min.css; do
  test -s "$rich_assets/$asset" || {
    echo "Installed Leafspan rich-render resource is missing: $asset" >&2
    exit 11
  }
done
cp "$binary" "$staging/Contents/MacOS/PKSNotes"
chmod 755 "$staging/Contents/MacOS/PKSNotes"
cp "$source_root/Resources/Info.plist" "$staging/Contents/Info.plist"
cp "$source_root/Resources/PrivacyInfo.xcprivacy" "$staging/Contents/Resources/PrivacyInfo.xcprivacy"
for lproj in "$source_root/Resources/"*.lproj; do
  [[ -d "$lproj" ]] || continue
  cp -R "$lproj" "$staging/Contents/Resources/"
done
codesign --force --sign - --timestamp=none "$staging" >/dev/null
codesign --verify --deep --strict "$staging"
previous="$HOME/Applications/.PKS-Notes-previous.app"
if [[ -e "$previous" ]]; then
  echo "Unexpected previous staging app exists: $previous" >&2
  exit 3
fi
if [[ -e "$destination" ]]; then
  mv "$destination" "$previous"
fi
if mv "$staging" "$destination"; then
  if [[ -e "$previous" ]]; then rm -rf "$previous"; fi
else
  if [[ -e "$previous" ]]; then mv "$previous" "$destination"; fi
  exit 4
fi
echo "Installed: $destination"

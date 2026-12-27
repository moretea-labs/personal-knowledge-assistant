#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
python3 "$root/scripts/verify-app-icon.py"
python3 "$root/scripts/verify-localization.py"
: "${PKS_NOTES_APP_SIGN_IDENTITY:?Set Mac App Distribution signing identity}"
: "${PKS_NOTES_INSTALLER_SIGN_IDENTITY:?Set Mac Installer Distribution signing identity}"
: "${PKS_NOTES_PROVISION_PROFILE:?Set Mac App Store provisioning profile path}"

profile="$PKS_NOTES_PROVISION_PROFILE"
test -f "$profile"

info="$root/Resources/Info.plist"
entitlements="$root/Resources/MacAppStore.entitlements"
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$info")"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$info")"
build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$info")"
category="$(/usr/libexec/PlistBuddy -c 'Print :LSApplicationCategoryType' "$info")"
[[ "$bundle_id" == "com.moretea.pks.notes" ]]
[[ -n "$version" && -n "$build" ]]
[[ "$category" == "public.app-category.productivity" ]]

profile_plist="$(/usr/bin/mktemp -t pks-notes-profile)"
effective_entitlements="$(/usr/bin/mktemp -t pks-notes-effective-entitlements)"
signed_entitlements="$(/usr/bin/mktemp -t pks-notes-entitlements)"
trap '/bin/rm -f "$profile_plist" "$effective_entitlements" "$signed_entitlements"' EXIT

/usr/bin/security cms -D -i "$profile" > "$profile_plist"
/usr/bin/plutil -lint "$profile_plist" >/dev/null

profile_team="$(/usr/libexec/PlistBuddy -c 'Print :TeamIdentifier:0' "$profile_plist")"
profile_app_id="$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:com.apple.application-identifier' "$profile_plist" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c 'Print :Entitlements:application-identifier' "$profile_plist")"
profile_expiration="$(/usr/libexec/PlistBuddy -c 'Print :ExpirationDate' "$profile_plist")"
profile_platforms="$(/usr/libexec/PlistBuddy -c 'Print :Platform' "$profile_plist")"

if [[ "$profile_platforms" != *"OSX"* && "$profile_platforms" != *"macOS"* ]]; then
  echo "Provisioning profile is not a macOS profile: $profile_platforms" >&2
  exit 3
fi
if [[ "$profile_app_id" != "$profile_team.$bundle_id" ]]; then
  echo "Provisioning profile app identifier mismatch: expected $profile_team.$bundle_id, got $profile_app_id" >&2
  exit 4
fi
cp "$entitlements" "$effective_entitlements"
/usr/libexec/PlistBuddy -c "Add :com.apple.application-identifier string $profile_app_id" "$effective_entitlements"
/usr/libexec/PlistBuddy -c "Add :com.apple.developer.team-identifier string $profile_team" "$effective_entitlements"
/usr/bin/plutil -lint "$effective_entitlements" >/dev/null

if ! /usr/bin/python3 - "$profile_plist" <<'PY'
import datetime
import plistlib
import sys

with open(sys.argv[1], "rb") as stream:
    expiry = plistlib.load(stream)["ExpirationDate"]
if expiry.tzinfo is None:
    expiry = expiry.replace(tzinfo=datetime.timezone.utc)
raise SystemExit(0 if expiry > datetime.datetime.now(datetime.timezone.utc) else 1)
PY
then
  echo "Provisioning profile is expired: $profile_expiration" >&2
  exit 5
fi

app="$root/.build/appstore/Leafspan.app"
pkg="$root/.build/appstore/Leafspan-macOS.pkg"
mkdir -p "$root/.build/appstore"
if [[ -e "$app" || -e "$pkg" ]]; then
  echo "Existing packaging output detected; clean artifacts deliberately first." >&2
  exit 6
fi

cd "$root"
"$root/scripts/build-pks-core-xcframework.sh"
test -f "$root/.build/pks-native/PKSCore.xcframework/Info.plist"
swift build -c release --arch arm64
release_bin="$(swift build -c release --arch arm64 --show-bin-path)"

mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$release_bin/PKSNotes" "$app/Contents/MacOS/PKSNotes"
cp "$root/Resources/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
cp "$info" "$app/Contents/Info.plist"
cp "$root/Resources/PrivacyInfo.xcprivacy" "$app/Contents/Resources/PrivacyInfo.xcprivacy"
for lproj in "$root/Resources/"*.lproj; do
  [[ -d "$lproj" ]] || continue
  cp -R "$lproj" "$app/Contents/Resources/"
done
cp "$profile" "$app/Contents/embedded.provisionprofile"
for bundle in "$release_bin/"*.bundle; do
  [[ -d "$bundle" ]] || continue
  [[ "$(basename "$bundle")" == *Tests.bundle ]] && continue
  cp -R "$bundle" "$app/Contents/Resources/"
done
# Bundle.module traps if its SwiftPM resource bundle is absent after packaging.
rich_assets="$app/Contents/Resources/LeafspanShared_LeafspanShared.bundle/Contents/Resources/RichRender"
for asset in mermaid.min.js katex.min.js katex.min.css; do
  test -s "$rich_assets/$asset" || {
    echo "Packaged Leafspan rich-render resource is missing: $asset" >&2
    exit 11
  }
done
for required_api in NSPrivacyAccessedAPICategoryUserDefaults NSPrivacyAccessedAPICategoryFileTimestamp NSPrivacyAccessedAPICategorySystemBootTime NSPrivacyAccessedAPICategoryDiskSpace; do
  grep -q "$required_api" "$app/Contents/Resources/PrivacyInfo.xcprivacy" || {
    echo "Packaged macOS PrivacyInfo.xcprivacy is missing $required_api" >&2
    exit 13
  }
done
chmod 755 "$app/Contents/MacOS/PKSNotes"

# Downloaded profiles and copied resources can carry Finder/browser provenance.
# App Store packages must not contain quarantine metadata, so normalize the
# assembled bundle before signing rather than mutating the source profile.
/usr/bin/xattr -cr "$app"

codesign --force --timestamp --sign "$PKS_NOTES_APP_SIGN_IDENTITY" \
  --entitlements "$effective_entitlements" "$app"
codesign --verify --deep --strict --verbose=2 "$app"

signed_team="$(codesign -dv --verbose=4 "$app" 2>&1 | /usr/bin/sed -nE 's/^TeamIdentifier=(.*)$/\1/p')"
if [[ "$signed_team" != "$profile_team" ]]; then
  echo "Signed app TeamIdentifier mismatch: profile=$profile_team app=${signed_team:-none}" >&2
  exit 7
fi

codesign -d --entitlements :- "$app" > "$signed_entitlements" 2>/dev/null
signed_app_id="$(/usr/libexec/PlistBuddy -c 'Print :com.apple.application-identifier' "$signed_entitlements" 2>/dev/null || true)"
signed_entitlement_team="$(/usr/libexec/PlistBuddy -c 'Print :com.apple.developer.team-identifier' "$signed_entitlements" 2>/dev/null || true)"
if [[ "$signed_app_id" != "$profile_app_id" || "$signed_entitlement_team" != "$profile_team" ]]; then
  echo "Signed application identity entitlements do not match provisioning profile." >&2
  exit 8
fi

for key in \
  com.apple.security.app-sandbox \
  com.apple.security.device.audio-input \
  com.apple.security.files.bookmarks.app-scope \
  com.apple.security.files.user-selected.read-write \
  com.apple.security.network.client
do
  value="$(/usr/libexec/PlistBuddy -c "Print :$key" "$signed_entitlements" 2>/dev/null || true)"
  if [[ "$value" != "true" ]]; then
    echo "Signed app is missing required entitlement $key" >&2
    exit 9
  fi
done

if /usr/bin/xattr -r "$app" 2>/dev/null | /usr/bin/grep -q 'com.apple.quarantine'; then
  echo "Packaged app still contains com.apple.quarantine metadata." >&2
  exit 10
fi

productbuild --sign "$PKS_NOTES_INSTALLER_SIGN_IDENTITY" --component "$app" /Applications "$pkg"
/usr/sbin/pkgutil --check-signature "$pkg"

echo "Mac App Store artifact: $pkg"
echo "Bundle: $bundle_id $version ($build)"
echo "Team: $profile_team"

if [[ "${SKIP_AUTO_TAG:-0}" != "1" ]]; then
  repo_root="$(cd "$root/../.." && pwd)"
  tag_args=(--platform macos --version "$version" --build "$build")
  if [[ "${AUTO_TAG_PUSH:-0}" == "1" ]]; then
    tag_args+=(--push)
  fi
  if [[ "${AUTO_TAG_ALLOW_DIRTY:-0}" == "1" ]]; then
    tag_args+=(--allow-dirty)
  fi
  if python3 "$repo_root/scripts/auto_release_tag.py" "${tag_args[@]}"; then
    true
  elif [[ "${AUTO_TAG_STRICT:-0}" == "1" ]]; then
    exit 12
  else
    echo "Warning: auto release tag skipped (set AUTO_TAG_STRICT=1 to fail on dirty tree or tag conflict)." >&2
  fi
fi

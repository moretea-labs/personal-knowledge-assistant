#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IPAD_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
REPO_ROOT="$(cd "${IPAD_DIR}/../.." && pwd)"

ARCHIVE_PATH="${ARCHIVE_PATH:-${IPAD_DIR}/.build/appstore/LeafspanIPad.xcarchive}"
EXPORT_PATH="${EXPORT_PATH:-${IPAD_DIR}/.build/appstore/export}"
DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-K848A29AJ5}"
DO_EXPORT=0
SKIP_AUTO_TAG="${SKIP_AUTO_TAG:-0}"
AUTO_TAG_PUSH="${AUTO_TAG_PUSH:-0}"

for arg in "$@"; do
  case "$arg" in
    --export) DO_EXPORT=1 ;;
    --skip-tag) SKIP_AUTO_TAG=1 ;;
    --push-tag) AUTO_TAG_PUSH=1 ;;
    *) echo "Unknown argument: $arg" >&2; exit 2 ;;
  esac
done

echo "==> 1. Regenerating Xcode project via XcodeGen"
(cd "${IPAD_DIR}" && xcodegen generate)

echo "==> 2. Running pre-archive static, localization, perf & contract gates"
python3 "${REPO_ROOT}/scripts/check_ipad_localization.py"
python3 "${REPO_ROOT}/scripts/check_perf_hygiene.py"
python3 "${REPO_ROOT}/scripts/check_leafspan_architecture_ratchet.py"
python3 "${REPO_ROOT}/scripts/check_leafspan_loop_contract.py"

echo "==> 3. Archiving LeafspanIPad (Release, generic/platform=iOS)"
mkdir -p "$(dirname "${ARCHIVE_PATH}")"
rm -rf "${ARCHIVE_PATH}"

xcodebuild archive \
  -jobs 4 \
  -project "${IPAD_DIR}/LeafspanIPad.xcodeproj" \
  -scheme LeafspanIPad \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -archivePath "${ARCHIVE_PATH}" \
  DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM}" \
  CODE_SIGN_STYLE=Automatic \
  COMPILATION_CACHE_ENABLE_CACHING=NO \
  OTHER_SWIFT_FLAGS='$(inherited) -j 1' \
  -allowProvisioningUpdates

APP_BUNDLE="${ARCHIVE_PATH}/Products/Applications/Leafspan.app"
if [[ ! -d "${APP_BUNDLE}" ]]; then
  echo "ERROR: Expected app bundle at ${APP_BUNDLE}" >&2
  exit 1
fi

echo "==> 4. Verifying archived bundle release invariants"
PLIST="${APP_BUNDLE}/Info.plist"
SHORT_VER=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "${PLIST}")
BUILD_VER=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "${PLIST}")
NON_EXEMPT=$(/usr/libexec/PlistBuddy -c "Print :ITSAppUsesNonExemptEncryption" "${PLIST}")
LAUNCH_BG=$(/usr/libexec/PlistBuddy -c "Print :UILaunchScreen:UIColorName" "${PLIST}")

echo "    CFBundleShortVersionString    = ${SHORT_VER}"
echo "    CFBundleVersion               = ${BUILD_VER}"
echo "    ITSAppUsesNonExemptEncryption = ${NON_EXEMPT}"
echo "    UILaunchScreen.UIColorName    = ${LAUNCH_BG}"

[[ "${NON_EXEMPT}" == "false" ]] || { echo "ERROR: ITSAppUsesNonExemptEncryption must be false" >&2; exit 1; }
[[ "${LAUNCH_BG}" == "LaunchBackground" ]] || { echo "ERROR: UILaunchScreen.UIColorName must be LaunchBackground" >&2; exit 1; }
[[ -s "${APP_BUNDLE}/PrivacyInfo.xcprivacy" ]] || { echo "ERROR: Missing or empty PrivacyInfo.xcprivacy in bundle" >&2; exit 1; }
for required_api in NSPrivacyAccessedAPICategoryUserDefaults NSPrivacyAccessedAPICategoryFileTimestamp NSPrivacyAccessedAPICategorySystemBootTime NSPrivacyAccessedAPICategoryDiskSpace; do
  grep -q "${required_api}" "${APP_BUNDLE}/PrivacyInfo.xcprivacy" || { echo "ERROR: App PrivacyInfo.xcprivacy missing ${required_api}" >&2; exit 1; }
done
for asset in mermaid.min.js katex.min.js katex.min.css; do
  [[ -s "${APP_BUNDLE}/LeafspanShared_LeafspanShared.bundle/RichRender/${asset}" ]] || { echo "ERROR: Missing or empty ${asset} in RichRender bundle" >&2; exit 1; }
done
for locale in en zh-Hans; do
  for strings_file in Localizable.strings InfoPlist.strings; do
    [[ -s "${APP_BUNDLE}/${locale}.lproj/${strings_file}" ]] || { echo "ERROR: Missing or empty ${locale}.lproj/${strings_file} in app bundle" >&2; exit 1; }
  done
done

WIDGET_BUNDLE="${APP_BUNDLE}/PlugIns/LeafspanWidget.appex"
WIDGET_PLIST="${WIDGET_BUNDLE}/Info.plist"
if [[ -s "${WIDGET_PLIST}" ]]; then
  WIDGET_SHORT_VER=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "${WIDGET_PLIST}")
  WIDGET_BUILD_VER=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "${WIDGET_PLIST}")
  echo "    Widget ShortVersionString     = ${WIDGET_SHORT_VER}"
  echo "    Widget BuildVersion           = ${WIDGET_BUILD_VER}"
  [[ "${WIDGET_SHORT_VER}" == "${SHORT_VER}" ]] || { echo "ERROR: Widget CFBundleShortVersionString (${WIDGET_SHORT_VER}) != app (${SHORT_VER})" >&2; exit 1; }
  [[ "${WIDGET_BUILD_VER}" == "${BUILD_VER}" ]] || { echo "ERROR: Widget CFBundleVersion (${WIDGET_BUILD_VER}) != app (${BUILD_VER})" >&2; exit 1; }
  [[ -s "${WIDGET_BUNDLE}/PrivacyInfo.xcprivacy" ]] || { echo "ERROR: Missing or empty PrivacyInfo.xcprivacy in widget bundle" >&2; exit 1; }
  for required_api in NSPrivacyAccessedAPICategoryUserDefaults NSPrivacyAccessedAPICategoryFileTimestamp NSPrivacyAccessedAPICategorySystemBootTime NSPrivacyAccessedAPICategoryDiskSpace; do
    grep -q "${required_api}" "${WIDGET_BUNDLE}/PrivacyInfo.xcprivacy" || { echo "ERROR: Widget PrivacyInfo.xcprivacy missing ${required_api}" >&2; exit 1; }
  done
  for locale in en zh-Hans; do
    for strings_file in Localizable.strings InfoPlist.strings; do
      [[ -s "${WIDGET_BUNDLE}/${locale}.lproj/${strings_file}" ]] || { echo "ERROR: Missing or empty ${locale}.lproj/${strings_file} in widget bundle" >&2; exit 1; }
    done
  done
else
  echo "ERROR: Missing or empty embedded widget extension Info.plist at ${WIDGET_PLIST}" >&2
  exit 1
fi

echo "==> Archive verified successfully: ${ARCHIVE_PATH}"

if [[ "${DO_EXPORT}" == "1" ]]; then
  echo "==> 5. Exporting App Store Connect .ipa"
  rm -rf "${EXPORT_PATH}"
  mkdir -p "${EXPORT_PATH}"
  EXPORT_PLIST="${EXPORT_PATH}/ExportOptions.plist"
  cat > "${EXPORT_PLIST}" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key>
  <string>app-store-connect</string>
  <key>signingStyle</key>
  <string>automatic</string>
  <key>teamID</key>
  <string>${DEVELOPMENT_TEAM}</string>
  <key>destination</key>
  <string>export</string>
  <key>stripSwiftSymbols</key>
  <true/>
  <key>uploadSymbols</key>
  <true/>
</dict>
</plist>
EOF

  xcodebuild -exportArchive \
    -archivePath "${ARCHIVE_PATH}" \
    -exportPath "${EXPORT_PATH}" \
    -exportOptionsPlist "${EXPORT_PLIST}" \
    -allowProvisioningUpdates

  echo "==> Export completed: ${EXPORT_PATH}"
fi

if [[ "${SKIP_AUTO_TAG}" != "1" ]]; then
  TAG_ARGS=(--platform ios --version "${SHORT_VER}" --build "${BUILD_VER}")
  if [[ "${AUTO_TAG_PUSH}" == "1" ]]; then
    TAG_ARGS+=(--push)
  fi
  if [[ "${AUTO_TAG_ALLOW_DIRTY:-0}" == "1" ]]; then
    TAG_ARGS+=(--allow-dirty)
  fi
  if python3 "${REPO_ROOT}/scripts/auto_release_tag.py" "${TAG_ARGS[@]}"; then
    true
  elif [[ "${AUTO_TAG_STRICT:-0}" == "1" ]]; then
    exit 12
  else
    echo "Warning: auto release tag skipped (set AUTO_TAG_STRICT=1 to fail on dirty tree or tag conflict)." >&2
  fi
fi

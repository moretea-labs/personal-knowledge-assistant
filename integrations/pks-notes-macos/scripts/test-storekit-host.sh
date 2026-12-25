#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
# Reuse the same checkout and DerivedData on every StoreKit regression run.
# Deleting DerivedData here previously forced a full rebuild per test session.
derived="${PKS_NOTES_STOREKIT_DERIVED_DATA:-$root/.build/storekit-host-derived}"

cd "$root/StoreKitTestHost"

# Keep Xcode's default "Sign to Run Locally" test-host signing here.
# It is the canonical local StoreKitTest environment and verifies all three
# StoreKit flows. Apple Development / Distribution signing belongs to the
# separate App Store Sandbox and release gates.
xcodebuild \
  -jobs 4 \
  -project PKSNotesStoreKitHost.xcodeproj \
  -scheme PKSNotesStoreKitHost \
  -destination "platform=macOS,arch=arm64" \
  -derivedDataPath "$derived" \
  SDK_STAT_CACHE_ENABLE=NO \
  COMPILATION_CACHE_ENABLE_CACHING=NO \
  OTHER_SWIFT_FLAGS='$(inherited) -j 1' \
  test \
  -only-testing:PKSNotesStoreKitHostTests/ProPurchaseHostTests

# Leafspan iPad

Maintain the shared App Store name, subtitle and iPadOS keywords in [App Store metadata](../pks-notes-macos/APPSTORE_METADATA.md).

The iPad host uses the shared package at ../leafspan-shared and is generated from project.yml with XcodeGen.

## Physical iPad build and launch

Connect and unlock an iPad, approve Trust This Computer, and enable Developer Mode. Confirm that the device is available in Xcode -> Window -> Devices and Simulators.

From this directory:

    ./scripts/run-on-ipad.sh

If multiple physical iPads are connected, specify the target device:

    ./scripts/run-on-ipad.sh <physical-iPad-UDID>

To produce and verify a signed physical-device build without installing:

    ./scripts/run-on-ipad.sh --build-only

The script deliberately excludes simulators and iPhones. It uses Xcode automatic signing with the configured Development Team and a dedicated DerivedData path outside the repository. It fails when no physical iPad is connected, rather than reporting a simulator launch as device success.

After changing project.yml, regenerate the checked-in Xcode project:

    xcodegen generate

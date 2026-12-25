# Leafspan Privacy Policy

**Effective date: December 12, 2026**

This policy applies to **Leafspan** for macOS, iPadOS, and iOS (`com.moretea.pks.notes`).

## Summary

Leafspan is a local-first Markdown, PDF, and visual knowledge workspace. The developer does not operate a Leafspan account system, analytics service, advertising service, telemetry backend, or custom cloud sync service.

## Notes and files

Leafspan reads and writes only folders and files that you choose to open. Access is provided through the platform's App Sandbox, security-scoped permissions, and, on iPadOS, the system Files document picker.

The developer does not receive or store the contents of your Markdown notes, PDFs, `.leafnote` whiteboards, mind maps, MindNode files, filenames, or local file paths.

If you choose a folder in iCloud Drive, synchronization is provided by Apple and is governed by your Apple/iCloud settings and Apple's policies. Leafspan does not operate a separate sync server.

## Optional local PKS integration

On macOS, Leafspan can connect to an optional Personal Knowledge System service at `127.0.0.1` on the same Mac for local cross-source search and related-knowledge features. This connection uses the local loopback interface; Leafspan does not send those requests to a developer-operated server. The iPadOS app does not use this Mac-local integration.

The app remains fully usable for its core Markdown, file-management, PDF, whiteboard, and mind-map features when that optional local service is unavailable.

## Voice capture and speech recognition

Voice dictation and voice flash capture are optional, user-initiated features. When you choose to start a recording, Leafspan requests system Microphone and Speech Recognition permissions and uses Apple's Speech framework (preferring on-device recognition when supported by your device and locale) to transcribe speech directly into your local Markdown notes.

The developer does not operate a speech server and never receives, stores, or transmits your audio recordings or transcripts. If Apple's Speech framework falls back to Apple-managed recognition on a device/locale without on-device dictation assets, that processing is governed by Apple's privacy policy.

## Purchases

**Leafspan Pro** (`com.moretea.pks.notes.pro`) is a one-time non-consumable in-app purchase handled by Apple's StoreKit.

Apple provides product information, localized pricing, purchase processing, transaction verification data, and restore services. Leafspan verifies Apple transactions on the device to determine whether Pro is unlocked. The developer does not operate a receipt-validation server and does not receive your Apple Account credentials or payment-card information.

Apple's own privacy terms apply to App Store and payment processing.

## External links

If you choose to open a web source in your browser, the destination website and your browser may process data under their own privacy policies. Leafspan does not control those external services.

## Data retention

Because Leafspan has no developer-operated account or application backend, the developer has no Leafspan user profile, note database, or cloud copy to retain or delete.

Your documents remain in the locations you selected. App preferences and sandbox access bookmarks are stored locally by the app and operating system and can be removed by deleting the app's local data.

## Support and privacy questions

For support or privacy questions, use the public support channel described in [SUPPORT.md](SUPPORT.md) or visit [moretea-lab.tech/leafspan/support/](https://moretea-lab.tech/leafspan/support/).

Do not post private note contents, credentials, tokens, or sensitive local paths in a public issue. Security vulnerabilities or accidental data exposure should be reported through the private process described in [SECURITY.md](SECURITY.md).

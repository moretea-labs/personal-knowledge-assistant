# Leafspan — App Store Connect Metadata Draft

This file owns shared App Store names and subtitles for iPad and Mac, platform-specific keywords, and the macOS submission copy. The 2026-12-17 search fields are candidates pending App Store Connect review. Keep it synchronized with the shipped feature set. Do not put a fixed Pro price in metadata; StoreKit/App Store Connect owns storefront pricing.

## App identity

- Bundle ID: `com.moretea.pks.notes`
- App name (en-US): `Leafspan` — updated in App Store Connect on 2026-11-12. The zh-Hans App Info localization has not yet been created.
- Primary category draft: Productivity
- App price: Free
- Pro model: one Non-Consumable In-App Purchase
- Pro Product ID: `com.moretea.pks.notes.pro`
- App Store Connect App ID: `6831932674`
- App Store Connect IAP Apple ID: `6831933705`
- App Store Connect SKU: `pks-notes-mac-2026`
- First macOS version: `1.0`; source candidate build number `3` (not uploaded). Existing uploaded build `2` is older and not a verified candidate for the latest source.
- Sign-in required: No

## Current App Store Connect draft state (live recheck 2026-12-11)

- User-authorized configuration copied the real review contact from TempoVela's released `1.2` version on the same Apple team. Leafspan review detail `dfe0c57e-c386-403c-8d7f-5a6b79922b99` now has complete contact information, `demoAccountRequired=false`, and Leafspan-specific review notes. Private contact values remain in App Store Connect.
- Copyright is `© 2026 Guilian Zhang`, matching TempoVela. Browser reload verified the saved contact, copyright, no-login setting and notes.
- Official release preflight now reports only **no App Store build assigned to version 1.0** as its explicit blocker. It still does not certify all submission requirements. The Mac product page has **0/10 screenshots**; IAP `6831933705` is still `MISSING_METADATA`. No build upload, submission or publication occurred.

### Historical preflight (2026-11-24)

- App Info en-US localization is `Leafspan` with subtitle `Local Markdown & Mind Maps`; the Privacy Policy URL points to the current `main` branch.
- macOS version `1.0` remains `PREPARE_FOR_SUBMISSION`. Its existing en-US version localization now matches the Leafspan description, keywords, promotional text, and Support URL in this file.
- App Info and version metadata each currently expose only one localization (`en-US`). The zh-Hans copy below is ready in this source draft but has not been created in App Store Connect; the available connector supports updating existing localizations but does not expose a create-localization action.
- App age rating and version copyright remain unresolved submission inputs. Review contact name/email/phone remain required and must be supplied as real values; do not invent placeholders.
- IAP `6831933705` exists. `Leafspan Pro` is the intended Reference Name and en-US/zh-Hans display name in this source draft, but the current connector cannot read or update IAP localizations; its actual App Store Connect name remains unverified.
- App Store Connect contains only builds `1` and `2`; build `2` is `VALID`. The current local source candidate is build `3` and has not been uploaded.
- Live release preflight on 2026-11-24 returned `incomplete`: macOS `1.0` is still `PREPARE_FOR_SUBMISSION`, with en-US description and Support URL present. The two explicit provider blockers are **no App Store build assigned to version 1.0** and **no App Review details linked to version 1.0**. Screenshot coverage/processing, App Privacy, age rating, trade/export compliance, availability, and final Apple submission eligibility were not verified by this preflight. Evidence: `PLG-OBS-c4fa0d70be6213736bb5b5bb`.
- No App Review submission record was created. This remains a read-only draft/preflight state; no build upload, review submission, or publication occurred.
- **Connector routing guard:** always pass explicit `app_id=6831932674` for Leafspan App Store Connect actions. The connector global default `6775778505` belongs to Avela and must never be used for Leafspan. Verified by exact Bundle ID lookup on 2026-11-12.
- The available screenshot-set read action rejects a `MAC_OS` version as unsupported; macOS screenshot upload state is not verified through that connector and remains a release gate.

## Required external values before submission

These values must be real and verified before creating the final submission; only the support and privacy URLs must be public:

- Support URL: `https://github.com/moretea-labs/personal-knowledge-assistant/blob/main/SUPPORT.md` — **VERIFIED public (HTTP 200, 2026-11-08)**
- Privacy Policy URL: `https://github.com/moretea-labs/personal-knowledge-assistant/blob/main/PRIVACY.md` — **VERIFIED public (HTTP 200, 2026-11-08)**
- App Review contact name/email/international phone: **CONFIGURED and read-back verified in ASC, 2026-12-11**
- Copyright owner/year: `© 2026 Guilian Zhang` — **CONFIGURED and read-back verified, 2026-12-11**
- Final App Store Connect SKU: `pks-notes-mac-2026` — **VERIFIED**

Do not invent placeholders in App Store Connect.

## en-US

### App Name

Leafspan: PDF Notes & Markup

### Subtitle

Local Markdown & Mind Maps

### Description

Leafspan is a native macOS workspace for people who keep their knowledge in plain Markdown files.

Your notes stay in the folder you choose. There is no account, custom sync service, subscription, or proprietary document format.

Free features:
- Open and manage an existing Markdown folder.
- Create, edit, rename, move, and preview Markdown notes. Search Markdown filenames and note content in the selected workspace.
- Preview PDFs alongside your notes.
- Use Quick Open, Recent, Favorites, document outline, wiki links, and basic local search/navigation.
- Keep working even when the optional local related-knowledge service is unavailable.

Leafspan Pro is a one-time in-app purchase that unlocks advanced knowledge tools:
- Editable mind maps backed by the same Markdown file.
- MindNode interoperability and portable outline exchange.
- Backlinks, related-knowledge, and relationship views.

Your existing Markdown and PDF files remain accessible and editable even if a Pro entitlement is unavailable or later revoked.

### Keywords

**macOS**

annotate,reader,highlight,research,study,outline,editor,offline,writing,backlinks,wiki,knowledge

**iPadOS**

notebook,annotate,reader,highlight,handwriting,pencil,study,student,journal,outline,sketch,offline

### Promotional text draft

Own your notes as plain Markdown. Edit locally, visualize outlines as mind maps, and unlock advanced knowledge tools with a one-time Pro purchase.

## zh-Hans

### App Name

Leafspan - PDF批注与阅读笔记

### Subtitle

Markdown 编辑器与思维导图

### Description

Leafspan 是一款原生 macOS 知识笔记工具，面向希望把资料长期保存在普通 Markdown 文件中的用户。

你的笔记始终保存在自己选择的文件夹中。Leafspan 不要求注册账号，不依赖自建同步服务器，不采用订阅制，也不会把文档锁进专有格式。

免费功能：
- 打开并管理已有 Markdown 文件夹。
- 新建、编辑、重命名、移动和预览 Markdown 笔记；搜索所选工作区中的 Markdown 文件名与正文。
- 在笔记工作区中预览 PDF。
- 使用快速打开、最近使用、收藏、文档大纲、Wiki 链接和基础本地搜索/导航。
- 即使可选的本地相关知识服务不可用，也可以继续正常管理和编辑文件。

Leafspan Pro 为一次性 App 内购买，解锁高级知识功能：
- 基于同一 Markdown 文件的可编辑思维导图。
- MindNode 互通与可移植的大纲交换。
- 反向链接、相关知识与关系视图。

即使 Pro 权益暂时不可用或之后被撤销，你已有的 Markdown 与 PDF 文件仍可继续访问和编辑。

### Keywords

**macOS**

笔记本,知识库,知识管理,双链,反向链接,大纲,论文,文献,摘录,高亮,写作,白板,手绘,脑图,卡片盒,本地文件,离线,读书,学习,考研,无纸化,流程图,公式

**iPadOS**

笔记本,记事本,无纸化,手账,手写,手写笔,论文,文献,阅读器,考研,学习,复习,读书,脑图,大纲,画板,白板,备忘录,写作,日记,文档,知识库,双链,离线,摘录,高亮,流程图,公式

### Promotional text draft

笔记始终是你自己的 Markdown 文件。原生本地编辑、思维导图，以及一次性买断解锁的高级知识能力。

## App Privacy declaration draft

Current implementation intent:

- Select **No, we do not collect data from this app** only after confirming the release build contains no analytics, ads, telemetry, developer-operated account service, or third-party SDK that collects user data.
- User documents remain in the local/iCloud folder selected by the user.
- StoreKit purchase processing is handled by Apple; Leafspan does not run a custom payment or entitlement server.
- The optional local related-knowledge service is local and its absence must not block Markdown/file workflows.
- Markdown can contain user-provided external links or images; those destinations are selected by the user's content, not a Leafspan data-collection service.

The public privacy policy must accurately describe the final release behavior.

### Current source/dependency audit (2026-11-07)

- Direct package graph: MarkdownUI → NetworkImage and swift-cmark only.
- Source scan finds no analytics, advertising, telemetry, crash-reporting or tracking SDK integration. The only fixed application network endpoint is the optional local related-knowledge service at `127.0.0.1:3217`; user-authored Markdown may also reference external images/links selected by the user's own content.
- No `PrivacyInfo.xcprivacy` is added solely for Required Reason APIs in this macOS-only V1: Apple's current Required Reason API platform list does not include macOS. Re-check Apple submission requirements and the final dependency graph immediately before upload.
- App Store Connect App Privacy answers are still mandatory. Select “No, we do not collect data from this app” only if the final release audit remains consistent with the implementation above.

## Non-Consumable IAP

- Type: Non-Consumable
- Reference Name: `Leafspan Pro`
- Product ID: `com.moretea.pks.notes.pro`
- Initial China pricing intent: target approximately CNY ¥98 in App Store Connect. Never hardcode this price in the app or metadata; the app displays `Product.displayPrice`.

### en-US

- Display Name: `Leafspan Pro`
- Description: `Mind maps, MindNode and knowledge links`

### zh-Hans

- Display Name: `Leafspan Pro`
- Description: `思维导图、MindNode 与知识关联`

### IAP review notes draft

Leafspan Pro is a one-time non-consumable purchase. It unlocks editable mind maps, MindNode interoperability, and related-knowledge views. Core Markdown/PDF/file management remains free.

To review:
1. Open any Markdown note.
2. Choose the Mind Map control, or open Settings → Pro.
3. Complete the purchase with the App Store Sandbox account.
4. Verify the Pro feature becomes available.
5. Use Restore Purchases in Settings → Pro to verify restore behavior.

No account or demo login is required.

## App Review notes — copy/paste candidate

Leafspan does not require an account, demo login, subscription, custom payment system, or developer-operated server.

Reviewer setup:
1. Launch Leafspan and choose any writable folder. An empty folder is valid; Leafspan can create Markdown notes there. File access uses the macOS user-selected-folder sandbox entitlement and a persistent security-scoped bookmark.
2. Free workflow: create/open a Markdown note, edit and save it, use Quick Open/local search, and open a PDF from the same workspace. These workflows do not require the optional related-knowledge service.
3. Pro workflow: open **Settings → Pro**. `Leafspan Pro` is one non-consumable in-app purchase (`com.moretea.pks.notes.pro`). Use Apple's App Store Sandbox purchase flow; after purchase, verify editable Mind Map/MindNode/relationship features are available. Use **Restore Purchases** in the same screen to verify restore behavior.
4. If the optional related-knowledge service is absent, ordinary local Markdown/PDF/file workflows must continue. The Pro relationship surface may show related knowledge as unavailable; local backlinks remain available there.

No reviewer credentials are required. Do not place private developer files in the review workspace.

Before this text is copied into App Store Connect, create the version's App Review Details record with real contact name/email/phone and associate the final accepted build. The 2026-11-24 live preflight confirms both are still missing.

## Screenshot plan

Use real app UI with synthetic/non-personal demo notes only. Do not expose the developer's personal workspace.

Mac screenshots:
- Exact size: 1440 × 900 px, 16:10, PNG without alpha.
- Prepare both en-US and zh-Hans sets if the UI text differs materially.

Recommended set:
1. Local Markdown workspace — editor/preview with sidebar and a synthetic note.
2. Search and knowledge navigation — Quick Open/search/wiki/backlink workflow.
3. Pro mind map — clearly identify in surrounding metadata that Mind Map is a Pro feature requiring the one-time IAP.
4. Settings → Pro — use as the IAP App Review screenshot and show the actual StoreKit purchase/restore UI.

Before capture:
- switch to a dedicated synthetic demo workspace;
- hide personal filenames/content;
- use the actual shipping build and current UI;
- restore the developer's original workspace/preferences after capture.

## Submission gates

Do not submit until all are true:

- Mac App Distribution + Mac Installer Distribution identities exist in the correct team.
- Matching macOS App Store provisioning profile exists for `com.moretea.pks.notes`.
- `scripts/package-appstore.sh` succeeds and validates profile/team/entitlements/pkg signature.
- App Store Connect app + non-consumable IAP exist and agreements/tax/banking are ready.
- Apple Sandbox purchase, restore, refund/revocation, Ask-to-Buy approval, dynamic price, and unavailable-storefront paths pass.
- Security-scoped folder bookmark survives relaunch with a sandboxed signed build, including iCloud Drive.
- Support URL, Privacy Policy URL, Review contact, copyright, and final screenshots are supplied.
- Standalone reviewer flow works with the optional local related-knowledge provider absent.

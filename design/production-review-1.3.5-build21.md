# Production Review - 1.3.5 (21)

Verified November 12, 2026 through App Store Connect API and the signed-in
review page. Both production versions are WAITING_FOR_REVIEW and retain
automatic release after approval. Approval has not been granted.

| Platform | Version ID | Build ID | Submission ID | Submitted UTC |
| --- | --- | --- | --- | --- |
| macOS | 08c6c8fc-b482-4808-bd46-be9698dddb67 | b917e0ea-533c-4186-8b14-1cd953fbc16d | 59910906-482f-49cd-b39d-6396c95d5bab | 2026-11-12 17:49:04 |
| iOS | e37d5871-d005-425e-ae7a-6b5011a5dced | 9c542a41-68df-4e23-9381-1f241c2ca304 | 1dae9589-0bc6-4edb-a082-ab5d9de66d92 | 2026-11-12 17:44:49 |

## Listing Changes

Both platforms use the shared name "Copied: Clipboard Manager" and subtitle
"History, Snippets & Lists". Mac and iOS have separate search keywords,
descriptions, and promotional text appropriate to their supported workflows.
The iOS description does not claim background monitoring of every copy.

Four Mac, four iPhone, and four iPad screenshots remain COMPLETE. Contact
information, support URLs, categories, pricing, purchase configuration, and
existing TestFlight tester memberships were not changed. Apple does not allow
What's New for the first iOS production release; changes are in review notes
and the existing TestFlight tester notes instead.

## Review Notes

Mac notes identify the shortcut, toolbar, and deletion-message fixes and
explain Carbon-only shortcut registration without Accessibility or an updater.

The user explicitly chose to resubmit iOS with clarification despite the
unchanged paid sync gate. The exact submitted notes are in
`app-review-1.3.5-ios-clarification.txt`. They disclose the unchanged gate,
request reconsideration of guideline 4.10, distinguish application-specific
CloudKit record synchronization from selling storage, and do not claim that
renaming the feature resolves the rejection or that another app proves
compliance. This remains an unresolved review question.

The existing iOS submission was updated and resubmitted, preserving prior
messages. The final web draft showed iOS 1.3.5 (21), Ready for Review. The Mac
draft was created with the API, checked in the web UI as one macOS 1.3.5 (21)
item, then submitted through the API. Both Waiting for Review states were
subsequently confirmed on the web review page.

The public Mac 1.3.4 release remains available while review is pending. No new
binary upload, website PKG, appcast, or Homebrew release was needed in this step.

API snapshots and receipts are gitignored under `build/production21-*20261112.json`.

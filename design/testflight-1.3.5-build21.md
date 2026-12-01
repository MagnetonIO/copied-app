# TestFlight 1.3.5 (21)

## macOS - What to Test

- Fixed Control+Shift+C popup presentation on macOS 27. Test opening and closing the popup while another app is active, reopening it, and dismissing it after copying.
- Restored compact toolbar controls without oversized glass backgrounds. Check filtering, new lists, monitoring, copy, favorites, pinning, and trash.
- Simplified deletion warnings without implementation details. The warning still explains that deletion affects synced devices and cannot be undone.
- Check that up/down navigation and cross-device sync continue to work.

## iOS - What to Test

- Simplified the Delete All Data warning and completion message. They explain the effect on synced devices without technical implementation details.
- Check clipping capture, the share/action extensions, and cross-device sync for regressions.

Do not delete a real library to test the warning. Use disposable test data for destructive testing.

## Scope

TestFlight only. No production App Store submission, website PKG, appcast, or Homebrew release is included.

## Verification - November 11, 2026

- Signed macOS archive passed `scripts/verify-mas-build.sh` (sandbox, Carbon hotkey, no privileged keyboard APIs, no Sparkle).
- Exported iOS IPA and both extensions passed `scripts/verify-ios-build.sh`, including StoreKit-only unlock and action-icon validation.
- Final macOS regression suite: 71 passed, zero failures (`build/macos27-build21-final.xcresult`).
- Apple processed both 1.3.5 (21) uploads as VALID. Internal testing is IN_BETA_TESTING.
- Both builds have their English tester notes, are assigned to External Users, and are WAITING_FOR_BETA_REVIEW with automatic notifications enabled. Existing tester memberships were preserved.
- macOS build ID: `b917e0ea-533c-4186-8b14-1cd953fbc16d`.
- iOS build ID: `9c542a41-68df-4e23-9381-1f241c2ca304`.
- Mac PKG SHA-256: `5cfdb25828cb38f935439e61de03e4de882de07bd6445d8365a846dfa07c3636`.
- iOS IPA SHA-256: `d92cf76d1f494a27c79f87a202c5af949a959eba68e1476448c30cc7caa765e2`.

Both uploaders reported UPLOAD SUCCEEDED but Fastlane exited on the incidental local `CDUploaderStateInfoResumeFilePath` error. Apple upload COMPLETE and build VALID were independently verified; do not re-upload this version/build pair.

The marketing version advances because macOS 1.3.4 is already released. Existing production versions and the rejected iOS submission were not replaced or resubmitted.

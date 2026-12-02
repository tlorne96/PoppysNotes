# Poppy's Notes — offline notebook upgrade

The app remains local-first. No cloud services, OneNote file-format compatibility, or account requirement have been added.

- [x] Organise notes into notebooks, sections and pages with responsive navigation and search across page titles/text.
- [x] Combine positioned typed text, multiple embedded images and stylus ink on the same page. Provide deliberate text/draw/move tools, touch navigation, pen colours/widths, erasing and page backgrounds.
- [x] Add bounded per-page undo/redo and eliminate shared-list page corruption. Save only after meaningful edits, with debouncing and ordered writes.
- [x] Store documents in durable application files with recovery, migrate the old workspace without deleting it, and support portable offline backup/import containing images.
- [x] Add focused model/storage and UI regression tests; run analysis and tests. Flutter 3.50.1 / Dart 3.14.0: no analyzer issues; all 149 tests passed on 2 December 2026. Real Flutter tablet portrait/landscape, phone and desktop previews were rendered and inspected.
- [x] Refine the Samsung Tab Active5 pen workflow: Draw on startup, sampled pressure, reported barrel-button erasing, overlapping-touch suppression, cancellation and rotation regressions, and representative tablet sizes.
- [x] Install the authorized Android SDK and build components using the accepted licence, reusing the existing OpenJDK and leaving global PATH and Developer Mode unchanged.
- [x] Build and verify an ARM64 Android debug APK. Version 1.1.0, split-ABI versionCode 2002, minSdk 24 / targetSdk 36, debug v2 signature verified. AGP patched from 9.1.0 to 9.1.1 to satisfy Flutter's minimum requirement. Release assets include verification notes and checksums.
- [ ] Smoke-test on a physical Tab Active5: S Pen pressure/button/palm behaviour, native camera/gallery and backup dialogs, persistence after reopening, rotation and pinch zoom. No physical-device validation is claimed.
- [ ] Future maintenance: upgrade the Gradle/AGP/Kotlin toolchain together when convenient; Flutter emitted non-blocking future-support warnings for the currently working versions.

Existing icon and warm notebook styling are retained, with purple-accent notebook navigation. This is a practical first OneNote-style version, not full OneNote feature parity. The v1.1.0 release is an Android debug preview for testing, not a production-signed release.

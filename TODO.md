# Poppy's Notes — offline notebook upgrade

The app remains local-first. No cloud services, OneNote file-format compatibility, or account requirement have been added.

- [x] Organise notes into notebooks, sections and pages with responsive navigation and search across page titles/text.
- [x] Combine positioned typed text, multiple embedded images and stylus ink on the same page. Provide deliberate text/draw/move tools, touch navigation, pen colours/widths, erasing and page backgrounds.
- [x] Add bounded per-page undo/redo and eliminate shared-list page corruption. Save only after meaningful edits, with debouncing and ordered writes.
- [x] Store documents in durable application files with recovery, migrate the old workspace without deleting it, and support portable offline backup/import containing images.
- [x] Add focused model/storage and UI regression tests; Flutter 3.50.1 / Dart 3.14.0: no analyzer issues; all 149 tests passed again for v1.1.1 on 2 December 2026. Real Flutter tablet portrait/landscape, phone and desktop previews were rendered and inspected for the unchanged UI.
- [x] Refine the Samsung Tab Active5 pen workflow: Draw on startup, sampled pressure, reported barrel-button erasing, overlapping-touch suppression, cancellation and rotation regressions, and representative tablet sizes.
- [x] Install the authorized Android SDK and build components using the accepted licence, reusing the existing OpenJDK and leaving global PATH and Developer Mode unchanged.
- [x] Diagnose the v1.1.0 `SharedPreferencesApi.getAll` channel error: the APK lacked compiled generated Android plugin registration after an interrupted pub/tooling preparation step.
- [x] Build v1.1.1 with complete standard plugin registration. Verify unchanged app ID/signing certificate, ARM64-only native code and increased split version code 2002 -> 2003 for an in-place update. No note files, preferences or storage formats are reset or changed by this patch.
- [x] Add checked-in Windows Android build/compiled-APK verification scripts plus a Gradle pre-build guard. Confirm the old APK is rejected, the new APK passes, and Gradle refuses a missing registrant. Keep generated registration ignored rather than hand-maintaining plugin registration.
- [ ] Confirm corrected startup on the physical tablet after installing v1.1.1 as an update; do not uninstall or clear data.
- [ ] Complete physical Tab Active5 smoke testing: S Pen pressure/button/palm behaviour, native camera/gallery and backup dialogs, persistence after reopening, rotation and pinch zoom.
- [ ] Future maintenance: upgrade the Gradle/AGP/Kotlin toolchain together when convenient; Flutter emitted non-blocking future-support warnings for the currently working versions.

Existing icon and warm notebook styling are retained, with purple-accent notebook navigation. This is a practical first OneNote-style version, not full OneNote feature parity. v1.1.1 is an Android debug preview for testing, not a production-signed release. Do not use the original v1.1.0 APK.

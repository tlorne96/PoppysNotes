# Poppy’s Notes

A local-first Flutter notebook inspired by OneNote’s notebook → section → page workflow. Typed text, photos and handwritten ink share a page. Notes do not need an account, network connection or hosted backend. Optional Android update checks contact the public GitHub release API; they do not upload notebooks, ink, images or backups.

The primary target is a **Samsung Galaxy Tab Active5 with S Pen**. The interface supports portrait and landscape: narrow layouts use a navigation drawer and wider layouts show the notebook panel beside the page. Development previews use representative logical sizes, not a claim of testing on the tablet itself.

## Using the notebook

Choose a notebook and section from the navigation panel, then open or add a page. On phones the panel is in the navigation drawer. Search looks across page titles and typed text in every notebook.

The app starts in **Draw** so the pen is ready to write. Ballpoint ink responds to reported pressure; marker and highlighter use a consistent width. Fingers pan rather than drawing ink, and two fingers pinch to zoom. A touch-navigation gesture that overlaps pen input is suppressed until that touch gesture ends, preventing it from moving the page immediately after the pen lifts. This is not a replacement for hardware palm rejection.

When Android reports a primary/secondary stylus barrel button or an inverted stylus, pen-down temporarily erases for that stroke; the following normal pen stroke writes again. Button events depend on the tablet and system software and have not been verified on a physical Tab Active5. This does not configure Samsung Air Command or S Pen remote actions.

The **Text** tool lets you tap an empty part of the page or add a text box from the toolbar. Font size and bold settings apply to new boxes. **Erase** removes a whole stroke, or cuts it into fragments when Partial eraser is enabled. **Move** exposes text-box drag handles and lets you move, resize and remove images. The page background can be plain, ruled or a grid. A primary-button mouse can draw and erase too.

### Precision writing and expansive pages (v1.2.0)

There is no longer a 1,600 × 2,200 sheet edge: write, type, paste images, or move content in any direction, including above and to the left of the starting point. Pan with a finger; pinch or use the toolbar to zoom up to **6,400%**. The bottom-right zoom menu provides precise presets, **Fit all notes**, and **Return to origin**. Fit all notes also supports a very broad overview down to 0.001% for widely separated content. Views are remembered separately for each page during the session; camera movement is not a document edit and does not consume undo history.

For tiny handwriting, choose **Fine nib** (0.25 page units), or use the logarithmic width slider down to **0.10**, then zoom to 800–3,200% and write comfortably. Ink width is stored in page units, so returning to normal zoom makes the handwriting genuinely small rather than changing previously written strokes. Sampling is based on screen distance and preserves the final endpoint and meaningful pressure changes. Partial erasing computes exact segment cuts with interpolated pressure, rather than a coarse resampling grid. Typed text now offers 8, 10 and 12 pt options as well as the original larger sizes.

On desktop, the mouse wheel pans, Shift+wheel pans horizontally, and Ctrl+wheel (or Meta+wheel) zooms around the cursor. Move mode also allows mouse dragging to navigate. Grid/ruled guides adapt their spacing to the zoom level. Paper and ink paint only into the visible viewport, off-screen objects/strokes are culled, and drawing calculations are rebased near the camera to retain precision at distant coordinates.

“Expansive” is not mathematically infinite: the existing validated document format supports coordinates up to ±10,000,000 units, image dimensions and text-box widths up to 100,000 units; the interactive canvas stays just inside the coordinate bound. The 64 MB encoded-document limit still applies. Existing notes keep their original coordinates and schema-4 backups need no migration. The old sheet dimensions are retained for legacy normalized-coordinate files and the opening-view heuristic, not as editing bounds. Large notebooks still need periodic portable backups.

### S Pen performance and image actions (v1.2.1)

The prior preview APK used Flutter debug mode and every pen sample rebuilt the canvas and reconstructed all visible ink. That increased work as more letters were written. The live stroke now repaints independently of widget layout, typed notes, images and completed letters. Completed ink is retained in separate batches; camera-independent geometry is cached in bounded picture chunks, and only newly appended points plus a small unfinished chunk are compiled while writing. Completed points are immutable and can be shared safely by ink-only undo checkpoints instead of copying every previous sample for each new letter. A new pen-down cancels the idle-save timer, and automatic snapshot capture is deferred while the pen is down. Existing durable snapshot validation and recovery protections remain in place.

Tablet builds now default to **Flutter release mode** (ahead-of-time compiled Dart without debug assertions/service overhead). They still use the existing signing certificate for an in-place update; optimized build mode does not mean a new production signing key. Automated tests verify bounded work for 10,000-point strokes and that live samples do not rebuild the canvas or repaint completed letters on a populated page. This is not a measured S Pen latency guarantee: physical Tab Active5 testing is still required.

**Hold an image with a finger** to open **Image actions**, even while Draw is selected. The menu offers **Move / resize**, **Flip horizontally**, **Flip vertically**, **Crop image** and **Delete image**. On desktop, right-click opens the same menu. Move / resize selects Move and exposes the corner handle; both finger and S Pen drags are supported. Fast drags are anchored at finger/pen-down so the initial movement is not lost to gesture slop. In Draw, a normal finger drag still pans over images and the S Pen still writes on top of them.

Crop opens an adjustable selection over the actual displayed image, excluding letterbox margins. Drag the corners or move the selection, then choose **Apply crop**; **Reset** restores the full selection and **Cancel** leaves the image unchanged. Flips and crops produce new embedded PNG bytes offline, retaining the image identity and updating crop placement/size. Delete, flip, crop, move and resize participate in page undo/redo. The original camera/gallery source file is never edited. Crop/flip use the first decoded image frame, consistent with the app's embedded static-image workflow.

Undo and redo retain up to 50 edit snapshots per page during the current session. Switching pages does not mix their content or histories. Use the page menu to rename, duplicate or delete a page. Deleting a page asks for confirmation; undo does not restore deleted pages.

Desktop shortcuts are Ctrl+Z for undo, Ctrl+Y or Ctrl+Shift+Z for redo, and Ctrl+S to flush pending saves. Text fields may handle their own text-editing shortcuts while focused; the toolbar always operates on page history.

### S Pen curve fidelity (v1.2.3)

Android can batch several recorded pen positions into one movement event. The standard Flutter 3.50.1 Android embedding forwards only its current position, losing the historical points that describe a bend. This is documented in [Flutter issue 196867](https://github.com/flutter/flutter/issues/196867) and can make fast rounded handwriting cut across curves instead of following them. It is separate from the earlier retained-ink performance repair; changing pen width or adding stronger smoothing cannot recover missing samples.

The Android host now replays each recorded historical pen/eraser position through the normal Activity/View/Flutter dispatch path, in time order, then forwards the current position exactly once. Pointer IDs, coordinates, pressure, axes, buttons and real terminal actions are retained. Current events are stripped of already-replayed history so a future Flutter history fix cannot duplicate them. Ordinary history-free moves, finger-only navigation, mouse input and hover keep their original path. Pen-down also requests gesture-local unbuffered delivery; if Android still batches events, the replay preserves their samples. The installed Flutter SDK and existing pressure-aware quadratic renderer are unchanged.

Public-API coordinate-frame normalization prevents Android's `addBatch` from rotating or scaling already-transformed coordinates twice. A few basis points on an undispatched copy identify the required mapping; these probe points never reach Flutter or notebook storage. Translation-only input needs no normalization matrix, and history-free input still allocates no events. No shipping reflection or hidden Android API is used.

Final v1.2.3 validation on 7 December 2026 passed clean analysis, all 356 Flutter tests and 32 native JVM regressions. Fast curved-letter tests check dense sample bursts and actual live/completed round-O pixels at 100% and 6,400% zoom on populated pages, while retaining bounded drawing work. Robolectric tests recreate real Android `MotionEvent.addBatch` events and capture packets from the installed release `AndroidTouchProcessor`; three additional mapping tests cover identity, affine scale and quarter-turn math. They do not run Android's native C++ input implementation or confirm physical Tab Active5 latency/handwriting. Try fresh rows of O/e/s after installing the new APK; previously saved angular strokes do not gain points retroactively. No notebook schema, backup, migration or updater change is required.

## Optional Android updates (v1.2.2)

Open **Notebook actions → Check for updates**. The updater compares the installed version with published `tlorne96/PoppysNotes` GitHub releases, including clearly labelled previews, and offers only newer compatible ARM64 release APKs with a SHA-256 digest. It compares semantic versions rather than release dates or alphabetic strings. Drafts, older/equal versions, unrelated assets and unsafe download URLs are ignored. A missing verifiable asset is not installed.

**Check automatically** is enabled by default on Android and can be disabled in the update dialog. It checks at most daily while the app is foregrounded and idle, deferring during active S Pen writing, edits and note saves. A newer release produces a dismissible **View update** notification, not an interrupting modal. Offline or rate-limited automatic checks are quiet; manual checks explain failures and allow retry. This is app-owned foreground checking, not a background service or guaranteed notification while the app is closed.

The dialog shows the installed/new version, preview status, download size and plain-text release notes. **Download update** starts a cancellable download into a dedicated private cache. Downloading does not install anything. Exact byte counts and the published SHA-256 are checked; Android also validates the APK's package identity, newer build code, same current signing certificate, compatibility and release-mode runtime before it can be handed to the installer. Failed or partial downloads cannot be installed. Connections use HTTPS and restricted GitHub asset redirects, with no embedded GitHub token or note data.

After downloading, choose **Install update**. On Android 8 and newer, **Allow installation** may first open the system setting to allow updates from Poppy’s Notes. Return and tap Install update again; granting permission never starts installation automatically. Android's own installer still asks you to confirm **Update**, and device security policy may block sideloading. The app finishes ink and waits for successful note saving before opening settings or the installer; a save failure blocks installation. Always export a portable backup first and install over the existing app, without uninstalling or clearing data.

The updater first appears in v1.2.2: older installed versions cannot check themselves, so install the updater-enabled APK once manually. Subsequent releases must retain the package/signing key, increment the Android build code and publish a correctly named `PoppysNotes-<version>-arm64-release.apk` asset with GitHub's digest. This sideloaded updater is Android-only; desktop notes still work offline. It is not Play Store in-app updating or a silent-install mechanism.

v1.2.2 was pushed to main at `c3ce3f56bae5936eed954c3aabe75127d0e529ed` and [published as a GitHub preview](https://github.com/tlorne96/PoppysNotes/releases/tag/v1.2.2) on 7 December 2026, after clean analysis and all 351 automated tests passed. Its ARM64 release APK was inspected for the original package/signing certificate, versionCode 2006, compiled updater/plugins, release AOT and narrow provider permissions. v1.2.3 adds the pen-history repair described above, with split versionCode 2007. Compatible published APKs are available from the [GitHub releases page](https://github.com/tlorne96/PoppysNotes/releases); on v1.2.2 or newer, use Check for updates to find newer published builds. UI previews use a fake future release; the real Android download/permission/installer flow has not been tested on a physical tablet. If Android kills the app before the installer reads the APK, reopen the app and explicitly retry; temporary read tickets are process-owned rather than silently restoring installation.

## Offline data and backups

Documents are stored under the platform application-support directory in a `PoppysNotes` folder. Images are embedded rather than referenced from temporary camera or gallery files. Newly imported images are resized to a maximum long edge of 1,800 pixels before storage. Metadata and content are written to durable JSON files, with ordered snapshot saves and a recoverable previous version. The UI reports save failures and retains unsaved edits in memory.

Existing `notebook_pro.workspace.v3` preference data is migrated into the new notebook structure. The original preferences are not deleted. Available old photo files are embedded during migration; if a referenced image has already disappeared, a warning is shown. If all existing document candidates are corrupt, the app reports an opening error instead of silently resetting the workspace.

**Export all notebooks** writes a portable `.poppys` JSON backup containing typed notes, pen strokes and images. **Import backup** validates the file and adds fresh copies of its notebooks without replacing current notes. Keep backups outside the application folder: clearing app data, uninstalling the app or losing the device can still remove local notes. Backups are not encrypted. The UI currently caps individual image selection at 20 MB and documents/backups at 64 MB of encoded JSON. Larger collections need a future chunked-storage format.

## Development

The source remains an ordinary Flutter project. No Manus-managed hosting or app services are configured. Use a compatible stable Flutter SDK with Dart 3.13.1 or later, as required by `pubspec.yaml`.

```sh
flutter pub get
flutter analyze
flutter test
flutter run -d windows
flutter build apk --release --target-platform android-arm64 --split-per-abi
```

Android builds require a working Android SDK/JDK and the SDK versions requested in `android/app/build.gradle.kts`. The existing application ID `com.example.notebook_pro` is preserved so its data identity does not change. The existing release configuration uses the debug signing key; do not distribute it as a production-signed release without configuring your own signing key.

Back up existing notes before installing over an older build. An APK signed by another key cannot update that installation in place; do not uninstall an existing copy until its notes are exported. Physical-tablet checks should cover writing while resting a palm, pressure changes, the S Pen button, pinch/rotation, camera/gallery import, backup export/import, and reopening notes after closing the app.

### Android builds on Windows

Use `powershell -NoProfile -ExecutionPolicy Bypass -File tool/build_android.ps1 -Flutter C:/path/to/flutter/bin/flutter.bat`. The execution-policy flag applies to that process only; alternatively use an already permitted PowerShell session. The script completes dependency/plugin generation, disables unrelated desktop tooling only in its own process, builds an optimized ARM64 release-mode APK by default, and checks the compiled plugin registrant, required native plugins, updater validator/provider/final-read classes and ARM64/JNI libraries. Use `-Mode debug` only for development/debugging, not tablet handwriting performance testing. It does not change global Flutter settings or Windows Developer Mode. Java/resource shrinking is disabled explicitly by `isMinifyEnabled = false` and `isShrinkResources = false` in the Android release configuration, preserving verifiable native plugin class names. Current Flutter ignores the deprecated `--no-shrink` flag; relying on that flag alone is insufficient. Flutter release-mode Dart AOT optimization is independent and remains active.

Do not use `--no-pub` to bypass an unsuccessful `flutter pub get`: dependencies may resolve while Android plugin registration is still missing. Gradle now refuses to build if core plugin registration is absent or incomplete. `tool/verify_android_apk.ps1 -ApkPath path/to/app.apk` also checks the compiled output rather than trusting build success alone.

To run the native pen regressions after successful plugin preparation, use the Android directory: `gradlew.bat :app:testReleaseUnitTest -Ptarget-platform=android-arm64 -Pandroid.onlyEnableUnitTestForTheTestedBuildType=false --tests "com.example.notebook_pro.Stylus*" --console=plain`. The command-only property creates the release JVM test component disabled by default in AGP 9. JUnit, Robolectric and Mockito are test-only dependencies; the shipping app has no new runtime dependency. Robolectric resolves its Android test runtime separately from Gradle; Gradle `--offline` alone does not make the test JVM offline. Optional JVM properties `robolectric.offline` and `robolectric.dependency.dir` are forwarded only to tests when pre-cached runtime jars are available.

The original v1.1.0 APK had this packaging defect and could report `SharedPreferencesApi.getAll` channel-error before reading any notebook files. Install **v1.1.1 or newer over the existing app**, without uninstalling or clearing data. The v1.1.1 patch retains the same app ID and signing certificate and increments the ARM64 version code from 2002 to 2003. Storage and migration formats are unchanged. Tim confirmed the corrected build works before the v1.2.0 canvas work began.

The main UI is in `lib/main.dart`; mixed-content page interactions and rendering are in `lib/widgets/note_canvas.dart`; incremental ink geometry is in `lib/widgets/ink_render_cache.dart`; offline image transforms/crop UI are in `lib/widgets/note_image_editor.dart`; camera mathematics and precise erasing are in `lib/models/canvas_transform.dart` and `lib/models/ink_geometry.dart`; validated document models and edit history are in `lib/models/notebook.dart`; storage, migration and backups are in `lib/services/workspace_store.dart`. Optional update selection/download logic is in `lib/services/app_update_service.dart`, its dialog in `lib/widgets/app_update_dialog.dart`, and Android validation/installer integration in the existing app package's Kotlin host files. Tests cover these modules and the main notebook workflow.

## Scope

This is a practical offline, OneNote-style starting point, not a full OneNote clone or Microsoft file-format implementation. It does not yet provide OneNote `.one` import, PDF annotation/export, rich-text spans, OCR, handwriting recognition, collaboration, cloud sync, encryption or advanced hardware-specific palm rejection. The expansive canvas is finite under the documented coordinate/storage safety limits. Handwriting is a separate ink layer above text and images. Web support is not claimed; this version uses native filesystem APIs.

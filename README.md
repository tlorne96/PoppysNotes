# Poppy’s Notes

A local-first Flutter notebook inspired by OneNote’s notebook → section → page workflow. Typed text, photos and handwritten ink share a page. The app does not need an account, network connection or hosted backend.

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

Use `powershell -NoProfile -ExecutionPolicy Bypass -File tool/build_android.ps1 -Flutter C:/path/to/flutter/bin/flutter.bat`. The execution-policy flag applies to that process only; alternatively use an already permitted PowerShell session. The script completes dependency/plugin generation, disables unrelated desktop tooling only in its own process, builds an optimized ARM64 release-mode APK by default, and checks the compiled plugin registrant, required native plugin classes and ARM64/JNI libraries. Use `-Mode debug` only for development/debugging, not tablet handwriting performance testing. It does not change global Flutter settings or Windows Developer Mode. Java/resource shrinking is disabled explicitly by `isMinifyEnabled = false` and `isShrinkResources = false` in the Android release configuration, preserving verifiable native plugin class names. Current Flutter ignores the deprecated `--no-shrink` flag; relying on that flag alone is insufficient. Flutter release-mode Dart AOT optimization is independent and remains active.

Do not use `--no-pub` to bypass an unsuccessful `flutter pub get`: dependencies may resolve while Android plugin registration is still missing. Gradle now refuses to build if core plugin registration is absent or incomplete. `tool/verify_android_apk.ps1 -ApkPath path/to/app.apk` also checks the compiled output rather than trusting build success alone.

The original v1.1.0 APK had this packaging defect and could report `SharedPreferencesApi.getAll` channel-error before reading any notebook files. Install **v1.1.1 or newer over the existing app**, without uninstalling or clearing data. The v1.1.1 patch retains the same app ID and signing certificate and increments the ARM64 version code from 2002 to 2003. Storage and migration formats are unchanged. Tim confirmed the corrected build works before the v1.2.0 canvas work began.

The main UI is in `lib/main.dart`; mixed-content page interactions and rendering are in `lib/widgets/note_canvas.dart`; incremental ink geometry is in `lib/widgets/ink_render_cache.dart`; offline image transforms/crop UI are in `lib/widgets/note_image_editor.dart`; camera mathematics and precise erasing are in `lib/models/canvas_transform.dart` and `lib/models/ink_geometry.dart`; validated document models and edit history are in `lib/models/notebook.dart`; storage, migration and backups are in `lib/services/workspace_store.dart`. Tests cover these modules and the main notebook workflow.

## Scope

This is a practical offline, OneNote-style starting point, not a full OneNote clone or Microsoft file-format implementation. It does not yet provide OneNote `.one` import, PDF annotation/export, rich-text spans, OCR, handwriting recognition, collaboration, cloud sync, encryption or advanced hardware-specific palm rejection. The expansive canvas is finite under the documented coordinate/storage safety limits. Handwriting is a separate ink layer above text and images. Web support is not claimed; this version uses native filesystem APIs.

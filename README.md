# Poppy’s Notes

A local-first Flutter notebook inspired by OneNote’s notebook → section → page workflow. Typed text, photos and handwritten ink share a page. The app does not need an account, network connection or hosted backend.

The primary target is a **Samsung Galaxy Tab Active5 with S Pen**. The interface supports portrait and landscape: narrow layouts use a navigation drawer and wider layouts show the notebook panel beside the page. Development previews use representative logical sizes, not a claim of testing on the tablet itself.

## Using the notebook

Choose a notebook and section from the navigation panel, then open or add a page. On phones the panel is in the navigation drawer. Search looks across page titles and typed text in every notebook.

The app starts in **Draw** so the pen is ready to write. Ballpoint ink responds to reported pressure; marker and highlighter use a consistent width. Fingers pan rather than drawing ink, and two fingers pinch to zoom. A touch-navigation gesture that overlaps pen input is suppressed until that touch gesture ends, preventing it from moving the page immediately after the pen lifts. This is not a replacement for hardware palm rejection.

When Android reports a primary/secondary stylus barrel button or an inverted stylus, pen-down temporarily erases for that stroke; the following normal pen stroke writes again. Button events depend on the tablet and system software and have not been verified on a physical Tab Active5. This does not configure Samsung Air Command or S Pen remote actions.

The **Text** tool lets you tap an empty part of the page or add a text box from the toolbar. Font size and bold settings apply to new boxes. **Erase** removes a whole stroke, or cuts it into fragments when Partial eraser is enabled. **Move** exposes text-box drag handles and lets you move, resize and remove images. The page background can be plain, ruled or a grid. A primary-button mouse can draw and erase too.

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
flutter build apk --debug --target-platform android-arm64 --split-per-abi
```

Android builds require a working Android SDK/JDK and the SDK versions requested in `android/app/build.gradle.kts`. The existing application ID `com.example.notebook_pro` is preserved so its data identity does not change. The existing release configuration uses the debug signing key; do not distribute it as a production-signed release without configuring your own signing key.

Back up existing notes before installing over an older build. An APK signed by another key cannot update that installation in place; do not uninstall an existing copy until its notes are exported. Physical-tablet checks should cover writing while resting a palm, pressure changes, the S Pen button, pinch/rotation, camera/gallery import, backup export/import, and reopening notes after closing the app.

### Android builds on Windows

Use `powershell -NoProfile -ExecutionPolicy Bypass -File tool/build_android.ps1 -Flutter C:/path/to/flutter/bin/flutter.bat`. The execution-policy flag applies to that process only; alternatively use an already permitted PowerShell session. The script completes dependency/plugin generation, disables unrelated desktop tooling only in its own process, builds the ARM64 debug APK, and checks the compiled plugin registrant, required native plugin classes and ARM64/JNI libraries. It does not change global Flutter settings or Windows Developer Mode.

Do not use `--no-pub` to bypass an unsuccessful `flutter pub get`: dependencies may resolve while Android plugin registration is still missing. Gradle now refuses to build if core plugin registration is absent or incomplete. `tool/verify_android_apk.ps1 -ApkPath path/to/app.apk` also checks the compiled output rather than trusting build success alone.

The original v1.1.0 APK had this packaging defect and could report `SharedPreferencesApi.getAll` channel-error before reading any notebook files. Install **v1.1.1 or newer over the existing app**, without uninstalling or clearing data. The v1.1.1 patch retains the same app ID and signing certificate and increments the ARM64 version code from 2002 to 2003. Storage and migration formats are unchanged. Device confirmation of the corrected startup is still required.

The main UI is in `lib/main.dart`; mixed-content page interactions and rendering are in `lib/widgets/note_canvas.dart`; validated document models and edit history are in `lib/models/notebook.dart`; storage, migration and backups are in `lib/services/workspace_store.dart`. Tests cover these modules and the main notebook workflow.

## Scope

This is a practical offline, OneNote-style starting point, not a full OneNote clone or Microsoft file-format implementation. It does not yet provide OneNote `.one` import, PDF annotation/export, rich-text spans, OCR, handwriting recognition, collaboration, cloud sync, encryption or advanced hardware-specific palm rejection. Page coordinates are fixed at 1,600 × 2,200 units rather than an infinite canvas. Handwriting is a separate ink layer above text and images. Web support is not claimed; this version uses native filesystem APIs.

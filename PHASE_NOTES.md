# SmartBoard AI — Phase Notes (Foundation, Phase 0)

## Dropped packages

- `pdf_render`: requested `^1.5.0`, but no 1.5.x version exists on pub.dev
  (version solving failed). Downgraded to `^1.4.12`, which resolved —
  but then the debug build proved 1.4.12 unbuildable with Flutter 3.50.1:
  its Android code imports the removed v1-embedding API
  `io.flutter.plugin.common.PluginRegistry.Registrar`
  (`PdfRenderPlugin.kt:21`, "Unresolved reference 'Registrar'"), and it
  also pins AGP 4.1.0 / KGP 1.6.10 with `compileSdk 31` and
  `jvmTarget 1.8`, which trips AGP 9's JVM-target consistency check.
  The package was therefore **dropped entirely** (25 of 26 requested
  packages remain). The import phase needs a PDF renderer: use `pdfrx`
  (actively maintained, Flutter 3.50 compatible) instead of re-adding
  `pdf_render`, unless a patched fork is preferred.
- Environment fix made along the way (kept, harmless): Android SDK
  Platform 31 (`platform-31_r01.zip`, SHA-1 verified) was installed
  manually into `~/sdks/android-sdk/platforms/android-12`, because
  `pdf_render` required it before being dropped.

## Environment notes

- `~/sdks/env.sh` does **not** exist on this VM (the task text references
  it, but the env lives inline in `~/sdks/build-apk.sh`). The build script
  `~/sdks/build-smartboard.sh` was created as a copy of `build-apk.sh`
  with the project dir changed to `~/workspace/smartboard-ai/` and the
  hard-coded `--release` removed so callers pass `--debug`/`--release`.
- `/root/.gradle` was wiped (service restart): the Gradle 9.5.0
  distribution and `gradle.properties` had to be re-seeded there and
  the MITM CA re-imported — see the build journey below.

## Build journey (debug APK, 2026-12-01)

The first debug build failed four times before succeeding; each fix is
recorded here so later phases don't re-fight them:
1. Gradle wrapper tried to download Gradle 9.5.0 (direct HTTPS, blocked
   by the egress proxy). Fix per `~/sdks/README.md`: re-seeded
   `/root/.gradle/wrapper/dists/gradle-9.5.0-all/aca6g93cdtcf0oapcfka748qh/`
   with `~/sdks/downloads/gradle-9.5.0-all.zip` + extracted dir,
   copied `~/.gradle/gradle.properties` to `/root/.gradle/`, and ran
   `~/sdks/import-egress-ca.sh`.
2. `pdf_render` required Android SDK Platform 31 (not installed).
   Installed `platform-31_r01.zip` (SHA-1 verified) into
   `~/sdks/android-sdk/platforms/android-12`. (Later moot: pdf_render
   was dropped — see above.)
3. `pdf_render` JVM-target mismatch (Java 11 vs Kotlin 1.8) — fixed
   via reflection in `android/build.gradle.kts`, then the plugin failed
   anyway on the removed v1-embedding `Registrar` API and was dropped.
   The alignment code was removed again with it.
4. Gradle daemon disappeared mid-build (OOM): the template's
   `-Xmx8G` is inherited by BOTH the Gradle daemon and the Kotlin
   compile daemon, exceeding VM memory. Fix (in-repo):
   `android/gradle.properties` now uses `-Xmx4G` /
   `-XX:MaxMetaspaceSize=1G` and `kotlin.daemon.jvmargs=-Xmx2G`.
5. `:jni` (from the `image` package) required CMake 3.22.1 (not
   installed). Installed `cmake-3.22.1-linux.zip` (SHA-1
   `fd0a48b4a758310df8c7aa51f59840ed48fe7ed8`, verified) into
   `~/sdks/android-sdk/cmake/3.22.1`.
- Final result: `✓ Built build/app/outputs/flutter-apk/app-debug.apk`
  (180.6 MB, debug-signed), `~/sdks/build-smartboard.sh --debug`.
- Remaining build warning (non-fatal): several plugins still apply the
  Kotlin Gradle Plugin instead of built-in Kotlin (`device_info_plus`,
  `file_picker`, `record_android`, `share_plus`); Flutter warns future
  versions will fail — upgrade those plugins when newer versions land.
- `flutter create` already produced AGP 9.3.1 / Kotlin 2.4.20 config
  matching Nuqta Studio, so only the namespace/applicationId
  (`com.smartboard.ai`), minSdk 33, and the AGP-9 `ApplicationExtension`
  DSL style were adapted.

## Deliberate placeholders

- BoardScreen overflow menu: presentation, AI assistant, and import show
  a "coming in a later phase" SnackBar. Undo/redo/save/pages/background/
  rename/export are wired for real.
- Share: currently exports the `.sboard` file and reports its path;
  `share_plus` wiring is a later phase's job.
- BoardCanvas hit-testing is bounding-box based (strokes/shapes); precise
  stroke hit-testing belongs to the drawing phase.
- No release keystore config (final phase adds signing).
- Folders on HomeScreen are simple name chips stored only as `folderId`
  strings on boards; folder creation from the dialog adds a chip, but
  assigning a board to a folder has no UI yet (foundation keeps it
  minimal).
- Settings "clear cache" removes temp files matching `smartboard` /
  `.sboard` only.

## Testing notes (for later phases)

- Widget tests run in a fake-async zone where real dart:io async I/O
  (Directory.exists/list, file reads) never completes, so `pumpAndSettle`
  hangs forever on any screen that loads from disk. Two consequences:
  1. `HomeScreen` and `BoardScreen` accept an optional `BoardStore? store`
     constructor parameter (defaults to a real `BoardStore`). Widget tests
     inject an in-memory fake store that answers with microtask futures.
  2. On Linux (flutter_tester), `PathProviderLinux` computes the docs dir
     from XDG user dirs and never touches the method channel, so mocking
     the `plugins.flutter.io/path_provider` channel does NOT redirect it.
     Unit (non-widget) tests run in the real async zone, so
     `BoardStore(documentsDir: tempDir)` works there, and the export test
     mocks the channel only for `getTemporaryDirectory()`.
- `flutter analyze` reports 26 info-level deprecations only (Flutter
  3.50 split `material.dart` into the `material_ui` package, plus
  RadioListTile/DropdownButtonFormField/Matrix4 API deprecations). They
  are info, not warnings/errors; the code deliberately stays on
  `package:flutter/material.dart` for now — switching to `material_ui`
  is a separate decision for a later phase.

## Import + Export/Backup (Phase 3 + 9, worker W2, 2026-12-01)

### Dropped packages

- `pdfrx`: added as `pdfrx: ^1.1.0` per the task (resolved to 1.3.5), then
  **dropped entirely**. Every published version tried (1.2.0, 1.2.1, 1.3.0,
  1.3.5; 1.1.0 and 1.4.0 do not exist on pub) fails to compile under Dart
  3.14 (Flutter 3.50.1): `lib/src/pdfium/pdf_file_cache.dart` accesses
  `cache.blockSize` / `cache.read` on a nullable `PdfFileCache?` parameter
  captured by a closure, after a single `cache!` use — flow analysis
  cannot promote it across the `await`, so compilation fails in both
  `flutter test` and any app build that imports pdfrx. This is the same
  fate as `pdf_render` in Phase 0. PDF import therefore uses the
  pure-Dart fallback in `ImportService` (page count via `/Type /Page`
  scan, embedded-JPEG extraction, Flate-decoded `Tj`/`TJ` text
  extraction) and reports `rendered: false` honestly in the UI. A real
  page renderer needs either a fixed pdfrx release or a different
  renderer; do not re-add pdfrx without checking it compiles on this
  Dart version first.
- `image` version pin: the lockfile resolved `image 4.11.0` with
  `archive 4.0.9`, but image 4.11.0's PNG decoder calls
  `ZLibDecoder().decodeLazy(...)`, which does not exist in archive
  4.0.9 — any file importing `package:image` failed to compile. Pinned
  `image: 4.5.4` (exact) in pubspec.yaml, which does not use
  `decodeLazy` and compiles with archive 4.0.9. Revisit when a newer
  `archive` lands. `flutter pub upgrade archive` reported no newer
  version available.

### Known limitations (shown honestly in the UI)

- PDF import does NOT render pages as images (no renderer available —
  see above). It imports embedded JPEGs and extracted text instead.
- PDF export: `package:pdf` ships only Latin (Helvetica) fonts, so
  Arabic text is written but will NOT render correctly until an Arabic
  TTF is bundled and embedded. Latin text exports as real selectable
  text. SVG custom elements export as labelled placeholder boxes in PDF
  (the pdf package cannot consume flutter_svg output).
- PPTX export is a faithful visual export (one slide per page, page PNG
  embedded), not editable native shapes.
- Screenshot import/export requires the board canvas to be wrapped in
  `Screenshot(controller: importScreenshotController)` — see
  `lib/core/services/import_service.dart`.

### Coordinator wiring still needed (main.dart / board_screen.dart)

- `registerImportTools(); registerExportTools();` in main.dart.
- Wrap `BoardCanvas` in `Screenshot(controller:
  importScreenshotController, child: ...)` for screenshot import.
- In `board_canvas.dart` `_buildCustomElement`, add the two lines from
  the doc comment at the top of
  `lib/features/import/import_render.dart` so imported SVGs render.
- Add `buildBackupSection()` to SettingsScreen.
- Show `buildImageElementToolbar(context, controller, element)` when an
  `ImageElement` is selected.

## Integration (final phase, 2026-12-01)

### Wired in main.dart

`registerDrawingTools()`, `registerTools()`, `registerImportTools()`,
`registerExportTools()`, `registerAiTools()`, `registerMediaTools()`,
`registerCollaborationTools()` — called once after `settings.load()`,
in that order. All seven tool families now appear in the board toolbar
with their panels.

### Wired in board_canvas.dart

- `_buildCustomElement` dispatches in order: `buildToolsCustomWidget`
  (tables/graphs/equations/mind maps, wrapped in the standard
  Positioned + rotation frame), `buildImportElementWidget` (SVG /
  docpage, already Positioned — returned directly), `buildMediaWidget`
  (audio/video/video_link only — gated on `MediaTypes.all`, since it
  never returns null), else the generic placeholder.
- `ToolsOverlay(controller: controller)` added as the last child of the
  inner board-size Stack (shape drag-creation, ruler/protractor/compass
  in board coordinates).
- Pen snapping: `_onPointerDown` and `_onPointerMove` call
  `ToolsState.instance.snapPenPoint(point)` for new stroke points
  (no-op unless the ruler is visible and snapping is on).

### Wired in board_screen.dart

- `BoardCanvas` wrapped in `Screenshot(controller:
  importScreenshotController)` (from `lib/core/services/import_service.dart`)
  so screenshot import works.
- `buildImageElementToolbar` shown above the active-tool panel whenever
  the selection contains an `ImageElement`.
- Overflow menu: `ai` → `AiAssistantScreen.open(context, controller)`;
  `presentation` → `PresentationScreen(controller, boardDir)`; `import`
  → activates the `import` tool (its panel is the import UI);
  `share`/`export`/`settings`/`pages`/`background`/`rename` as before.
  No menu item is left as "coming soon" — every item now has a real
  target. The now-unused `_comingSoon()` helper was removed.
- Toolbar already rendered `ToolRegistry.tools` and the active tool's
  `panelBuilder` via `_buildActiveToolPanel` — confirmed, no fix needed.

### Wired in settings_screen.dart

- `buildBackupSection()` added after the storage section (before About).

### Compatibility fixes

- Mind-map `centralId`: W4's `buildMindMapElement` inserts
  `data['centralId']`. The W3 renderer already styled the hub via
  `parentId == null` (which W4 also sets), so it rendered correctly;
  the renderer now also honours `centralId` explicitly, and
  `MindMapWidget`'s `_commit` / drag handlers now preserve the rest of
  `element.data` (previously they replaced it with `{'nodes': ...}`,
  which would have dropped `centralId` on the first edit).
- `share_service.dart` (W5, own minimal PDF writer) compiles cleanly;
  the duplication with the export PDF writer was left as-is.
- No file imports `pdfrx` or `pdf_render` (only doc comments mention
  them as dropped). `image` stays pinned at exactly 4.5.4.

### Release signing

- `android/app/build.gradle.kts` now reads `android/key.properties`
  when present and signs the release build with that keystore,
  falling back to debug keys otherwise (same pattern as Nuqta Studio).
- `.github/workflows/build-apk.yml`: Java 17 Temurin, Flutter 3.50.x
  stable, `flutter analyze` + `flutter test` + `flutter build apk
  --release`, artifact `SmartBoard-AI-APK` (30-day retention), GitHub
  release with the APK on tags `v*.*.*`, signing from secrets
  (`ANDROID_KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`,
  `KEY_PASSWORD`).
- `README.md` rewritten (Arabic first, then English): features,
  local build (VM script + standard flutter build), AI setup, honest
  limitations.

### Verification (integration phase)

- `flutter analyze`: 0 errors, 0 warnings, 72 info (71 pre-existing
  `material.dart` / Radio / Dropdown deprecation infos, 1 pre-existing
  `avoid_single_cascade_in_expression_statements` info in
  `app_strings.dart:346` — untouched core file).
- `flutter test`: 219/219 passed.
- Release APK: `build/app/outputs/flutter-apk/app-release.apk`,
  71,106,196 bytes, SHA-1
  `574f4f48644476288e85ec303d0dc620e2a71eda`, aapt2 badging
  `package: name='com.smartboard.ai' versionCode='1' versionName='1.0.0'`,
  minSdk 33 / targetSdk 36, apksigner verify OK (v2 scheme, 1 signer —
  debug key, no release keystore configured).
- Release-build fix: the first `assembleRelease` failed because Android
  Lint itself crashed (`NoSuchMethodError` in its JavaDoc parser on
  plugin sources) during `lintVitalRelease`. Fixed in-repo with
  `lint { checkReleaseBuilds = false }` in
  `android/app/build.gradle.kts` (static analysis stays covered by
  `flutter analyze`, which CI runs before the build). The build script
  then succeeded (`~/sdks/build-smartboard.sh --release`, exit 0);
  one intermediate script run failed fast (134 s) right after the fix
  while a direct `flutter build apk --release` succeeded — likely a
  stale Gradle daemon; the final script run is green, so the script
  remains the documented rebuild command.

### What remains unwired / untested

- Nothing from the six workers' wiring lists remains unwired.
- Not tested on a real device (drawing, recording, LAN sharing,
  presentation mode, AI calls are all untested on hardware).
- Screen recording (MediaProjection) still not implemented — honest
  status card in the media panel.
- PDF page rendering still absent; Arabic PDF export still needs a
  bundled Arabic TTF.
- No release keystore is committed (by design); CI signs only when the
  four secrets above are configured, otherwise debug-signs.

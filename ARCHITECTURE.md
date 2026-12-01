# SmartBoard AI — Architecture (Foundation)

SmartBoard AI is a Flutter Android smart-whiteboard app (package
`com.smartboard.ai`, minSdk 33, target/compileSdk 36, Flutter 3.50.1).
This document describes the foundation built in Phase 0 and the rules
later phase workers must follow.

## Layout

```
lib/
  main.dart                          Entry point, providers, routes
  core/
    models/board_models.dart         Data model (single source of truth)
    services/board_store.dart        On-disk persistence
    services/history_service.dart    Undo/redo snapshots
    services/settings_service.dart   Prefs + secure AI config
    localization/app_strings.dart    ar/en/fr strings + register()
    theme/app_theme.dart             Material 3 light/dark themes
    tools/tool_registry.dart         Toolbar tool registry
  features/
    board/board_controller.dart      Open-board state + editing ops
    board/board_canvas.dart          Background + element rendering, pan/zoom
    board/board_screen.dart          Editor screen (AppBar, toolbar, pages)
    home/home_screen.dart            Board list, search, folders
    settings/settings_screen.dart    Settings incl. AI config + test
```

## Data model (`core/models/board_models.dart`)

- `BoardDocument` — id, title, `folderId?`, `pages`, `currentPageIndex`,
  `createdAt`, `updatedAt`, `thumbnailPath?`. `toJson`/`fromJson`,
  `toJsonString` (pretty). File format version `kBoardFormatVersion = 1`.
- `BoardPage` — id, title, `BackgroundType`, `elements`, `updatedAt`,
  `versions` (manual `PageVersion` snapshots of page JSON).
- `BoardElement` (abstract) — id, type, x, y, width, height, rotation,
  zIndex, locked, `toJson()`, `BoardElement.fromJson(Map)` (dispatches on
  `type`; unknown types become `CustomElement`), `copyWith(...)`.
- `StrokeElement` ('stroke') — `points` (board coords), `pressures?`,
  `PenType`, color (ARGB int in JSON), `strokeWidth`, `opacity`, `isEmpty`.
- `ShapeElement` ('shape') — `shapeKind` (line/arrow/doubleArrow/rect/
  square/circle/ellipse/triangle/polygon/curve/arc), `fillColor`,
  `strokeColor`, `strokeWidth`, `sides`, `filled`.
- `TextElement` ('text') — `text`, `fontSize`, `color`, `bold`, `italic`,
  `underline`, `align`, `fontFamily`.
- `ImageElement` ('image') — `imagePath` (relative to the board dir),
  `originalName?`.
- `CustomElement` (type = custom kind, e.g. 'table', 'graph', 'mindmap',
  'media', 'equation') — `data: Map<String, dynamic>`.
- `PenType`: pen, ink, pencil, calligraphy, highlighter, neon, smart.
- `BackgroundType`: white, black, grid, lines, dots, engineering.

**Rule: never change the JSON shape of these classes without bumping
`kBoardFormatVersion` and keeping `fromJson` backward-compatible.**
Unknown element types must keep loading as `CustomElement`.

## Persistence (`core/services/board_store.dart`)

- App documents dir → `boards/<id>.json` (pretty UTF-8 JSON), images under
  `boards/<id>/assets/`.
- `listBoards()`, `loadBoard(id)`, `saveBoard(doc)` (atomic temp+rename),
  `deleteBoard(id)`, `duplicateBoard(id)`, `createBoard(title, {template})`,
  `exportBoardFile(id)` → `.sboard` File, `importBoardFile(File)`,
  `saveBoardDebounced(doc)` (300 ms), `flush(boardId)`.
- `BoardTemplate`: blank, grid, lines, dots.
- For tests, pass a temp dir: `BoardStore(documentsDir: dir)`.

## Undo/redo (`core/services/history_service.dart`)

Pure Dart. Per-page stacks of page-JSON snapshots (deep-copied, max 100):
`push(pageJson)`, `undo(currentPageJson) → Map?`,
`redo(currentPageJson) → Map?`, `canUndo`/`canRedo`, `clear()`.

## Settings (`core/services/settings_service.dart`)

`ChangeNotifier`. SharedPreferences: `themeMode`, `locale` (ar/en/fr),
`defaultPen`, `defaultColor`, `defaultWidth`, `savedPalettes`
(`List<List<int>>`), `toolbarPosition`. flutter_secure_storage ONLY for
AI config: `aiApiKey`, `aiProvider` (openai/gemini/custom), `aiBaseUrl`,
`aiModel`. `load()` at startup; `get/set` per field; `aiConfigured`.
**Never log or hardcode API keys.**

## Strings (`core/localization/app_strings.dart`)

Static maps for ar/en/fr, Arabic first. `t(key, locale, {fallback})`
falls back to Arabic, then `fallback`, then the key. Feature phases add
strings with `AppStrings.register({locale: {key: value}})`.

## Tools (`core/tools/tool_registry.dart`)

`ToolDefinition { id, icon, labelKey, feature, panelBuilder }`.
`ToolRegistry.tools` (unmodifiable list), `register()`, `registerAll()`,
`byId()`, `byFeature()`. Built-ins: `select`, `pen`, `eraser` (feature
`core`). **Phase workers: create `lib/features/<name>/register.dart`
with a `register<Name>Tools()` function that calls
`ToolRegistry.register(...)` and `AppStrings.register(...)`; call it
from `main.dart` (or from the feature's screen). Never edit
`tool_registry.dart` to add a tool.**

## BoardController (`features/board/board_controller.dart`)

`ChangeNotifier`. Holds `currentBoard`, `currentPage`, `elements`,
`selectedIds`, `activeToolId`, `currentPen/Color/Width/Opacity`, `scale`,
`panOffset`. Methods: `openBoard(doc)`, `newBoardDocument(title,
{template})`, `closeBoard()`, `newPage()`, `goToPage(i)`,
`deletePage(i)`, `renamePage(i, title)`, `setBackground(type)`,
`addPageVersion(label)`, `addElement(el)`, `removeElements(ids)`,
`updateElement(el)`, `updateElementWithHistory(el)`, `select(ids)`,
`clearSelection()`, `selectAll()`, `copySelection()`, `paste()`,
`deleteSelection()`, `toggleLock(ids)`, `group(ids) → String?`,
`ungroup(groupId)`, `undo()`, `redo()`, `setTool(id)`, `setPen(...)`,
`setViewport({scale, panOffset})`, `save()`, `saveDebounced()`.
Works with no board open (mutating methods no-op). Groups are
`CustomElement`s of type `'group'` whose `data` holds `memberIds` and
`members` (full element JSON).

## Canvas (`features/board/board_canvas.dart`)

`BoardCanvas(controller, {boardDir, onElementTap})`. Fixed logical board
surface `kBoardSize = 2400 x 1600`. `InteractiveViewer` (min 0.2x, max
5x) bound to the controller's scale/pan. Background patterns via
`CustomPainter`; strokes/shapes via one `_ElementsPainter` inside a
`RepaintBoundary`; text/image/custom as positioned widgets; selection
outlines for painted elements. Tap = bounding-box hit test (topmost
wins); tap on empty canvas clears selection.

## How to extend (phase workers)

1. Create your own `lib/features/<name>/` directory. Never edit files
   under `lib/core/` except to fix a bug — and if you must, say so in
   your report.
2. New element kinds: use `CustomElement` with a distinct `type` string
   and put all feature state in `data`. If a kind needs a dedicated
   class, add it in your feature dir and convert to/from `CustomElement`
   at the boundary — do not change `BoardElement.fromJson` dispatch.
3. New tools: register via `ToolRegistry.register` in your feature's
   `register.dart`; new strings via `AppStrings.register`.
4. New screens: add routes in `main.dart` (`onGenerateRoute`).
5. New dependencies: add to `pubspec.yaml`, run `flutter pub get`,
   record any dropped package in `PHASE_NOTES.md`.
6. Keep `flutter analyze` clean and `flutter test` green before
   reporting. Debug APK: `~/sdks/build-smartboard.sh --debug`
   (release signing is a final-phase concern).

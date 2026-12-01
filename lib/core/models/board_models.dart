/// Shared data model for SmartBoard AI.
///
/// Plain Dart classes with hand-written toJson/fromJson (no codegen).
/// Later phase workers MUST NOT change the JSON shape of these classes
/// without bumping the board file format — see ARCHITECTURE.md.
library;

import 'dart:convert';
import 'dart:ui' show Color, Offset;

/// Board file format version written into every .sboard / boards/*.json file.
const int kBoardFormatVersion = 1;

enum PenType { pen, ink, pencil, calligraphy, highlighter, neon, smart }

enum BackgroundType { white, black, grid, lines, dots, engineering }

PenType penTypeFromString(String? value) =>
    PenType.values.firstWhere(
      (e) => e.name == value,
      orElse: () => PenType.pen,
    );

BackgroundType backgroundTypeFromString(String? value) =>
    BackgroundType.values.firstWhere(
      (e) => e.name == value,
      orElse: () => BackgroundType.white,
    );

Map<String, dynamic> _offsetToJson(Offset o) => {'x': o.dx, 'y': o.dy};

Offset _offsetFromJson(Map<String, dynamic> json) => Offset(
      (json['x'] as num?)?.toDouble() ?? 0.0,
      (json['y'] as num?)?.toDouble() ?? 0.0,
    );

/// Base class for everything that can live on a board page.
abstract class BoardElement {
  BoardElement({
    required this.id,
    required this.type,
    this.x = 0,
    this.y = 0,
    this.width = 0,
    this.height = 0,
    this.rotation = 0,
    this.zIndex = 0,
    this.locked = false,
  });

  /// Stable id (uuid v4).
  final String id;

  /// Element kind: 'stroke', 'shape', 'text', 'image', or a custom kind
  /// string (e.g. 'table', 'graph', 'mindmap', 'media', 'equation').
  final String type;

  /// Top-left position in board coordinates.
  final double x;
  final double y;

  /// Bounding-box size in board coordinates.
  final double width;
  final double height;

  /// Rotation in radians.
  final double rotation;

  final int zIndex;
  final bool locked;

  Map<String, dynamic> toJson();

  /// Dispatches on the `type` field. Unknown types fall back to
  /// [CustomElement] so forward-compatible files still load.
  factory BoardElement.fromJson(Map<String, dynamic> json) {
    final type = json['type'] as String? ?? 'custom';
    switch (type) {
      case 'stroke':
        return StrokeElement.fromJson(json);
      case 'shape':
        return ShapeElement.fromJson(json);
      case 'text':
        return TextElement.fromJson(json);
      case 'image':
        return ImageElement.fromJson(json);
      default:
        return CustomElement.fromJson(json);
    }
  }

  /// Copies the element, overriding the given base fields. Subclasses
  /// add their own optional named parameters.
  BoardElement copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    int? zIndex,
    bool? locked,
  });

  Map<String, dynamic> _baseJson() => {
        'id': id,
        'type': type,
        'x': x,
        'y': y,
        'width': width,
        'height': height,
        'rotation': rotation,
        'zIndex': zIndex,
        'locked': locked,
      };

  static void _readBase(Map<String, dynamic> json, _BaseFields out) {
    out.x = (json['x'] as num?)?.toDouble() ?? 0.0;
    out.y = (json['y'] as num?)?.toDouble() ?? 0.0;
    out.width = (json['width'] as num?)?.toDouble() ?? 0.0;
    out.height = (json['height'] as num?)?.toDouble() ?? 0.0;
    out.rotation = (json['rotation'] as num?)?.toDouble() ?? 0.0;
    out.zIndex = (json['zIndex'] as num?)?.toInt() ?? 0;
    out.locked = json['locked'] as bool? ?? false;
  }
}

class _BaseFields {
  double x = 0, y = 0, width = 0, height = 0, rotation = 0;
  int zIndex = 0;
  bool locked = false;
}

/// A freehand stroke drawn with a pen.
class StrokeElement extends BoardElement {
  StrokeElement({
    required super.id,
    super.x,
    super.y,
    super.width,
    super.height,
    super.rotation,
    super.zIndex,
    super.locked,
    required this.points,
    this.pressures,
    this.pen = PenType.pen,
    this.color = const Color(0xFF000000),
    this.strokeWidth = 3,
    this.opacity = 1,
  }) : super(type: 'stroke');

  final List<Offset> points;

  /// Optional per-point pressure (0..1), same length as [points].
  final List<double>? pressures;
  final PenType pen;

  /// Stored as a 32-bit ARGB int in JSON.
  final Color color;
  final double strokeWidth;
  final double opacity;

  bool get isEmpty => points.isEmpty;

  @override
  Map<String, dynamic> toJson() => {
        ..._baseJson(),
        'points': points.map(_offsetToJson).toList(),
        if (pressures != null) 'pressures': pressures,
        'pen': pen.name,
        'color': color.toARGB32(),
        'strokeWidth': strokeWidth,
        'opacity': opacity,
      };

  factory StrokeElement.fromJson(Map<String, dynamic> json) {
    final base = _BaseFields();
    BoardElement._readBase(json, base);
    final rawPoints = (json['points'] as List?) ?? const [];
    return StrokeElement(
      id: json['id'] as String? ?? '',
      x: base.x,
      y: base.y,
      width: base.width,
      height: base.height,
      rotation: base.rotation,
      zIndex: base.zIndex,
      locked: base.locked,
      points: rawPoints
          .whereType<Map>()
          .map((p) => _offsetFromJson(Map<String, dynamic>.from(p)))
          .toList(),
      pressures: (json['pressures'] as List?)
          ?.map((v) => (v as num).toDouble())
          .toList(),
      pen: penTypeFromString(json['pen'] as String?),
      color: Color((json['color'] as num?)?.toInt() ?? 0xFF000000),
      strokeWidth: (json['strokeWidth'] as num?)?.toDouble() ?? 3,
      opacity: (json['opacity'] as num?)?.toDouble() ?? 1,
    );
  }

  @override
  StrokeElement copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    int? zIndex,
    bool? locked,
    List<Offset>? points,
    List<double>? pressures,
    PenType? pen,
    Color? color,
    double? strokeWidth,
    double? opacity,
  }) =>
      StrokeElement(
        id: id ?? this.id,
        x: x ?? this.x,
        y: y ?? this.y,
        width: width ?? this.width,
        height: height ?? this.height,
        rotation: rotation ?? this.rotation,
        zIndex: zIndex ?? this.zIndex,
        locked: locked ?? this.locked,
        points: points ?? this.points,
        pressures: pressures ?? this.pressures,
        pen: pen ?? this.pen,
        color: color ?? this.color,
        strokeWidth: strokeWidth ?? this.strokeWidth,
        opacity: opacity ?? this.opacity,
      );
}

/// A vector shape (line, arrow, rect, circle, polygon, ...).
class ShapeElement extends BoardElement {
  ShapeElement({
    required super.id,
    super.x,
    super.y,
    super.width,
    super.height,
    super.rotation,
    super.zIndex,
    super.locked,
    required this.shapeKind,
    this.fillColor = 0x00000000,
    this.strokeColor = 0xFF000000,
    this.strokeWidth = 2,
    this.sides = 5,
    this.filled = false,
  }) : super(type: 'shape');

  /// 'line','arrow','doubleArrow','rect','square','circle','ellipse',
  /// 'triangle','polygon','curve','arc'
  final String shapeKind;

  /// 32-bit ARGB ints.
  final int fillColor;
  final int strokeColor;
  final double strokeWidth;

  /// Number of sides (for 'polygon').
  final int sides;
  final bool filled;

  @override
  Map<String, dynamic> toJson() => {
        ..._baseJson(),
        'shapeKind': shapeKind,
        'fillColor': fillColor,
        'strokeColor': strokeColor,
        'strokeWidth': strokeWidth,
        'sides': sides,
        'filled': filled,
      };

  factory ShapeElement.fromJson(Map<String, dynamic> json) {
    final base = _BaseFields();
    BoardElement._readBase(json, base);
    return ShapeElement(
      id: json['id'] as String? ?? '',
      x: base.x,
      y: base.y,
      width: base.width,
      height: base.height,
      rotation: base.rotation,
      zIndex: base.zIndex,
      locked: base.locked,
      shapeKind: json['shapeKind'] as String? ?? 'rect',
      fillColor: (json['fillColor'] as num?)?.toInt() ?? 0x00000000,
      strokeColor: (json['strokeColor'] as num?)?.toInt() ?? 0xFF000000,
      strokeWidth: (json['strokeWidth'] as num?)?.toDouble() ?? 2,
      sides: (json['sides'] as num?)?.toInt() ?? 5,
      filled: json['filled'] as bool? ?? false,
    );
  }

  @override
  ShapeElement copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    int? zIndex,
    bool? locked,
    String? shapeKind,
    int? fillColor,
    int? strokeColor,
    double? strokeWidth,
    int? sides,
    bool? filled,
  }) =>
      ShapeElement(
        id: id ?? this.id,
        x: x ?? this.x,
        y: y ?? this.y,
        width: width ?? this.width,
        height: height ?? this.height,
        rotation: rotation ?? this.rotation,
        zIndex: zIndex ?? this.zIndex,
        locked: locked ?? this.locked,
        shapeKind: shapeKind ?? this.shapeKind,
        fillColor: fillColor ?? this.fillColor,
        strokeColor: strokeColor ?? this.strokeColor,
        strokeWidth: strokeWidth ?? this.strokeWidth,
        sides: sides ?? this.sides,
        filled: filled ?? this.filled,
      );
}

/// A text box on the board.
class TextElement extends BoardElement {
  TextElement({
    required super.id,
    super.x,
    super.y,
    super.width,
    super.height,
    super.rotation,
    super.zIndex,
    super.locked,
    required this.text,
    this.fontSize = 24,
    this.color = 0xFF000000,
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.align = 'left',
    this.fontFamily = '',
  }) : super(type: 'text');

  final String text;
  final double fontSize;

  /// 32-bit ARGB int.
  final int color;
  final bool bold;
  final bool italic;
  final bool underline;

  /// 'left', 'center', 'right'.
  final String align;
  final String fontFamily;

  @override
  Map<String, dynamic> toJson() => {
        ..._baseJson(),
        'text': text,
        'fontSize': fontSize,
        'color': color,
        'bold': bold,
        'italic': italic,
        'underline': underline,
        'align': align,
        'fontFamily': fontFamily,
      };

  factory TextElement.fromJson(Map<String, dynamic> json) {
    final base = _BaseFields();
    BoardElement._readBase(json, base);
    return TextElement(
      id: json['id'] as String? ?? '',
      x: base.x,
      y: base.y,
      width: base.width,
      height: base.height,
      rotation: base.rotation,
      zIndex: base.zIndex,
      locked: base.locked,
      text: json['text'] as String? ?? '',
      fontSize: (json['fontSize'] as num?)?.toDouble() ?? 24,
      color: (json['color'] as num?)?.toInt() ?? 0xFF000000,
      bold: json['bold'] as bool? ?? false,
      italic: json['italic'] as bool? ?? false,
      underline: json['underline'] as bool? ?? false,
      align: json['align'] as String? ?? 'left',
      fontFamily: json['fontFamily'] as String? ?? '',
    );
  }

  @override
  TextElement copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    int? zIndex,
    bool? locked,
    String? text,
    double? fontSize,
    int? color,
    bool? bold,
    bool? italic,
    bool? underline,
    String? align,
    String? fontFamily,
  }) =>
      TextElement(
        id: id ?? this.id,
        x: x ?? this.x,
        y: y ?? this.y,
        width: width ?? this.width,
        height: height ?? this.height,
        rotation: rotation ?? this.rotation,
        zIndex: zIndex ?? this.zIndex,
        locked: locked ?? this.locked,
        text: text ?? this.text,
        fontSize: fontSize ?? this.fontSize,
        color: color ?? this.color,
        bold: bold ?? this.bold,
        italic: italic ?? this.italic,
        underline: underline ?? this.underline,
        align: align ?? this.align,
        fontFamily: fontFamily ?? this.fontFamily,
      );
}

/// An image placed on the board.
class ImageElement extends BoardElement {
  ImageElement({
    required super.id,
    super.x,
    super.y,
    super.width,
    super.height,
    super.rotation,
    super.zIndex,
    super.locked,
    required this.imagePath,
    this.originalName,
  }) : super(type: 'image');

  /// Path relative to the board directory (`boards/<boardId>/assets/...`).
  final String imagePath;
  final String? originalName;

  @override
  Map<String, dynamic> toJson() => {
        ..._baseJson(),
        'imagePath': imagePath,
        if (originalName != null) 'originalName': originalName,
      };

  factory ImageElement.fromJson(Map<String, dynamic> json) {
    final base = _BaseFields();
    BoardElement._readBase(json, base);
    return ImageElement(
      id: json['id'] as String? ?? '',
      x: base.x,
      y: base.y,
      width: base.width,
      height: base.height,
      rotation: base.rotation,
      zIndex: base.zIndex,
      locked: base.locked,
      imagePath: json['imagePath'] as String? ?? '',
      originalName: json['originalName'] as String?,
    );
  }

  @override
  ImageElement copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    int? zIndex,
    bool? locked,
    String? imagePath,
    String? originalName,
  }) =>
      ImageElement(
        id: id ?? this.id,
        x: x ?? this.x,
        y: y ?? this.y,
        width: width ?? this.width,
        height: height ?? this.height,
        rotation: rotation ?? this.rotation,
        zIndex: zIndex ?? this.zIndex,
        locked: locked ?? this.locked,
        imagePath: imagePath ?? this.imagePath,
        originalName: originalName ?? this.originalName,
      );
}

/// Generic extension point for later phases.
///
/// `type` is the custom kind string, e.g. 'table', 'graph', 'mindmap',
/// 'media', 'equation'. All feature-specific state lives in [data].
class CustomElement extends BoardElement {
  CustomElement({
    required super.id,
    required super.type,
    super.x,
    super.y,
    super.width,
    super.height,
    super.rotation,
    super.zIndex,
    super.locked,
    Map<String, dynamic>? data,
  }) : data = data ?? {};

  final Map<String, dynamic> data;

  @override
  Map<String, dynamic> toJson() => {
        ..._baseJson(),
        'data': data,
      };

  factory CustomElement.fromJson(Map<String, dynamic> json) {
    final base = _BaseFields();
    BoardElement._readBase(json, base);
    return CustomElement(
      id: json['id'] as String? ?? '',
      type: json['type'] as String? ?? 'custom',
      x: base.x,
      y: base.y,
      width: base.width,
      height: base.height,
      rotation: base.rotation,
      zIndex: base.zIndex,
      locked: base.locked,
      data: json['data'] is Map
          ? Map<String, dynamic>.from(json['data'] as Map)
          : {},
    );
  }

  @override
  CustomElement copyWith({
    String? id,
    String? type,
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    int? zIndex,
    bool? locked,
    Map<String, dynamic>? data,
  }) =>
      CustomElement(
        id: id ?? this.id,
        type: type ?? this.type,
        x: x ?? this.x,
        y: y ?? this.y,
        width: width ?? this.width,
        height: height ?? this.height,
        rotation: rotation ?? this.rotation,
        zIndex: zIndex ?? this.zIndex,
        locked: locked ?? this.locked,
        data: data ?? Map<String, dynamic>.from(this.data),
      );
}

/// A named snapshot of a page's JSON, for manual version history.
class PageVersion {
  PageVersion({
    required this.id,
    required this.timestamp,
    required this.label,
    required this.pageJson,
  });

  final String id;
  final DateTime timestamp;
  final String label;

  /// Full [BoardPage.toJson] snapshot taken at [timestamp].
  final Map<String, dynamic> pageJson;

  Map<String, dynamic> toJson() => {
        'id': id,
        'timestamp': timestamp.toIso8601String(),
        'label': label,
        'pageJson': pageJson,
      };

  factory PageVersion.fromJson(Map<String, dynamic> json) => PageVersion(
        id: json['id'] as String? ?? '',
        timestamp: DateTime.tryParse(json['timestamp'] as String? ?? '') ??
            DateTime.now(),
        label: json['label'] as String? ?? '',
        pageJson: json['pageJson'] is Map
            ? Map<String, dynamic>.from(json['pageJson'] as Map)
            : {},
      );
}

/// One page (slide) of a board.
class BoardPage {
  BoardPage({
    required this.id,
    required this.title,
    this.background = BackgroundType.white,
    List<BoardElement>? elements,
    DateTime? updatedAt,
    List<PageVersion>? versions,
  })  : elements = elements ?? [],
        updatedAt = updatedAt ?? DateTime.now(),
        versions = versions ?? [];

  final String id;
  String title;
  BackgroundType background;
  final List<BoardElement> elements;
  DateTime updatedAt;

  /// Manual snapshots created via BoardController.addPageVersion.
  final List<PageVersion> versions;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'background': background.name,
        'elements': elements.map((e) => e.toJson()).toList(),
        'updatedAt': updatedAt.toIso8601String(),
        'versions': versions.map((v) => v.toJson()).toList(),
      };

  factory BoardPage.fromJson(Map<String, dynamic> json) {
    final rawElements = (json['elements'] as List?) ?? const [];
    return BoardPage(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? '',
      background: backgroundTypeFromString(json['background'] as String?),
      elements: rawElements
          .whereType<Map>()
          .map((e) => BoardElement.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
          DateTime.now(),
      versions: ((json['versions'] as List?) ?? const [])
          .whereType<Map>()
          .map((v) => PageVersion.fromJson(Map<String, dynamic>.from(v)))
          .toList(),
    );
  }

  BoardPage copyWith({
    String? id,
    String? title,
    BackgroundType? background,
    List<BoardElement>? elements,
    DateTime? updatedAt,
    List<PageVersion>? versions,
  }) =>
      BoardPage(
        id: id ?? this.id,
        title: title ?? this.title,
        background: background ?? this.background,
        elements: elements ?? List<BoardElement>.from(this.elements),
        updatedAt: updatedAt ?? this.updatedAt,
        versions: versions ?? List<PageVersion>.from(this.versions),
      );
}

/// A whole board document: an ordered list of pages plus metadata.
class BoardDocument {
  BoardDocument({
    required this.id,
    required this.title,
    this.folderId,
    List<BoardPage>? pages,
    this.currentPageIndex = 0,
    DateTime? createdAt,
    DateTime? updatedAt,
    this.thumbnailPath,
  })  : pages = pages ?? [],
        createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now();

  final String id;
  String title;

  /// Null = no folder (shown under "All").
  String? folderId;
  final List<BoardPage> pages;
  int currentPageIndex;
  final DateTime createdAt;
  DateTime updatedAt;

  /// Path relative to the board directory, if a thumbnail was captured.
  String? thumbnailPath;

  BoardPage get currentPage => pages[currentPageIndex.clamp(0, pages.length - 1)];

  Map<String, dynamic> toJson() => {
        'formatVersion': kBoardFormatVersion,
        'id': id,
        'title': title,
        if (folderId != null) 'folderId': folderId,
        'pages': pages.map((p) => p.toJson()).toList(),
        'currentPageIndex': currentPageIndex,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        if (thumbnailPath != null) 'thumbnailPath': thumbnailPath,
      };

  /// Serializes to a pretty-printed JSON string (the on-disk format).
  String toJsonString() =>
      const JsonEncoder.withIndent('  ').convert(toJson());

  factory BoardDocument.fromJson(Map<String, dynamic> json) {
    final rawPages = (json['pages'] as List?) ?? const [];
    final pages = rawPages
        .whereType<Map>()
        .map((p) => BoardPage.fromJson(Map<String, dynamic>.from(p)))
        .toList();
    final index = (json['currentPageIndex'] as num?)?.toInt() ?? 0;
    return BoardDocument(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? '',
      folderId: json['folderId'] as String?,
      pages: pages,
      currentPageIndex:
          pages.isEmpty ? 0 : index.clamp(0, pages.length - 1),
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
          DateTime.now(),
      thumbnailPath: json['thumbnailPath'] as String?,
    );
  }

  factory BoardDocument.fromJsonString(String source) =>
      BoardDocument.fromJson(jsonDecode(source) as Map<String, dynamic>);

  BoardDocument copyWith({
    String? id,
    String? title,
    String? folderId,
    List<BoardPage>? pages,
    int? currentPageIndex,
    DateTime? createdAt,
    DateTime? updatedAt,
    String? thumbnailPath,
  }) =>
      BoardDocument(
        id: id ?? this.id,
        title: title ?? this.title,
        folderId: folderId ?? this.folderId,
        pages: pages ?? List<BoardPage>.from(this.pages),
        currentPageIndex: currentPageIndex ?? this.currentPageIndex,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        thumbnailPath: thumbnailPath ?? this.thumbnailPath,
      );
}

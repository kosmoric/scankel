import 'filter_params.dart';

/// A normalized 2D point in [0.0, 1.0] image coordinates.
class PointF {
  final double x;
  final double y;

  const PointF(this.x, this.y);

  PointF clamped() => PointF(x.clamp(0.0, 1.0), y.clamp(0.0, 1.0));

  Map<String, dynamic> toJson() => {'x': x, 'y': y};

  factory PointF.fromJson(Map<String, dynamic> json) => PointF(
        (json['x'] as num).toDouble(),
        (json['y'] as num).toDouble(),
      );

  @override
  bool operator ==(Object other) =>
      other is PointF && (other.x - x).abs() < 1e-6 && (other.y - y).abs() < 1e-6;

  @override
  int get hashCode => Object.hash(x.toStringAsFixed(5), y.toStringAsFixed(5));

  @override
  String toString() => 'PointF(${x.toStringAsFixed(3)}, ${y.toStringAsFixed(3)})';
}

/// Four ordered corners representing a detected or user-adjusted document quad.
/// Order: [topLeft, topRight, bottomRight, bottomLeft].
class QuadPoints {
  final PointF topLeft;
  final PointF topRight;
  final PointF bottomRight;
  final PointF bottomLeft;

  const QuadPoints({
    required this.topLeft,
    required this.topRight,
    required this.bottomRight,
    required this.bottomLeft,
  });

  static const QuadPoints full = QuadPoints(
    topLeft: PointF(0.0, 0.0),
    topRight: PointF(1.0, 0.0),
    bottomRight: PointF(1.0, 1.0),
    bottomLeft: PointF(0.0, 1.0),
  );

  static const QuadPoints defaultInset = QuadPoints(
    topLeft: PointF(0.05, 0.05),
    topRight: PointF(0.95, 0.05),
    bottomRight: PointF(0.95, 0.95),
    bottomLeft: PointF(0.05, 0.95),
  );

  List<PointF> asList() => [topLeft, topRight, bottomRight, bottomLeft];

  QuadPoints withCorner(int index, PointF point) {
    final p = point.clamped();
    switch (index) {
      case 0:
        return QuadPoints(
          topLeft: p,
          topRight: topRight,
          bottomRight: bottomRight,
          bottomLeft: bottomLeft,
        );
      case 1:
        return QuadPoints(
          topLeft: topLeft,
          topRight: p,
          bottomRight: bottomRight,
          bottomLeft: bottomLeft,
        );
      case 2:
        return QuadPoints(
          topLeft: topLeft,
          topRight: topRight,
          bottomRight: p,
          bottomLeft: bottomLeft,
        );
      case 3:
      default:
        return QuadPoints(
          topLeft: topLeft,
          topRight: topRight,
          bottomRight: bottomRight,
          bottomLeft: p,
        );
    }
  }

  bool get isFullFrame =>
      topLeft.x <= 0.005 &&
      topLeft.y <= 0.005 &&
      topRight.x >= 0.995 &&
      topRight.y <= 0.005 &&
      bottomRight.x >= 0.995 &&
      bottomRight.y >= 0.995 &&
      bottomLeft.x <= 0.005 &&
      bottomLeft.y >= 0.995;

  /// Approximate normalized polygon area using the shoelace formula.
  double get area {
    final pts = asList();
    double sum = 0.0;
    for (int i = 0; i < 4; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % 4];
      sum += a.x * b.y - b.x * a.y;
    }
    return sum.abs() * 0.5;
  }

  Map<String, dynamic> toJson() => {
        'tl': topLeft.toJson(),
        'tr': topRight.toJson(),
        'br': bottomRight.toJson(),
        'bl': bottomLeft.toJson(),
      };

  factory QuadPoints.fromJson(Map<String, dynamic>? json) {
    if (json == null) return QuadPoints.full;
    return QuadPoints(
      topLeft: PointF.fromJson(json['tl'] as Map<String, dynamic>),
      topRight: PointF.fromJson(json['tr'] as Map<String, dynamic>),
      bottomRight: PointF.fromJson(json['br'] as Map<String, dynamic>),
      bottomLeft: PointF.fromJson(json['bl'] as Map<String, dynamic>),
    );
  }
}

/// Annotation drawing tool type.
enum AnnotationTool { pen, highlighter }

/// Vector freehand stroke stored in normalized page coordinates [0..1].
class StrokeAnnotation {
  final String id;
  final AnnotationTool tool;

  /// ARGB 32-bit color integer.
  final int colorValue;

  /// Stroke width as a fraction of the page's short edge (e.g. 0.004 for pen, 0.025 for highlighter).
  final double strokeWidthRatio;

  final List<PointF> points;

  const StrokeAnnotation({
    required this.id,
    required this.tool,
    required this.colorValue,
    required this.strokeWidthRatio,
    required this.points,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'tool': tool.name,
        'colorValue': colorValue,
        'strokeWidthRatio': strokeWidthRatio,
        'points': points.map((p) => p.toJson()).toList(),
      };

  factory StrokeAnnotation.fromJson(Map<String, dynamic> json) =>
      StrokeAnnotation(
        id: json['id'] as String,
        tool: json['tool'] == 'highlighter'
            ? AnnotationTool.highlighter
            : AnnotationTool.pen,
        colorValue: (json['colorValue'] as num).toInt(),
        strokeWidthRatio: (json['strokeWidthRatio'] as num).toDouble(),
        points: (json['points'] as List<dynamic>)
            .map((e) => PointF.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

/// Saved signature placed on a document page in normalized coordinates.
class SignaturePlacement {
  final String id;
  final String signatureId;

  /// Center X/Y in normalized [0..1] page coordinates.
  final double centerX;
  final double centerY;

  /// Width as a fraction of page width [0.05..0.95].
  final double widthRatio;

  /// Aspect ratio (height / width) preserved from the signature PNG.
  final double aspectRatio;

  /// Rotation in radians.
  final double rotation;

  const SignaturePlacement({
    required this.id,
    required this.signatureId,
    this.centerX = 0.5,
    this.centerY = 0.78,
    this.widthRatio = 0.30,
    this.aspectRatio = 0.4,
    this.rotation = 0.0,
  });

  SignaturePlacement copyWith({
    double? centerX,
    double? centerY,
    double? widthRatio,
    double? aspectRatio,
    double? rotation,
  }) =>
      SignaturePlacement(
        id: id,
        signatureId: signatureId,
        centerX: (centerX ?? this.centerX).clamp(0.02, 0.98),
        centerY: (centerY ?? this.centerY).clamp(0.02, 0.98),
        widthRatio: (widthRatio ?? this.widthRatio).clamp(0.06, 0.95),
        aspectRatio: aspectRatio ?? this.aspectRatio,
        rotation: rotation ?? this.rotation,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'signatureId': signatureId,
        'centerX': centerX,
        'centerY': centerY,
        'widthRatio': widthRatio,
        'aspectRatio': aspectRatio,
        'rotation': rotation,
      };

  factory SignaturePlacement.fromJson(Map<String, dynamic> json) =>
      SignaturePlacement(
        id: json['id'] as String,
        signatureId: json['signatureId'] as String,
        centerX: (json['centerX'] as num).toDouble(),
        centerY: (json['centerY'] as num).toDouble(),
        widthRatio: (json['widthRatio'] as num).toDouble(),
        aspectRatio: (json['aspectRatio'] as num?)?.toDouble() ?? 0.4,
        rotation: (json['rotation'] as num?)?.toDouble() ?? 0.0,
      );
}

/// Non-destructive annotations layer attached to a scanned page.
class PageAnnotations {
  final List<StrokeAnnotation> strokes;
  final List<SignaturePlacement> signatures;

  const PageAnnotations({
    this.strokes = const [],
    this.signatures = const [],
  });

  bool get isEmpty => strokes.isEmpty && signatures.isEmpty;

  PageAnnotations copyWith({
    List<StrokeAnnotation>? strokes,
    List<SignaturePlacement>? signatures,
  }) =>
      PageAnnotations(
        strokes: strokes ?? this.strokes,
        signatures: signatures ?? this.signatures,
      );

  Map<String, dynamic> toJson() => {
        'strokes': strokes.map((s) => s.toJson()).toList(),
        'signatures': signatures.map((s) => s.toJson()).toList(),
      };

  factory PageAnnotations.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const PageAnnotations();
    return PageAnnotations(
      strokes: (json['strokes'] as List<dynamic>?)
              ?.map((e) => StrokeAnnotation.fromJson(e as Map<String, dynamic>))
              .toList() ??
          const [],
      signatures: (json['signatures'] as List<dynamic>?)
              ?.map((e) =>
                  SignaturePlacement.fromJson(e as Map<String, dynamic>))
              .toList() ??
          const [],
    );
  }
}

/// Represents one scanned/imported page belonging to a [ScannedDocument].
class ScannedPage {
  final String id;

  /// Relative filename (inside `pages/`) of the untouched original image.
  final String originalFile;

  /// Relative filename (inside `processed/`) of the cropped + filtered + annotated render.
  final String processedFile;

  /// Relative filename (inside `thumbs/`) of the small preview thumbnail.
  final String thumbnailFile;

  final QuadPoints cropQuad;
  final FilterParams filterParams;
  final PageAnnotations annotations;
  final String ocrText;
  final int width;
  final int height;
  final DateTime createdAt;

  const ScannedPage({
    required this.id,
    required this.originalFile,
    required this.processedFile,
    required this.thumbnailFile,
    this.cropQuad = QuadPoints.full,
    this.filterParams = const FilterParams(),
    this.annotations = const PageAnnotations(),
    this.ocrText = '',
    this.width = 0,
    this.height = 0,
    required this.createdAt,
  });

  ScannedPage copyWith({
    String? processedFile,
    String? thumbnailFile,
    QuadPoints? cropQuad,
    FilterParams? filterParams,
    PageAnnotations? annotations,
    String? ocrText,
    int? width,
    int? height,
  }) =>
      ScannedPage(
        id: id,
        originalFile: originalFile,
        processedFile: processedFile ?? this.processedFile,
        thumbnailFile: thumbnailFile ?? this.thumbnailFile,
        cropQuad: cropQuad ?? this.cropQuad,
        filterParams: filterParams ?? this.filterParams,
        annotations: annotations ?? this.annotations,
        ocrText: ocrText ?? this.ocrText,
        width: width ?? this.width,
        height: height ?? this.height,
        createdAt: createdAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'originalFile': originalFile,
        'processedFile': processedFile,
        'thumbnailFile': thumbnailFile,
        'cropQuad': cropQuad.toJson(),
        'filterParams': filterParams.toJson(),
        'annotations': annotations.toJson(),
        'ocrText': ocrText,
        'width': width,
        'height': height,
        'createdAt': createdAt.toIso8601String(),
      };

  factory ScannedPage.fromJson(Map<String, dynamic> json) => ScannedPage(
        id: json['id'] as String,
        originalFile: json['originalFile'] as String,
        processedFile: json['processedFile'] as String,
        thumbnailFile: json['thumbnailFile'] as String,
        cropQuad: QuadPoints.fromJson(json['cropQuad'] as Map<String, dynamic>?),
        filterParams: FilterParams.fromJson(
            json['filterParams'] as Map<String, dynamic>?),
        annotations: PageAnnotations.fromJson(
            json['annotations'] as Map<String, dynamic>?),
        ocrText: (json['ocrText'] as String?) ?? '',
        width: (json['width'] as num?)?.toInt() ?? 0,
        height: (json['height'] as num?)?.toInt() ?? 0,
        createdAt: DateTime.parse(json['createdAt'] as String),
      );
}

/// Logical folder for organizing local documents.
class FolderItem {
  final String id;
  final String name;
  final DateTime createdAt;

  const FolderItem({
    required this.id,
    required this.name,
    required this.createdAt,
  });

  FolderItem copyWith({String? name}) => FolderItem(
        id: id,
        name: name ?? this.name,
        createdAt: createdAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'createdAt': createdAt.toIso8601String(),
      };

  factory FolderItem.fromJson(Map<String, dynamic> json) => FolderItem(
        id: json['id'] as String,
        name: json['name'] as String,
        createdAt: DateTime.parse(json['createdAt'] as String),
      );
}

/// A scanned document containing one or more ordered [ScannedPage] entries.
class ScannedDocument {
  final String id;
  final String title;
  final String? folderId;
  final List<ScannedPage> pages;
  final bool isIdCard;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Non-null when the document is in the local Trash / Recycle Bin.
  final DateTime? deletedAt;

  const ScannedDocument({
    required this.id,
    required this.title,
    this.folderId,
    required this.pages,
    this.isIdCard = false,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  bool get isTrashed => deletedAt != null;

  String get combinedOcrText =>
      pages.map((p) => p.ocrText.trim()).where((t) => t.isNotEmpty).join('\n\n');

  ScannedDocument copyWith({
    String? title,
    String? folderId,
    bool clearFolder = false,
    List<ScannedPage>? pages,
    bool? isIdCard,
    DateTime? updatedAt,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
  }) =>
      ScannedDocument(
        id: id,
        title: title ?? this.title,
        folderId: clearFolder ? null : (folderId ?? this.folderId),
        pages: pages ?? this.pages,
        isIdCard: isIdCard ?? this.isIdCard,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'folderId': folderId,
        'pages': pages.map((p) => p.toJson()).toList(),
        'isIdCard': isIdCard,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'deletedAt': deletedAt?.toIso8601String(),
      };

  factory ScannedDocument.fromJson(Map<String, dynamic> json) =>
      ScannedDocument(
        id: json['id'] as String,
        title: json['title'] as String,
        folderId: json['folderId'] as String?,
        pages: (json['pages'] as List<dynamic>)
            .map((e) => ScannedPage.fromJson(e as Map<String, dynamic>))
            .toList(),
        isIdCard: (json['isIdCard'] as bool?) ?? false,
        createdAt: DateTime.parse(json['createdAt'] as String),
        updatedAt: DateTime.parse(json['updatedAt'] as String),
        deletedAt: json['deletedAt'] != null
            ? DateTime.parse(json['deletedAt'] as String)
            : null,
      );
}

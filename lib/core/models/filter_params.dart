/// Supported non-destructive document enhancement filters.
enum DocumentFilter {
  original,
  magicColor,
  crispBw,
  grayscale,
  shadowRemoval,
}

extension DocumentFilterExt on DocumentFilter {
  String get id => name;

  static DocumentFilter fromId(String? value) {
    return DocumentFilter.values.firstWhere(
      (f) => f.name == value,
      orElse: () => DocumentFilter.magicColor,
    );
  }
}

/// Parameters controlling page enhancement and rotation.
class FilterParams {
  final DocumentFilter filter;

  /// Range: -100 to +100.
  final double brightness;

  /// Range: -100 to +100.
  final double contrast;

  /// Range: 0 to +100.
  final double sharpness;

  /// Number of clockwise 90-degree rotations (0, 1, 2, or 3).
  final int quarterTurns;

  const FilterParams({
    this.filter = DocumentFilter.magicColor,
    this.brightness = 0.0,
    this.contrast = 0.0,
    this.sharpness = 0.0,
    this.quarterTurns = 0,
  });

  bool get isIdentity =>
      filter == DocumentFilter.original &&
      brightness.abs() < 0.01 &&
      contrast.abs() < 0.01 &&
      sharpness.abs() < 0.01 &&
      (quarterTurns % 4) == 0;

  FilterParams copyWith({
    DocumentFilter? filter,
    double? brightness,
    double? contrast,
    double? sharpness,
    int? quarterTurns,
  }) {
    return FilterParams(
      filter: filter ?? this.filter,
      brightness: (brightness ?? this.brightness).clamp(-100.0, 100.0),
      contrast: (contrast ?? this.contrast).clamp(-100.0, 100.0),
      sharpness: (sharpness ?? this.sharpness).clamp(0.0, 100.0),
      quarterTurns: ((quarterTurns ?? this.quarterTurns) % 4 + 4) % 4,
    );
  }

  Map<String, dynamic> toJson() => {
        'filter': filter.name,
        'brightness': brightness,
        'contrast': contrast,
        'sharpness': sharpness,
        'quarterTurns': quarterTurns,
      };

  factory FilterParams.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const FilterParams();
    return FilterParams(
      filter: DocumentFilterExt.fromId(json['filter'] as String?),
      brightness: (json['brightness'] as num?)?.toDouble() ?? 0.0,
      contrast: (json['contrast'] as num?)?.toDouble() ?? 0.0,
      sharpness: (sharpnessValue(json['sharpness'])).clamp(0.0, 100.0),
      quarterTurns: ((json['quarterTurns'] as num?)?.toInt() ?? 0) % 4,
    );
  }

  static double sharpnessValue(dynamic v) => (v as num?)?.toDouble() ?? 0.0;

  @override
  bool operator ==(Object other) =>
      other is FilterParams &&
      other.filter == filter &&
      other.brightness == brightness &&
      other.contrast == contrast &&
      other.sharpness == sharpness &&
      other.quarterTurns == quarterTurns;

  @override
  int get hashCode =>
      Object.hash(filter, brightness, contrast, sharpness, quarterTurns);
}

/// PDF compression profiles controlling output image resolution and JPEG quality.
enum PdfCompression {
  original(maxLongEdge: 0, jpegQuality: 95),
  medium(maxLongEdge: 1800, jpegQuality: 76),
  small(maxLongEdge: 1240, jpegQuality: 52);

  /// Max long edge in pixels. 0 means keep original pixel dimensions.
  final int maxLongEdge;

  /// JPEG encoding quality (1-100).
  final int jpegQuality;

  const PdfCompression({
    required this.maxLongEdge,
    required this.jpegQuality,
  });

  static PdfCompression fromId(String? value) {
    return PdfCompression.values.firstWhere(
      (e) => e.name == value,
      orElse: () => PdfCompression.medium,
    );
  }
}

/// Supported export file formats.
enum ExportFormat { pdf, jpg, png }

/// Document sorting modes in the library view.
enum SortOption {
  dateDesc,
  dateAsc,
  nameAsc,
  nameDesc,
}

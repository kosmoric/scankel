/// Locally saved transparent PNG signature.
class SavedSignature {
  final String id;
  final String name;
  final String fileName;
  final double aspectRatio;
  final DateTime createdAt;

  const SavedSignature({
    required this.id,
    required this.name,
    required this.fileName,
    required this.aspectRatio,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'fileName': fileName,
        'aspectRatio': aspectRatio,
        'createdAt': createdAt.toIso8601String(),
      };

  factory SavedSignature.fromJson(Map<String, dynamic> json) => SavedSignature(
        id: json['id'] as String,
        name: json['name'] as String,
        fileName: json['fileName'] as String,
        aspectRatio: (json['aspectRatio'] as num?)?.toDouble() ?? 0.4,
        createdAt: DateTime.parse(json['createdAt'] as String),
      );
}

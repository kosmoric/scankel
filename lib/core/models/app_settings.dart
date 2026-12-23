import 'package:flutter/material.dart';
import 'filter_params.dart';

/// Persisted user preferences (stored locally on device).
class AppSettings {
  final ThemeMode themeMode;

  /// `'system'`, `'en'`, `'ar'`, or `'ckb'` (Kurdish Sorani).
  final String localeCode;

  final DocumentFilter defaultFilter;
  final PdfCompression defaultCompression;
  final bool autoCaptureEnabled;
  final bool idCardCutBorder;
  final SortOption sortOption;

  const AppSettings({
    this.themeMode = ThemeMode.system,
    this.localeCode = 'en',
    this.defaultFilter = DocumentFilter.magicColor,
    this.defaultCompression = PdfCompression.medium,
    this.autoCaptureEnabled = false,
    this.idCardCutBorder = true,
    this.sortOption = SortOption.dateDesc,
  });

  AppSettings copyWith({
    ThemeMode? themeMode,
    String? localeCode,
    DocumentFilter? defaultFilter,
    PdfCompression? defaultCompression,
    bool? autoCaptureEnabled,
    bool? idCardCutBorder,
    SortOption? sortOption,
  }) =>
      AppSettings(
        themeMode: themeMode ?? this.themeMode,
        localeCode: localeCode ?? this.localeCode,
        defaultFilter: defaultFilter ?? this.defaultFilter,
        defaultCompression: defaultCompression ?? this.defaultCompression,
        autoCaptureEnabled: autoCaptureEnabled ?? this.autoCaptureEnabled,
        idCardCutBorder: idCardCutBorder ?? this.idCardCutBorder,
        sortOption: sortOption ?? this.sortOption,
      );

  Map<String, dynamic> toJson() => {
        'themeMode': themeMode.name,
        'localeCode': localeCode,
        'defaultFilter': defaultFilter.name,
        'defaultCompression': defaultCompression.name,
        'autoCaptureEnabled': autoCaptureEnabled,
        'idCardCutBorder': idCardCutBorder,
        'sortOption': sortOption.name,
      };

  factory AppSettings.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const AppSettings();
    return AppSettings(
      themeMode: ThemeMode.values.firstWhere(
        (m) => m.name == json['themeMode'],
        orElse: () => ThemeMode.system,
      ),
      localeCode: (json['localeCode'] as String?) ?? 'en',
      defaultFilter: DocumentFilterExt.fromId(json['defaultFilter'] as String?),
      defaultCompression:
          PdfCompression.fromId(json['defaultCompression'] as String?),
      autoCaptureEnabled: (json['autoCaptureEnabled'] as bool?) ?? false,
      idCardCutBorder: (json['idCardCutBorder'] as bool?) ?? true,
      sortOption: SortOption.values.firstWhere(
        (s) => s.name == json['sortOption'],
        orElse: () => SortOption.dateDesc,
      ),
    );
  }
}

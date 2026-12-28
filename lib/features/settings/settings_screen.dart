import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/filter_params.dart';
import '../../core/pdf/pdf_generator.dart';
import '../../core/state/app_controller.dart';
import '../../ui/widgets/empty_state.dart';
import '../../ui/widgets/glass_surface.dart';
import '../../ui/widgets/scankel_logo.dart';
import '../editor/signature_pad_screen.dart';

/// Settings screen:
/// - Theme (System / Light / Dark Pure Black)
/// - Language (English / Arabic RTL / Kurdish Sorani RTL)
/// - Scanner defaults (default filter, default PDF compression, auto-capture, ID border)
/// - Saved signatures manager
/// - Local storage meter
/// - About Scankel by Kosmoric + Website & GitHub links
/// - More by Kosmoric (Kynstel & Cutkel with bundled real logos)
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  // Exact Kosmoric monochrome tokens (dark mode matches Cutkel Settings).
  static const Color _darkBg = Color(0xFF09090B);
  static const Color _darkCard = Color(0xFF111113);
  static const Color _darkBorder = Color(0xFF27272A);
  static const Color _darkText = Color(0xFFFFFFFF);
  static const Color _darkMuted = Color(0xFFA1A1AA);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final ctrl = context.watch<AppController>();
    final settings = ctrl.settings;

    final bgColor = isDark ? _darkBg : Theme.of(context).scaffoldBackgroundColor;
    final cardColor = isDark ? _darkCard : cs.surfaceContainerHighest;
    final borderColor = isDark ? _darkBorder : cs.outline;
    final textPrimary = isDark ? _darkText : cs.onSurface;
    final textMuted = isDark ? _darkMuted : cs.onSurface.withAlpha(155);

    final cardTheme = Theme.of(context).cardTheme.copyWith(
          color: cardColor,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: borderColor, width: 1),
          ),
        );

    final media = MediaQuery.of(context);
    final isMobile = media.size.width < 820;
    final bottomPadding = isMobile ? 104.0 + media.padding.bottom : 24.0;

    return Theme(
      data: Theme.of(context).copyWith(
        cardTheme: cardTheme,
        dividerColor: borderColor,
      ),
      child: Scaffold(
        backgroundColor: bgColor,
        appBar: AppBar(
          backgroundColor: bgColor,
          title: Text(l10n.settings),
        ),
        body: ListView(
          padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPadding),
          children: [
            _SectionHeader(l10n.theme, color: textMuted),
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: SegmentedButton<ThemeMode>(
                  segments: [
                    ButtonSegment(
                      value: ThemeMode.system,
                      label: Text(l10n.themeSystem),
                    ),
                    ButtonSegment(
                      value: ThemeMode.light,
                      label: Text(l10n.themeLight),
                    ),
                    ButtonSegment(
                      value: ThemeMode.dark,
                      label: Text(l10n.themeDark),
                    ),
                  ],
                  selected: {settings.themeMode},
                  showSelectedIcon: false,
                  onSelectionChanged: (s) => ctrl.setThemeMode(s.first),
                ),
              ),
            ),
            const SizedBox(height: 20),

            _SectionHeader(l10n.language, color: textMuted),
            Card(
              margin: EdgeInsets.zero,
              child: Column(
                children: [
                  _LangTile(
                    label: 'English',
                    subtitle: 'LTR',
                    selected: settings.localeCode == 'en',
                    onTap: () => ctrl.setLocaleCode('en'),
                  ),
                  const Divider(height: 1),
                  _LangTile(
                    label: 'کوردی (سۆرانی)',
                    subtitle: 'Kurdish Sorani · RTL',
                    selected: settings.localeCode == 'ckb',
                    onTap: () => ctrl.setLocaleCode('ckb'),
                  ),
                  const Divider(height: 1),
                  _LangTile(
                    label: 'العربية',
                    subtitle: 'Arabic · RTL',
                    selected: settings.localeCode == 'ar',
                    onTap: () => ctrl.setLocaleCode('ar'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            _SectionHeader(l10n.defaults, color: textMuted),
            Card(
              margin: EdgeInsets.zero,
              child: Column(
                children: [
                  ListTile(
                    title: Text(l10n.defaultFilter),
                    trailing: DropdownButton<DocumentFilter>(
                      value: settings.defaultFilter,
                      underline: const SizedBox.shrink(),
                      onChanged: (v) {
                        if (v != null) {
                          ctrl.updateSettings(
                              settings.copyWith(defaultFilter: v));
                        }
                      },
                      items: [
                        DropdownMenuItem(
                          value: DocumentFilter.original,
                          child: Text(l10n.original),
                        ),
                        DropdownMenuItem(
                          value: DocumentFilter.magicColor,
                          child: Text(l10n.magicColor),
                        ),
                        DropdownMenuItem(
                          value: DocumentFilter.crispBw,
                          child: Text(l10n.crispBw),
                        ),
                        DropdownMenuItem(
                          value: DocumentFilter.grayscale,
                          child: Text(l10n.grayscale),
                        ),
                        DropdownMenuItem(
                          value: DocumentFilter.shadowRemoval,
                          child: Text(l10n.shadowRemoval),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    title: Text(l10n.compression),
                    trailing: DropdownButton<PdfCompression>(
                      value: settings.defaultCompression,
                      underline: const SizedBox.shrink(),
                      onChanged: (v) {
                        if (v != null) {
                          ctrl.updateSettings(
                              settings.copyWith(defaultCompression: v));
                        }
                      },
                      items: [
                        DropdownMenuItem(
                          value: PdfCompression.original,
                          child: Text(l10n.original),
                        ),
                        DropdownMenuItem(
                          value: PdfCompression.medium,
                          child: Text(l10n.medium),
                        ),
                        DropdownMenuItem(
                          value: PdfCompression.small,
                          child: Text(l10n.small),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    title: Text(l10n.autoCapture),
                    value: settings.autoCaptureEnabled,
                    onChanged: (v) => ctrl.updateSettings(
                      settings.copyWith(autoCaptureEnabled: v),
                    ),
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    title: Text(l10n.idCardBorderShort),
                    value: settings.idCardCutBorder,
                    onChanged: (v) => ctrl.updateSettings(
                      settings.copyWith(idCardCutBorder: v),
                    ),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.draw_outlined),
                    title: Text(l10n.savedSignatures),
                    subtitle:
                        Text(l10n.savedLocallyCount(ctrl.signatures.length)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                      SmoothFadeSlideRoute(
                        builder: (_) => const SignaturePadScreen(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            _SectionHeader(l10n.localStorage, color: textMuted),
            Card(
              margin: EdgeInsets.zero,
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.storage_outlined),
                    title: Text(PdfGenerator.formatBytes(ctrl.storageBytes)),
                    subtitle: Text(
                      ctrl.paths.root.path,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: textMuted),
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.refresh),
                      onPressed: ctrl.refreshStorageUsage,
                    ),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    key: const ValueKey<String>('settings_clear_cache_tile'),
                    leading: const Icon(Icons.cleaning_services_outlined),
                    title: Text(l10n.clearCache),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () async {
                      final confirmed = await showConfirmDialog(
                        context,
                        title: l10n.clearCache,
                        message: l10n.clearCacheConfirm,
                        confirmLabel: l10n.clearCache,
                        cancelLabel: l10n.cancel,
                      );
                      if (!confirmed || !context.mounted) return;
                      final freed = await ctrl.clearCache();
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            freed > 0
                                ? l10n.cacheCleared(
                                    PdfGenerator.formatBytes(freed),
                                  )
                                : l10n.cacheAlreadyEmpty,
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            _SectionHeader(l10n.about, color: textMuted),
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const ScankelLogo(size: 46),
                        const SizedBox(width: 14),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              AppConstants.appName,
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w700,
                                color: textPrimary,
                              ),
                            ),
                            Text(
                              'v${AppConstants.appVersion} · ${AppConstants.licenseName}',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: textMuted,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      AppConstants.aboutTagline,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      l10n.privacyNotice,
                      style: TextStyle(
                        fontSize: 13,
                        color: textMuted,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 14),
                    _LinkRow(
                      icon: Icons.language,
                      title: l10n.websiteLabel,
                      url: AppConstants.websiteUrl,
                      bgColor: bgColor,
                      borderColor: borderColor,
                      textPrimary: textPrimary,
                      textMuted: textMuted,
                      copyTooltip: l10n.copyLink,
                      copiedMessage: l10n.copied,
                    ),
                    const SizedBox(height: 8),
                    _LinkRow(
                      icon: Icons.code,
                      title: 'GitHub',
                      url: AppConstants.githubUrl,
                      bgColor: bgColor,
                      borderColor: borderColor,
                      textPrimary: textPrimary,
                      textMuted: textMuted,
                      copyTooltip: l10n.copyLink,
                      copiedMessage: l10n.copied,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),

            _SectionHeader(l10n.moreByKosmoric, color: textMuted),
            Card(
              margin: EdgeInsets.zero,
              child: Column(
                children: [
                  _KosmoricProductRow(
                    assetPath: 'assets/icons/kynstel-icon.png',
                    name: 'Kynstel',
                    description: l10n.kynstelDesc,
                    url: AppConstants.kynstelUrl,
                    iconBgColor: _darkBg,
                    iconScale: 0.74,
                    borderColor: borderColor,
                    textPrimary: textPrimary,
                    textMuted: textMuted,
                    copyTooltip: l10n.copyLink,
                    copiedMessage: l10n.copied,
                  ),
                  Divider(height: 1, thickness: 1, color: borderColor),
                  _KosmoricProductRow(
                    assetPath: 'assets/icons/cutkel-icon.png',
                    name: 'Cutkel',
                    description: l10n.cutkelDesc,
                    url: AppConstants.cutkelUrl,
                    iconBgColor: _darkBg,
                    borderColor: borderColor,
                    textPrimary: textPrimary,
                    textMuted: textMuted,
                    copyTooltip: l10n.copyLink,
                    copiedMessage: l10n.copied,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String text;
  final Color color;
  const _SectionHeader(this.text, {required this.color});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.8,
          color: color,
        ),
      ),
    );
  }
}

class _LinkRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String url;
  final Color bgColor;
  final Color borderColor;
  final Color textPrimary;
  final Color textMuted;
  final String copyTooltip;
  final String copiedMessage;

  const _LinkRow({
    required this.icon,
    required this.title,
    required this.url,
    required this.bgColor,
    required this.borderColor,
    required this.textPrimary,
    required this.textMuted,
    required this.copyTooltip,
    required this.copiedMessage,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor, width: 1),
      ),
      child: Row(
        children: [
          Icon(icon, size: 19, color: textPrimary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: textPrimary,
                  ),
                ),
                Text(
                  url.replaceFirst('https://', ''),
                  style: TextStyle(
                    fontSize: 12,
                    color: textMuted,
                  ),
                ),
              ],
            ),
          ),
          _CopyIconButton(
            textToCopy: url,
            tooltip: copyTooltip,
            copiedMessage: copiedMessage,
            iconColor: textPrimary,
          ),
        ],
      ),
    );
  }
}

class _KosmoricProductRow extends StatelessWidget {
  final String assetPath;
  final String name;
  final String description;
  final String url;
  final Color iconBgColor;
  final double iconScale;
  final Color borderColor;
  final Color textPrimary;
  final Color textMuted;
  final String copyTooltip;
  final String copiedMessage;

  const _KosmoricProductRow({
    required this.assetPath,
    required this.name,
    required this.description,
    required this.url,
    required this.iconBgColor,
    this.iconScale = 1.0,
    required this.borderColor,
    required this.textPrimary,
    required this.textMuted,
    required this.copyTooltip,
    required this.copiedMessage,
  });

  @override
  Widget build(BuildContext context) {
    final displayUrl = url.replaceFirst('https://', '');
    final iconSize = 44.0 * iconScale;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: iconBgColor,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: borderColor, width: 1),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: Center(
                child: Image.asset(
                  assetPath,
                  width: iconSize,
                  height: iconSize,
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: textPrimary,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  description,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: textMuted,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  displayUrl,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: textMuted.withAlpha(200),
                  ),
                ),
              ],
            ),
          ),
          _CopyIconButton(
            textToCopy: url,
            tooltip: copyTooltip,
            copiedMessage: copiedMessage,
            iconColor: textPrimary,
          ),
        ],
      ),
    );
  }
}

class _CopyIconButton extends StatefulWidget {
  final String textToCopy;
  final String tooltip;
  final String copiedMessage;
  final Color iconColor;

  const _CopyIconButton({
    required this.textToCopy,
    required this.tooltip,
    required this.copiedMessage,
    required this.iconColor,
  });

  @override
  State<_CopyIconButton> createState() => _CopyIconButtonState();
}

class _CopyIconButtonState extends State<_CopyIconButton> {
  bool _copied = false;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _handleCopy() async {
    await Clipboard.setData(ClipboardData(text: widget.textToCopy));
    if (!mounted) return;
    _timer?.cancel();
    setState(() => _copied = true);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(widget.copiedMessage),
          duration: const Duration(milliseconds: 1400),
        ),
      );
    _timer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: widget.tooltip,
      icon: Icon(
        _copied ? Icons.check_rounded : Icons.copy_rounded,
        size: 18,
        color: widget.iconColor,
      ),
      onPressed: _handleCopy,
    );
  }
}

class _LangTile extends StatelessWidget {
  final String label;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  const _LangTile({
    required this.label,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: Text(label, style: const TextStyle(fontWeight: FontWeight.w500)),
      subtitle: Text(subtitle, style: const TextStyle(fontSize: 12)),
      trailing: selected
          ? Icon(Icons.check, color: Theme.of(context).colorScheme.primary)
          : null,
      onTap: onTap,
    );
  }
}

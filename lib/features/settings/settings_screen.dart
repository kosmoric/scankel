import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/filter_params.dart';
import '../../core/pdf/pdf_generator.dart';
import '../../core/state/app_controller.dart';
import '../../ui/widgets/argon_logo.dart';
import '../editor/signature_pad_screen.dart';

/// Settings screen:
/// - Theme (System / Light / Dark Pure Black)
/// - Language (English / Arabic RTL / Kurdish Sorani RTL)
/// - Scanner defaults (default filter, default PDF compression, auto-capture, ID border)
/// - Saved signatures manager
/// - Local storage meter
/// - About ArgonScanner by ArgonForge AI + GitHub placeholder link
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    final ctrl = context.watch<AppController>();
    final settings = ctrl.settings;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.settings)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _SectionHeader(l10n.theme),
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

          _SectionHeader(l10n.language),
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

          _SectionHeader(l10n.defaults),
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
                        ctrl.updateSettings(settings.copyWith(defaultFilter: v));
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
                  subtitle: Text(l10n.savedLocallyCount(ctrl.signatures.length)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const SignaturePadScreen(),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          _SectionHeader(l10n.localStorage),
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: const Icon(Icons.storage_outlined),
              title: Text(PdfGenerator.formatBytes(ctrl.storageBytes)),
              subtitle: Text(
                ctrl.paths.root.path,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: cs.onSurface.withAlpha(150)),
              ),
              trailing: IconButton(
                icon: const Icon(Icons.refresh),
                onPressed: ctrl.refreshStorageUsage,
              ),
            ),
          ),
          const SizedBox(height: 20),

          _SectionHeader(l10n.about),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const ArgonLogo(size: 46),
                      const SizedBox(width: 14),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            AppConstants.appName,
                            style: TextStyle(
                                fontSize: 19, fontWeight: FontWeight.w700),
                          ),
                          Text(
                            'v${AppConstants.appVersion} · ${AppConstants.licenseName}',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: cs.onSurface.withAlpha(155),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    AppConstants.aboutTagline,
                    style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    l10n.privacyNotice,
                    style: TextStyle(
                      fontSize: 13,
                      color: cs.onSurface.withAlpha(170),
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                    decoration: BoxDecoration(
                      color: Theme.of(context).scaffoldBackgroundColor,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: cs.outline),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.language, size: 19, color: cs.primary),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                l10n.websiteLabel,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                AppConstants.websiteUrl
                                    .replaceFirst('https://', ''),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: cs.onSurface.withAlpha(155),
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: l10n.copyLink,
                          icon: Icon(Icons.copy_rounded,
                              size: 18, color: cs.primary),
                          onPressed: () async {
                            await Clipboard.setData(
                              const ClipboardData(
                                  text: AppConstants.websiteUrl),
                            );
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(l10n.copied)),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                    decoration: BoxDecoration(
                      color: Theme.of(context).scaffoldBackgroundColor,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: cs.outline),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.code,
                            size: 19, color: cs.onSurface.withAlpha(175)),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'GitHub',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                AppConstants.githubUrl
                                    .replaceFirst('https://', ''),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: cs.onSurface.withAlpha(155),
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: l10n.copyLink,
                          icon: Icon(Icons.copy_rounded,
                              size: 18, color: cs.primary),
                          onPressed: () async {
                            await Clipboard.setData(
                              const ClipboardData(text: AppConstants.githubUrl),
                            );
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(l10n.copied)),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String text;
  const _SectionHeader(this.text);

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
          color: Theme.of(context).colorScheme.onSurface.withAlpha(140),
        ),
      ),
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

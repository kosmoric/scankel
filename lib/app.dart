import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'core/constants/app_constants.dart';
import 'core/l10n/app_localizations.dart';
import 'core/state/app_controller.dart';
import 'features/home/home_screen.dart';
import 'ui/theme/app_theme.dart';

class ScankelApp extends StatelessWidget {
  const ScankelApp({super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<AppController>();
    final locale = ctrl.resolvedLocale;

    return MaterialApp(
      title: AppConstants.appName,
      debugShowCheckedModeBanner: false,
      themeMode: ctrl.settings.themeMode,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        CkbMaterialLocalizationsFallback(),
        CkbCupertinoLocalizationsFallback(),
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) {
        final effectiveCode = locale?.languageCode ??
            Localizations.maybeLocaleOf(context)?.languageCode ??
            'en';
        final isRtl = effectiveCode == 'ar' || effectiveCode == 'ckb';
        return Directionality(
          textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: const HomeScreen(),
    );
  }
}

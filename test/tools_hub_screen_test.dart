import 'dart:io';
import 'package:argon_scanner/core/l10n/app_localizations.dart';
import 'package:argon_scanner/core/state/app_controller.dart';
import 'package:argon_scanner/core/storage/local_paths.dart';
import 'package:argon_scanner/core/storage/local_repository.dart';
import 'package:argon_scanner/features/home/tools_hub_screen.dart';
import 'package:argon_scanner/ui/theme/app_theme.dart';
import 'package:argon_scanner/ui/widgets/glass_surface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

void main() {
  late Directory tempDir;
  late AppController controller;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('scankel_tools_hub_');
    final repo = LocalRepository(LocalPaths(tempDir));
    controller = AppController(repo);
    await controller.init();
  });

  tearDown(() async {
    controller.dispose();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Finder verticalScrollViewFinder() => find.byWidgetPredicate(
        (w) => w is SingleChildScrollView && w.scrollDirection == Axis.vertical,
      );

  ScrollController getVerticalScrollController(WidgetTester tester) {
    final view =
        tester.widget<SingleChildScrollView>(verticalScrollViewFinder());
    expect(view.controller, isNotNull);
    return view.controller!;
  }

  int getActiveCategoryIndex(WidgetTester tester) {
    final pill = tester.widget<LiquidSpringPill>(find.byType(LiquidSpringPill));
    return pill.selectedIndex;
  }

  Future<void> tapCategoryTab(WidgetTester tester, int index) async {
    final tabFinder = find.byKey(ValueKey<String>('tools_category_tab_$index'));
    expect(tabFinder, findsOneWidget);
    await tester.ensureVisible(tabFinder);
    await tester.pumpAndSettle();
    await tester.tap(tabFinder);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
  }

  Future<void> pumpToolsHub(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppController>.value(
        value: controller,
        child: MaterialApp(
          theme: AppTheme.dark(),
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: ToolsHubScreen(
            onSmartScan: () {},
            onManualCamera: () {},
            onImportImages: () {},
            onImportPdf: () {},
            onExtractText: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
      'Tapping distant top category tabs scrolls smoothly between Scan, Edit, Import, and Utilities',
      (tester) async {
    await pumpToolsHub(tester);

    final scrollCtrl = getVerticalScrollController(tester);
    final maxExtent = scrollCtrl.position.maxScrollExtent;
    expect(maxExtent, greaterThan(100.0));
    expect(scrollCtrl.offset, closeTo(0.0, 0.5));
    expect(getActiveCategoryIndex(tester), 0);

    // Distant jump from top (Scan -> Utilities): scrolls to bottom without fighting.
    await tapCategoryTab(tester, 4);
    expect(getActiveCategoryIndex(tester), 4);
    expect(scrollCtrl.offset, closeTo(maxExtent, 1.0));

    // Distant jump from bottom (Utilities -> Scan): scrolls all the way back to 0.0.
    await tapCategoryTab(tester, 0);
    expect(getActiveCategoryIndex(tester), 0);
    expect(scrollCtrl.offset, closeTo(0.0, 0.5));

    // Multi-hop jump sequence: Scan -> Edit -> Import -> Utilities -> Scan.
    await tapCategoryTab(tester, 3); // Edit
    expect(getActiveCategoryIndex(tester), 3);
    final editOffset = scrollCtrl.offset;
    expect(editOffset, greaterThan(200.0));

    await tapCategoryTab(tester, 1); // Import
    expect(getActiveCategoryIndex(tester), 1);
    final importOffset = scrollCtrl.offset;
    expect(importOffset, greaterThan(50.0));
    expect(importOffset, lessThan(editOffset));

    await tapCategoryTab(tester, 4); // Utilities
    expect(getActiveCategoryIndex(tester), 4);
    expect(scrollCtrl.offset, closeTo(maxExtent, 1.0));

    await tapCategoryTab(tester, 0); // Scan
    expect(getActiveCategoryIndex(tester), 0);
    expect(scrollCtrl.offset, closeTo(0.0, 0.5));
  });

  testWidgets(
      'Rapid successive taps cancel older scroll animations and settle on the latest category',
      (tester) async {
    await pumpToolsHub(tester);
    final scrollCtrl = getVerticalScrollController(tester);
    final maxExtent = scrollCtrl.position.maxScrollExtent;

    // Rapidly tap Utilities, then mid-flight tap Scan, then Convert.
    final utilitiesTab = find.byKey(const ValueKey<String>('tools_category_tab_4'));
    await tester.ensureVisible(utilitiesTab);
    await tester.pumpAndSettle();
    await tester.tap(utilitiesTab);
    await tester.pump(const Duration(milliseconds: 60));

    final scanTab = find.byKey(const ValueKey<String>('tools_category_tab_0'));
    await tester.ensureVisible(scanTab);
    await tester.pump();
    await tester.tap(scanTab);
    await tester.pump(const Duration(milliseconds: 60));

    final convertTab = find.byKey(const ValueKey<String>('tools_category_tab_2'));
    await tester.ensureVisible(convertTab);
    await tester.pump();
    await tester.tap(convertTab);
    await tester.pumpAndSettle();

    expect(getActiveCategoryIndex(tester), 2);
    expect(scrollCtrl.offset, greaterThan(100.0));
    expect(scrollCtrl.offset, lessThanOrEqualTo(maxExtent));
  });

  testWidgets(
      'Manual scrolling updates active category pill at bottom and top',
      (tester) async {
    await pumpToolsHub(tester);
    final scrollCtrl = getVerticalScrollController(tester);
    final maxExtent = scrollCtrl.position.maxScrollExtent;

    // Manually scroll to the very bottom -> Utilities selected.
    await tester.drag(verticalScrollViewFinder(), Offset(0, -(maxExtent + 200)));
    await tester.pumpAndSettle();
    expect(scrollCtrl.offset, closeTo(maxExtent, 1.0));
    expect(getActiveCategoryIndex(tester), 4);

    // Manually scroll all the way back to the top -> Scan selected.
    await tester.drag(verticalScrollViewFinder(), Offset(0, maxExtent + 200));
    await tester.pumpAndSettle();
    expect(scrollCtrl.offset, closeTo(0.0, 0.5));
    expect(getActiveCategoryIndex(tester), 0);
  });
}

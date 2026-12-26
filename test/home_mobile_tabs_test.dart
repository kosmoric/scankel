import 'dart:io';
import 'package:argon_scanner/app.dart';
import 'package:argon_scanner/core/state/app_controller.dart';
import 'package:argon_scanner/core/storage/local_paths.dart';
import 'package:argon_scanner/core/storage/local_repository.dart';
import 'package:argon_scanner/features/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

void main() {
  late Directory tempDir;
  late AppController controller;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('scankel_mobile_tabs_');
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

  void expectOnlyTabVisible(WidgetTester tester, int activeIndex) {
    for (int i = 0; i < 4; i++) {
      final slotFinder = find.byKey(ValueKey<String>('mobile_tab_slot_$i'));
      expect(slotFinder, findsOneWidget, reason: 'Tab slot $i should exist');

      final ignorePointer = tester.widget<IgnorePointer>(slotFinder);
      expect(
        ignorePointer.ignoring,
        i != activeIndex,
        reason: 'Tab $i IgnorePointer.ignoring mismatch when active=$activeIndex',
      );

      final opacityWidgetFinder = find
          .descendant(
            of: slotFinder,
            matching: find.byType(AnimatedOpacity),
          )
          .first;
      final animatedOpacity =
          tester.widget<AnimatedOpacity>(opacityWidgetFinder);
      expect(
        animatedOpacity.opacity,
        i == activeIndex ? 1.0 : 0.0,
        reason: 'Tab $i target opacity mismatch when active=$activeIndex',
      );

      // Verify the actual live FadeTransition animation value settled cleanly
      // (catches the TickerMode bug where outgoing tabs froze at 1.0).
      final fadeFinder = find
          .descendant(
            of: opacityWidgetFinder,
            matching: find.byType(FadeTransition),
          )
          .first;
      final fade = tester.widget<FadeTransition>(fadeFinder);
      expect(
        fade.opacity.value,
        closeTo(i == activeIndex ? 1.0 : 0.0, 0.001),
        reason:
            'Tab $i rendered opacity value stuck at ${fade.opacity.value} when active=$activeIndex',
      );
    }
  }

  Future<void> tapDockTab(WidgetTester tester, int index) async {
    await tester.tap(find.byKey(ValueKey<String>('mobile_dock_tab_$index')));
    await tester.pump(const Duration(milliseconds: 90));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'Mobile HomeScreen switches tabs forward and backward without freezing higher-index tabs',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppController>.value(
        value: controller,
        child: const ScankelApp(),
      ),
    );
    await tester.pumpAndSettle();

    // Start at Tab 0 (Home).
    expectOnlyTabVisible(tester, 0);

    // Forward: 0 -> 1 -> 2 -> 3
    for (final next in [1, 2, 3]) {
      await tapDockTab(tester, next);
      expectOnlyTabVisible(tester, next);
    }

    // Verify Settings ListView has >= 104 bottom scroll clearance on mobile.
    final settingsList = tester.widget<ListView>(
      find
          .descendant(
            of: find.byType(SettingsScreen),
            matching: find.byType(ListView),
          )
          .first,
    );
    final resolvedPadding =
        settingsList.padding?.resolve(TextDirection.ltr) ?? EdgeInsets.zero;
    expect(resolvedPadding.bottom, greaterThanOrEqualTo(104.0));

    // Backward step-by-step: 3 -> 2 -> 1 -> 0
    for (final next in [2, 1, 0]) {
      await tapDockTab(tester, next);
      expectOnlyTabVisible(tester, next);
    }

    // Direct jump forward & back: 0 -> 3 -> 0
    await tapDockTab(tester, 3);
    expectOnlyTabVisible(tester, 3);

    await tapDockTab(tester, 0);
    expectOnlyTabVisible(tester, 0);

    // Verify Home tab content is genuinely visible AND hittable after returning
    // from Tab 3 (tapping "View All" transitions cleanly to Tab 1).
    final viewAllFinder = find.text('View All');
    expect(viewAllFinder, findsOneWidget);
    await tester.tap(viewAllFinder);
    await tester.pumpAndSettle();
    expectOnlyTabVisible(tester, 1);
  });
}

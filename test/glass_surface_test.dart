import 'package:argon_scanner/ui/theme/app_theme.dart';
import 'package:argon_scanner/ui/widgets/glass_surface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Subtle Smoked Liquid Glass Primitives', () {
    testWidgets('KosmoricGlass renders cleanly in Dark and Light modes',
        (tester) async {
      for (final theme in [AppTheme.dark(), AppTheme.light()]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: Center(
                child: KosmoricGlass(
                  borderRadius: BorderRadius.circular(999),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: const Text('Scankel Glass'),
                ),
              ),
            ),
          ),
        );
        expect(find.text('Scankel Glass'), findsOneWidget);
      }
    });

    testWidgets(
        'LiquidSpringPill glides accurately in both LTR and RTL (ckb/ar)',
        (tester) async {
      for (final dir in [TextDirection.ltr, TextDirection.rtl]) {
        final stackKey = GlobalKey();
        final itemKeys = List<GlobalKey>.generate(3, (_) => GlobalKey());
        int selected = 0;

        await tester.pumpWidget(
          StatefulBuilder(
            builder: (context, setState) {
              return MaterialApp(
                theme: AppTheme.dark(),
                home: Directionality(
                  textDirection: dir,
                  child: Scaffold(
                    body: Center(
                      child: Stack(
                        key: stackKey,
                        children: [
                          LiquidSpringPill(
                            stackKey: stackKey,
                            itemKeys: itemKeys,
                            selectedIndex: selected,
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: List<Widget>.generate(3, (i) {
                              return GestureDetector(
                                key: itemKeys[i],
                                onTap: () => setState(() => selected = i),
                                child: SizedBox(
                                  width: 80,
                                  height: 44,
                                  child: Center(child: Text('Tab $i')),
                                ),
                              );
                            }),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        );

        await tester.pumpAndSettle();

        final pillFinder = find.descendant(
          of: find.byType(LiquidSpringPill),
          matching: find.byType(Positioned),
        );
        expect(pillFinder, findsOneWidget);

        final pos0 = tester.widget<Positioned>(pillFinder);
        if (dir == TextDirection.ltr) {
          expect(pos0.left, closeTo(0.0, 1.0));
        } else {
          // In RTL, Tab 0 is laid out at the right end (x = 160 in a 240px Row).
          expect(pos0.left, closeTo(160.0, 1.0));
        }

        // Tap Tab 2 and verify spring glide settles on the opposite end.
        await tester.tap(find.text('Tab 2'));
        await tester.pump(const Duration(milliseconds: 150));
        await tester.pumpAndSettle();

        final pos2 = tester.widget<Positioned>(pillFinder);
        if (dir == TextDirection.ltr) {
          expect(pos2.left, closeTo(160.0, 1.0));
        } else {
          expect(pos2.left, closeTo(0.0, 1.0));
        }
      }
    });

    testWidgets(
        'TactileScale animates press without blocking child InkWell taps',
        (tester) async {
      int tapCount = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Center(
              child: TactileScale(
                child: InkWell(
                  onTap: () => tapCount++,
                  child: const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('Tap Me'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Tap Me'));
      await tester.pumpAndSettle();
      expect(tapCount, 1);
    });

    testWidgets('SmoothFadeSlideRoute transitions cleanly', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  Navigator.of(ctx).push(
                    SmoothFadeSlideRoute(
                      axis: Axis.horizontal,
                      builder: (_) => const Scaffold(
                        body: Center(child: Text('Destination')),
                      ),
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Destination'), findsOneWidget);
    });
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fotoly_mobile/widgets/branded_app_bar.dart';
import 'package:fotoly_mobile/widgets/pixelfox_logo.dart';

void main() {
  testWidgets('keeps the mark at the left with actions or a back button', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(480, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: Scaffold(
          appBar: BrandedAppBar(
            title: 'Fotoly Backup',
            actions: [
              IconButton(onPressed: () {}, icon: const Icon(Icons.refresh)),
              IconButton(onPressed: () {}, icon: const Icon(Icons.settings)),
            ],
          ),
        ),
      ),
    );

    final logo = find.byType(PixelfoxLogo);
    expect(tester.getTopLeft(logo).dx, 16);
    expect(tester.getCenter(find.text('Fotoly Backup')).dx, 240);
    expect(find.byType(BackButton), findsNothing);

    navigator.currentState!.push<void>(
      MaterialPageRoute(
        builder: (_) => const Scaffold(appBar: BrandedAppBar(title: 'Details')),
      ),
    );
    await tester.pumpAndSettle();

    final detailsLogo = find.descendant(
      of: find.ancestor(
        of: find.text('Details'),
        matching: find.byType(BrandedAppBar),
      ),
      matching: logo,
    );
    final back = find.byType(BackButton);
    expect(tester.getTopLeft(detailsLogo).dx, 16);
    expect(tester.getCenter(find.text('Details')).dx, 240);
    expect(
      tester.getTopLeft(back).dx,
      greaterThan(tester.getTopRight(detailsLogo).dx),
    );

    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.text('Fotoly Backup'), findsOneWidget);
  });

  testWidgets('can show only the back button on a pushed route', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigator, home: const SizedBox()),
    );

    navigator.currentState!.push<void>(
      MaterialPageRoute(
        builder: (_) => const Scaffold(
          appBar: BrandedAppBar(title: 'Einstellungen', showLogo: false),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final back = find.byType(BackButton);
    expect(find.byType(PixelfoxLogo), findsNothing);
    expect(tester.getCenter(back).dx, 28);

    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.text('Einstellungen'), findsNothing);
  });
}

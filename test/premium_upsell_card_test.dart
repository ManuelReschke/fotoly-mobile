import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fotoly_mobile/config/app_brand.dart';
import 'package:fotoly_mobile/l10n/locale_controller.dart';
import 'package:fotoly_mobile/screens/settings_screen.dart';
import 'package:fotoly_mobile/services/auth_service.dart';
import 'package:fotoly_mobile/services/backup_ledger.dart';
import 'package:fotoly_mobile/services/backup_service.dart';
import 'package:fotoly_mobile/services/pixelfox_api_client.dart';
import 'package:fotoly_mobile/services/settings_service.dart';
import 'package:fotoly_mobile/services/storage.dart';
import 'package:fotoly_mobile/theme/theme_mode_controller.dart';
import 'package:fotoly_mobile/widgets/premium_upsell_card.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import 'fake_api_http.dart';

Future<void> pumpCard(
  WidgetTester tester,
  Widget child, {
  AppLocale locale = AppLocale.en,
  Brightness brightness = Brightness.light,
}) async {
  await tester.binding.setSurfaceSize(const Size(360, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final controller = LocaleController(prefs: MemoryPrefsStore());
  await controller.setLocale(locale);
  await tester.pumpWidget(
    ChangeNotifierProvider<LocaleController>.value(
      value: controller,
      child: MaterialApp(
        theme: ThemeData(brightness: brightness),
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    ),
  );
}

String profileWithPlan(String plan) {
  final json =
      jsonDecode(File('test/fixtures/profile_success.json').readAsStringSync())
          as Map<String, dynamic>;
  json['plan'] = plan;
  return jsonEncode(json);
}

void main() {
  testWidgets(
    'non-Play platforms show the offer without checkout',
    (tester) async {
      var taps = 0;
      await pumpCard(
        tester,
        PremiumUpsellCard(onPressed: () => taps++),
        locale: AppLocale.de,
      );

      expect(find.text('Mehr Platz für deine Fotos'), findsOneWidget);
      expect(find.text('200 GB Speicher'), findsOneWidget);
      expect(find.text('Keine Werbung'), findsOneWidget);
      expect(find.text('50 Alben · 50 MB pro Foto'), findsOneWidget);
      expect(find.text('Premium freischalten'), findsNothing);
      expect(find.byKey(const Key('premium-upsell-cta')), findsNothing);
      expect(taps, 0);
    },
    variant: const TargetPlatformVariant({TargetPlatform.linux}),
  );

  testWidgets(
    'Android premium offer opens checkout without quoting a web price',
    (tester) async {
      var taps = 0;
      await pumpCard(tester, PremiumUpsellCard(onPressed: () => taps++));

      expect(find.text('More room for your photos'), findsOneWidget);
      expect(find.text('from €3.33'), findsNothing);
      await tester.tap(find.text('Unlock Premium'));
      expect(taps, 1);
    },
  );

  testWidgets('settings shows the upsell only for a free account', (
    tester,
  ) async {
    await _pumpSettings(tester, plan: 'free');
    expect(find.text('More room for your photos'), findsOneWidget);
    expect(find.text('Unlock Premium'), findsOneWidget);
    expect(find.text('Fotoly storage'), findsOneWidget);

    await _pumpSettings(tester, plan: 'premium');
    expect(find.text('More room for your photos'), findsNothing);

    await _pumpSettings(tester, plan: 'premium_max');
    expect(find.text('More room for your photos'), findsNothing);
  });

  testWidgets('settings opens the Fotoly deletion page after confirmation', (
    tester,
  ) async {
    AppBrand.debugOverride(AppBrand.fotoly);
    addTearDown(AppBrand.debugReset);
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    var launchSucceeds = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return launchSucceeds;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await _pumpSettings(tester, plan: 'free', locale: AppLocale.de);
    final action = find.text('Konto löschen');
    final confirm = find.text('Löschseite öffnen');
    await tester.scrollUntilVisible(
      action,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    final intro = find.text('Einführung');
    expect(
      tester.getTopLeft(action).dy,
      greaterThan(tester.getTopLeft(intro).dy),
    );

    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(find.text('Konto wirklich löschen?'), findsOneWidget);
    expect(calls, isEmpty);
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(calls, isEmpty);

    await tester.tap(action);
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();

    expect(calls.single.method, 'launch');
    expect(
      calls.single.arguments['url'],
      'https://fotoly.eu/user/settings/delete',
    );
    expect(calls.single.arguments['useWebView'], isFalse);

    launchSucceeds = false;
    await tester.tap(action);
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(
      find.text('Die Löschseite konnte nicht geöffnet werden.'),
      findsOneWidget,
    );
  });

  for (final failVerify in [false, true]) {
    testWidgets(
      failVerify
          ? 'a charged purchase with failed verification blocks the other plan'
          : 'settings buy Premium through Play at the localized price',
      (tester) async {
        const channel = MethodChannel('eu.fotoly/google_play_billing');
        final messenger = tester.binding.defaultBinaryMessenger;
        var checkout = false;
        final calls = <MethodCall>[];
        const purchase = {
          'token': 'play-purchase-token',
          'productIds': ['fotoly-premium'],
          'pending': false,
        };
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'buy') {
            checkout = true;
            return [purchase];
          }
          return switch (call.method) {
            'purchases' => checkout ? [purchase] : [],
            'products' => [
              {
                'productId': 'fotoly-premium',
                'basePlanId': 'monthly',
                'price': '£4.49',
                'billingPeriod': 'P1M',
              },
              if (failVerify)
                {
                  'productId': 'fotoly-premium-max',
                  'basePlanId': 'monthly',
                  'price': '£10.49',
                  'billingPeriod': 'P1M',
                },
            ],
            _ => throw MissingPluginException(),
          };
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        final fake = _PlayApi(failVerify: failVerify, includeMax: failVerify);
        await _pumpSettings(tester, plan: 'free', fake: fake);
        final button = find.byKey(const Key('premium-upsell-cta'));
        await tester.scrollUntilVisible(
          button,
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(find.text('Google Play subscriptions'), findsOneWidget);
        expect(find.text('£4.49 per month'), findsOneWidget);
        expect(find.text('Subscribe'), findsNWidgets(failVerify ? 2 : 1));
        await tester.tap(find.text('Subscribe').first);
        await tester.pumpAndSettle();

        expect(calls.singleWhere((call) => call.method == 'buy').arguments, {
          'accountId': 'play-account-id',
          'productId': 'fotoly-premium',
          'basePlanId': 'monthly',
          'billingPeriod': 'P1M',
        });
        expect(fake.purchaseTokens, ['play-purchase-token']);
        expect(fake.selections, [
          {'product_id': 'fotoly-premium', 'base_plan_id': 'monthly'},
        ]);
        if (failVerify) {
          expect(fake.releases, isEmpty);
          expect(find.text('Subscribe'), findsNothing);
          fake.failVerify = false;
          await tester.tap(find.text('Restore Google Play purchases'));
          await tester.pumpAndSettle();
          expect(fake.purchaseTokens, [
            'play-purchase-token',
            'play-purchase-token',
          ]);
          expect(
            find.text('Your Google Play subscription was restored.'),
            findsOneWidget,
          );
          expect(find.text('Subscribe'), findsNothing);
          return;
        }
        expect(fake.releases, ['checkout-id']);
        expect(
          find.text('Your Google Play subscription is active.'),
          findsOneWidget,
        );
        expect(find.text('Subscribe'), findsNothing);
        expect(
          fake.sent.where(
            (request) => request.url.path.endsWith('/auth/web-handoff'),
          ),
          isEmpty,
        );
      },
    );
  }

  for (final unavailable in [false, true]) {
    testWidgets(
      unavailable
          ? 'a failed Play purchase releases its checkout reservation'
          : 'a canceled Play purchase releases its checkout reservation',
      (tester) async {
        const channel = MethodChannel('eu.fotoly/google_play_billing');
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'buy') {
            if (unavailable) {
              throw PlatformException(code: 'unavailable');
            }
            return <Object?>[];
          }
          return switch (call.method) {
            'purchases' => <Object?>[],
            'products' => [
              {
                'productId': 'fotoly-premium',
                'basePlanId': 'monthly',
                'price': '£4.49',
                'billingPeriod': 'P1M',
              },
            ],
            _ => throw MissingPluginException(),
          };
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        final fake = _PlayApi(failVerify: false, includeMax: false);
        await _pumpSettings(tester, plan: 'free', fake: fake);
        final button = find.byKey(const Key('premium-upsell-cta'));
        await tester.scrollUntilVisible(
          button,
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(button);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Subscribe'));
        await tester.pumpAndSettle();

        expect(fake.selections, [
          {'product_id': 'fotoly-premium', 'base_plan_id': 'monthly'},
        ]);
        expect(fake.releases, ['checkout-id']);
      },
    );
  }
}

Future<void> _pumpSettings(
  WidgetTester tester, {
  required String plan,
  AppLocale locale = AppLocale.en,
  FakeApiHttp? fake,
}) async {
  final http = fake ?? FakeApiHttp(profileBody: profileWithPlan(plan));
  final auth = AuthService(
    secureStore: MemorySecureStore(),
    clientFactory: ({apiKey, accessToken}) => PixelfoxApiClient(
      apiKey: apiKey,
      accessToken: accessToken,
      httpClient: http,
    ),
  );
  final loggedIn = await auth.loginWithApiKey('k');
  expect(loggedIn, isTrue);
  await tester.binding.setSurfaceSize(const Size(390, 844));
  addTearDown(() => tester.binding.setSurfaceSize(null));

  final settings = SettingsService(prefs: MemoryPrefsStore());
  final backup = BackupService(
    settings: settings,
    ledger: BackupLedger(prefs: MemoryPrefsStore()),
    clientProvider: () => auth.client!,
  );
  final localeController = LocaleController(prefs: MemoryPrefsStore());
  await localeController.setLocale(locale);
  final theme = ThemeModeController(prefs: MemoryPrefsStore());

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<LocaleController>.value(value: localeController),
        ChangeNotifierProvider<ThemeModeController>.value(value: theme),
        ChangeNotifierProvider<AuthService>.value(value: auth),
        ChangeNotifierProvider<SettingsService>.value(value: settings),
        ChangeNotifierProvider<BackupService>.value(value: backup),
      ],
      child: const MaterialApp(home: SettingsScreen()),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 800));
}

class _PlayApi extends FakeApiHttp {
  _PlayApi({required this.failVerify, required this.includeMax})
    : super(profileBody: profileWithPlan('free'));

  bool failVerify;
  final bool includeMax;
  bool subscribed = false;
  final selections = <Map<String, dynamic>>[];
  final releases = <String>[];

  final purchaseTokens = <String>[];

  @override
  Future<http.Response> get(Uri url, {Map<String, String>? headers}) async {
    if (url.path.endsWith('/google-play/catalog')) {
      return http.Response(
        jsonEncode({
          'account_id': 'play-account-id',
          'has_subscription': subscribed,
          'products': [
            if (!subscribed)
              {
                'product_id': 'fotoly-premium',
                'base_plan_id': 'monthly',
                'plan': 'premium',
                'interval': 'month',
              },
            if (!subscribed && includeMax)
              {
                'product_id': 'fotoly-premium-max',
                'base_plan_id': 'monthly',
                'plan': 'premium_max',
                'interval': 'month',
              },
          ],
        }),
        200,
      );
    }
    if (subscribed && url.path.endsWith('/user/profile')) {
      return http.Response(profileWithPlan('premium'), 200);
    }
    return super.get(url, headers: headers);
  }

  @override
  Future<http.Response> post(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Encoding? encoding,
  }) async {
    if (url.path.endsWith('/google-play/checkout')) {
      selections.add(jsonDecode(body as String) as Map<String, dynamic>);
      return http.Response(
        '{"account_id":"play-account-id","checkout_id":"checkout-id"}',
        200,
      );
    }
    if (url.path.endsWith('/google-play/verify')) {
      purchaseTokens.add(
        (jsonDecode(body as String) as Map)['purchase_token'] as String,
      );
      expect(headers?['X-API-Key'], 'k');
      if (failVerify) return http.Response('{"error":"unavailable"}', 503);
      subscribed = true;
      return http.Response('{"status":"active"}', 200);
    }
    return super.post(url, headers: headers, body: body, encoding: encoding);
  }

  @override
  Future<http.Response> delete(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Encoding? encoding,
  }) async {
    if (url.path.contains('/google-play/checkout/')) {
      releases.add(url.pathSegments.last);
      return http.Response('', 204);
    }
    return super.delete(url, headers: headers, body: body, encoding: encoding);
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fotoly_mobile/app.dart';
import 'package:fotoly_mobile/l10n/locale_controller.dart';
import 'package:fotoly_mobile/services/auth_service.dart';
import 'package:fotoly_mobile/services/backup_ledger.dart';
import 'package:fotoly_mobile/services/pixelfox_api_client.dart';
import 'package:fotoly_mobile/services/settings_service.dart';
import 'package:fotoly_mobile/services/storage.dart';
import 'package:fotoly_mobile/theme/theme_mode_controller.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import 'fake_api_http.dart';

void main() {
  testWidgets('resume reloads the plan before the next inventory scan', (
    tester,
  ) async {
    final profile = File(
      'test/fixtures/profile_success.json',
    ).readAsStringSync();
    final store = MemorySecureStore();
    await store.write(kApiKeyStorageKey, 'stored-key');
    final fake = FakeApiHttp(profileStatus: 200, profileBody: profile);
    final auth = AuthService(
      secureStore: store,
      clientFactory: ({apiKey, accessToken}) => PixelfoxApiClient(
        apiKey: apiKey,
        accessToken: accessToken,
        httpClient: fake,
      ),
    );
    await auth.bootstrap();
    expect(auth.profile?.maxUploadBytes, 52428800);

    await _pumpApp(tester, auth);

    fake.profileBody = profile.replaceFirst(
      '"max_upload_bytes": 52428800',
      '"max_upload_bytes": ${100 * 1024 * 1024}',
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();

    expect(auth.profile?.maxUploadBytes, 100 * 1024 * 1024);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  for (final onResume in [true, false]) {
    testWidgets(
      onResume
          ? 'resume verifies a Play purchase without opening the paywall'
          : 'Play purchase updates are verified without a checkout',
      (tester) async {
        const channel = MethodChannel('eu.fotoly/google_play_billing');
        final messenger = tester.binding.defaultBinaryMessenger;
        var hasPurchase = false;
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'purchases');
          return [
            if (hasPurchase)
              {
                'token': 'recovered-purchase',
                'productIds': ['fotoly-premium'],
                'pending': false,
              },
          ];
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        final profile = File(
          'test/fixtures/profile_success.json',
        ).readAsStringSync();
        final fake = _RecoveryApi(profile);
        final store = MemorySecureStore();
        await store.write(kApiKeyStorageKey, 'stored-key');
        final auth = AuthService(
          secureStore: store,
          clientFactory: ({apiKey, accessToken}) => PixelfoxApiClient(
            apiKey: apiKey,
            accessToken: accessToken,
            httpClient: fake,
          ),
        );
        await auth.bootstrap();
        await _pumpApp(tester, auth);
        expect(fake.verified, isEmpty);

        hasPurchase = true;
        if (onResume) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.paused,
          );
          await tester.pump();
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        } else {
          await messenger.handlePlatformMessage(
            'eu.fotoly/google_play_updates',
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('purchasesUpdated'),
            ),
            (_) {},
          );
        }
        await tester.pumpAndSettle();
        expect(fake.verified, ['recovered-purchase']);
        expect(auth.profile?.maxUploadBytes, 100 * 1024 * 1024);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  }
}

Future<void> _pumpApp(WidgetTester tester, AuthService auth) async {
  final prefs = MemoryPrefsStore();
  final settings = SettingsService(prefs: prefs);
  await settings.completeIntroduction();
  final ledger = BackupLedger(prefs: prefs);
  final locale = LocaleController(prefs: prefs);
  final theme = ThemeModeController(prefs: prefs);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthService>.value(value: auth),
        ChangeNotifierProvider<SettingsService>.value(value: settings),
        ChangeNotifierProvider<LocaleController>.value(value: locale),
        ChangeNotifierProvider<ThemeModeController>.value(value: theme),
        Provider<PrefsStore>.value(value: prefs),
        Provider<BackupLedger>.value(value: ledger),
      ],
      child: const PixelfoxApp(),
    ),
  );
  await tester.pump();
}

class _RecoveryApi extends FakeApiHttp {
  _RecoveryApi(String profile) : super(profileBody: profile);

  final verified = <String>[];

  @override
  Future<http.Response> post(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Encoding? encoding,
  }) async {
    if (url.path.endsWith('/google-play/verify')) {
      verified.add(
        (jsonDecode(body as String) as Map)['purchase_token'] as String,
      );
      profileBody = profileBody!.replaceFirst(
        '"max_upload_bytes": 52428800',
        '"max_upload_bytes": ${100 * 1024 * 1024}',
      );
      return http.Response('{"status":"active"}', 200);
    }
    return super.post(url, headers: headers, body: body, encoding: encoding);
  }
}

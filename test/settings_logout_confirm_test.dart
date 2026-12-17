import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fotoly_mobile/l10n/app_strings_de.dart';
import 'package:fotoly_mobile/l10n/app_strings_en.dart';
import 'package:fotoly_mobile/l10n/locale_controller.dart';
import 'package:fotoly_mobile/screens/settings_screen.dart';
import 'package:fotoly_mobile/services/auth_service.dart';
import 'package:fotoly_mobile/services/backup_ledger.dart';
import 'package:fotoly_mobile/services/backup_service.dart';
import 'package:fotoly_mobile/services/file_scanner.dart';
import 'package:fotoly_mobile/services/pixelfox_api_client.dart';
import 'package:fotoly_mobile/services/settings_service.dart';
import 'package:fotoly_mobile/services/storage.dart';
import 'package:fotoly_mobile/theme/theme_mode_controller.dart';
import 'package:provider/provider.dart';

import 'fake_api_http.dart';

void main() {
  test('logout confirmation copy asks before signing out', () {
    const de = AppStringsDe();
    const en = AppStringsEn();

    expect(de.logoutConfirmTitle, 'Abmelden?');
    expect(
      de.logoutConfirmBody,
      'Du musst dich danach erneut anmelden. Deine Fotos auf Fotoly.eu bleiben erhalten.',
    );
    expect(de.logoutConfirmAction, 'Abmelden');
    expect(de.cancelAction, 'Abbrechen');

    expect(en.logoutConfirmTitle, 'Log out?');
    expect(
      en.logoutConfirmBody,
      'You will need to sign in again afterwards. Your photos on Fotoly.eu are kept.',
    );
    expect(en.logoutConfirmAction, 'Log out');
    expect(en.cancelAction, 'Cancel');
  });

  testWidgets('cancel keeps the session and confirm logs out', (tester) async {
    final auth = await _pumpSettings(tester);
    expect(auth.hasCredential, isTrue);
    expect(find.text('Einstellungen'), findsOneWidget);

    await _openLogoutDialog(tester);
    expect(find.text('Abmelden?'), findsOneWidget);
    expect(
      find.text(
        'Du musst dich danach erneut anmelden. Deine Fotos auf Fotoly.eu bleiben erhalten.',
      ),
      findsOneWidget,
    );
    expect(auth.hasCredential, isTrue);

    await tester.tap(find.widgetWithText(TextButton, 'Abbrechen'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Abmelden?'), findsNothing);
    expect(auth.hasCredential, isTrue);

    await _openLogoutDialog(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Abmelden'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Abmelden?'), findsNothing);
    expect(auth.hasCredential, isFalse);
  });
}

Future<void> _openLogoutDialog(WidgetTester tester) async {
  final button = find.widgetWithText(OutlinedButton, 'Abmelden');
  await tester.ensureVisible(button);
  await tester.pump();
  await tester.tap(button);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<AuthService> _pumpSettings(WidgetTester tester) async {
  final fake = FakeApiHttp(
    profileBody: File('test/fixtures/profile_success.json').readAsStringSync(),
  );
  final auth = AuthService(
    secureStore: MemorySecureStore(),
    clientFactory: ({apiKey, accessToken}) => PixelfoxApiClient(
      apiKey: apiKey,
      accessToken: accessToken,
      httpClient: fake,
    ),
  );
  final loggedIn = await auth.loginWithApiKey('test-api-key-xyz');
  expect(loggedIn, isTrue);

  await tester.binding.setSurfaceSize(const Size(390, 8000));
  addTearDown(() => tester.binding.setSurfaceSize(null));

  final settings = SettingsService(prefs: MemoryPrefsStore());
  final backup = BackupService(
    settings: settings,
    ledger: BackupLedger(prefs: MemoryPrefsStore()),
    clientProvider: () => auth.client!,
    scanner: FakeFileScanner(const []),
  );
  addTearDown(backup.dispose);
  final locale = LocaleController(prefs: MemoryPrefsStore());
  await locale.setLocale(AppLocale.de);
  final theme = ThemeModeController(prefs: MemoryPrefsStore());

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<LocaleController>.value(value: locale),
        ChangeNotifierProvider<ThemeModeController>.value(value: theme),
        ChangeNotifierProvider<AuthService>.value(value: auth),
        ChangeNotifierProvider<SettingsService>.value(value: settings),
        ChangeNotifierProvider<BackupService>.value(value: backup),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const SettingsScreen(),
                    ),
                  );
                },
                child: const Text('open-settings'),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  await tester.tap(find.text('open-settings'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 800));
  return auth;
}

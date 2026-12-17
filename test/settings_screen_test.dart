import 'dart:convert';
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

const _folderPath = '/photos/trip';

void main() {
  test('remove-folder confirmation copy names the folder', () {
    const de = AppStringsDe();
    const en = AppStringsEn();

    expect(de.removeFolderConfirmTitle, 'Ordner entfernen?');
    expect(
      de.removeFolderConfirmBody(_folderPath),
      'Der Ordner $_folderPath wird nicht mehr gesichert. '
      'Bereits gesicherte Fotos bleiben auf Fotoly.eu erhalten.',
    );
    expect(de.removeFolderConfirmAction, 'Entfernen');

    expect(en.removeFolderConfirmTitle, 'Remove folder?');
    expect(
      en.removeFolderConfirmBody(_folderPath),
      'The folder $_folderPath will no longer be backed up. '
      'Photos already backed up stay on Fotoly.eu.',
    );
    expect(en.removeFolderConfirmAction, 'Remove');
  });

  testWidgets('cancel keeps the folder and confirm removes it', (tester) async {
    final settings = SettingsService(prefs: MemoryPrefsStore());
    await settings.addFolder(_folderPath, albumId: 7, albumTitle: 'Trip');

    await _pumpSettings(tester, settings);

    expect(find.text(_folderPath), findsOneWidget);
    expect(find.text('Album: Trip'), findsOneWidget);

    await _openRemoveDialog(tester);
    expect(find.text('Ordner entfernen?'), findsOneWidget);
    expect(
      find.text(
        'Der Ordner $_folderPath wird nicht mehr gesichert. '
        'Bereits gesicherte Fotos bleiben auf Fotoly.eu erhalten.',
      ),
      findsOneWidget,
    );
    expect(settings.backupFolders, hasLength(1));

    await tester.tap(find.widgetWithText(TextButton, 'Abbrechen'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Ordner entfernen?'), findsNothing);
    expect(find.text(_folderPath), findsOneWidget);
    expect(settings.folders, [_folderPath]);
    expect(settings.backupFolders.single.albumId, 7);

    await _openRemoveDialog(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Entfernen'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Ordner entfernen?'), findsNothing);
    expect(find.text(_folderPath), findsNothing);
    expect(find.text('Album: Trip'), findsNothing);
    expect(find.text('Noch keine Ordner ausgewählt'), findsOneWidget);
    expect(settings.backupFolders, isEmpty);
  });
}

Future<void> _openRemoveDialog(WidgetTester tester) async {
  final button = find.byTooltip('Ordner entfernen');
  await tester.ensureVisible(button);
  await tester.pump();
  await tester.tap(button);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _pumpSettings(
  WidgetTester tester,
  SettingsService settings,
) async {
  final fake = FakeApiHttp(profileBody: _profileWithPlan('free'));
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

  await tester.binding.setSurfaceSize(const Size(390, 1400));
  addTearDown(() => tester.binding.setSurfaceSize(null));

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
      child: const MaterialApp(home: SettingsScreen()),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 800));
}

String _profileWithPlan(String plan) {
  final json =
      jsonDecode(File('test/fixtures/profile_success.json').readAsStringSync())
          as Map<String, dynamic>;
  json['plan'] = plan;
  return jsonEncode(json);
}

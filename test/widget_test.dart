import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fotoly_mobile/config/app_brand.dart';
import 'package:fotoly_mobile/l10n/locale_controller.dart';
import 'package:fotoly_mobile/models/backup_status.dart';
import 'package:fotoly_mobile/models/user_profile.dart';
import 'package:fotoly_mobile/screens/local_file_viewer.dart';
import 'package:fotoly_mobile/widgets/gallery_zoom.dart';
import 'package:fotoly_mobile/services/file_scanner.dart';
import 'package:fotoly_mobile/services/storage.dart';
import 'package:fotoly_mobile/theme/app_theme.dart';
import 'package:fotoly_mobile/theme/theme_mode_controller.dart';
import 'package:fotoly_mobile/widgets/appearance_card.dart';
import 'package:fotoly_mobile/widgets/backup_status_view.dart';
import 'package:fotoly_mobile/widgets/home_welcome_header.dart';
import 'package:fotoly_mobile/widgets/language_card.dart';
import 'package:fotoly_mobile/widgets/local_file_thumbnail.dart';
import 'package:fotoly_mobile/widgets/storage_usage_card.dart';
import 'package:provider/provider.dart';

Future<void> pumpL10n(
  WidgetTester tester,
  Widget child, {
  AppLocale locale = AppLocale.en,
}) async {
  final controller = LocaleController(prefs: MemoryPrefsStore());
  await controller.setLocale(locale);
  await tester.pumpWidget(
    ChangeNotifierProvider<LocaleController>.value(
      value: controller,
      child: MaterialApp(home: Scaffold(body: child)),
    ),
  );
}

Future<void> pumpAppearance(
  WidgetTester tester, {
  AppThemePreference preference = AppThemePreference.system,
}) async {
  final locale = LocaleController(prefs: MemoryPrefsStore());
  await locale.setLocale(AppLocale.en);
  final theme = ThemeModeController(prefs: MemoryPrefsStore());
  await theme.setPreference(preference);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<LocaleController>.value(value: locale),
        ChangeNotifierProvider<ThemeModeController>.value(value: theme),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: theme.materialThemeMode,
        home: const Scaffold(body: AppearanceCard()),
      ),
    ),
  );
}

/// 1×1 red PNG. Enough for [Image.file] to decode in a widget test.
final List<int> _onePixelPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC',
);

void main() {
  testWidgets('home working state shows current file name', (tester) async {
    await pumpL10n(
      tester,
      const BackupStatusView(
        status: BackupStatus(
          phase: BackupPhase.working,
          currentFileName: 'sunset.jpg',
          completed: 1,
          total: 4,
        ),
      ),
    );

    expect(find.text('Backing up right now'), findsOneWidget);
    expect(find.text('sunset.jpg'), findsOneWidget);
    expect(find.textContaining('1 / 4'), findsOneWidget);
    expect(find.byIcon(Icons.cloud_upload_rounded), findsOneWidget);
  });

  testWidgets('home success state shows warm completion message', (
    tester,
  ) async {
    await pumpL10n(
      tester,
      const BackupStatusView(
        status: BackupStatus(
          phase: BackupPhase.success,
          completed: 12,
          total: 12,
        ),
      ),
    );

    expect(find.text('All safe in the den!'), findsOneWidget);
    expect(find.textContaining('12 photos'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    expect(find.byIcon(AppBrand.current.markIcon), findsOneWidget);
  });

  testWidgets('idle state shows ready messaging when nothing scanned', (
    tester,
  ) async {
    await pumpL10n(tester, const BackupStatusView(status: BackupStatus.idle));

    expect(find.text('Ready when you are'), findsOneWidget);
    expect(find.byType(InkWell), findsNothing);
  });

  testWidgets('empty ready card secures the camera folder or opens settings', (
    tester,
  ) async {
    var cameraTaps = 0;
    var folderTaps = 0;
    await pumpL10n(
      tester,
      BackupStatusView(
        status: BackupStatus.idle,
        onSecureCamera: () => cameraTaps++,
        onChooseFolders: () => folderTaps++,
      ),
    );

    expect(find.text('Back up your photos & videos'), findsOneWidget);
    expect(find.text('Choose another folder'), findsOneWidget);
    expect(find.text('Add a photo folder to get started'), findsNothing);

    await tester.tap(find.text('Ready when you are'));
    await tester.pump();
    expect(cameraTaps, 0);
    expect(folderTaps, 0);

    await tester.tap(find.text('Back up your photos & videos'));
    await tester.pump();
    expect(cameraTaps, 1);

    await tester.tap(find.text('Choose another folder'));
    await tester.pump();
    expect(folderTaps, 1);
  });

  testWidgets('German empty state names the camera backup button', (
    tester,
  ) async {
    await pumpL10n(
      tester,
      locale: AppLocale.de,
      BackupStatusView(status: BackupStatus.idle, onSecureCamera: () {}),
    );

    expect(find.text('Eigene Fotos & Videos sichern'), findsOneWidget);
  });

  testWidgets('storage usage card shows used of quota and free space', (
    tester,
  ) async {
    const profile = UserProfile(
      id: 2,
      username: 'test',
      email: 'test@test.de',
      status: 'active',
      plan: 'free',
      storageUsedBytes: 1024 * 1024 * 100,
      storageQuotaBytes: 1024 * 1024 * 1024,
      storageRemainingBytes: 1024 * 1024 * 924,
      imageCount: 3,
    );

    await pumpL10n(tester, const StorageUsageCard(profile: profile));
    await tester.pumpAndSettle();

    expect(find.text('Fotoly storage'), findsOneWidget);
    expect(find.textContaining('of 1.0 GB'), findsOneWidget);
    expect(find.text('924 MB free'), findsOneWidget);
    expect(find.text('3 images'), findsOneWidget);
    expect(find.byType(ColoredBox), findsWidgets);
  });

  test('storage bar colors match pixelfox.cc CSS', () {
    expect(AppTheme.storageBarColor(0.0), AppTheme.storageLow);
    expect(AppTheme.storageBarColor(0.5), AppTheme.storageLow);
    expect(AppTheme.storageBarColor(0.7), AppTheme.storageMedium);
    expect(AppTheme.storageBarColor(0.89), AppTheme.storageMedium);
    expect(AppTheme.storageBarColor(0.9), AppTheme.storageHigh);
    expect(AppTheme.storageLow, const Color(0xFF10B981));
    expect(AppTheme.storageMedium, const Color(0xFFF59E0B));
    expect(AppTheme.storageHigh, const Color(0xFFEF4444));
  });

  testWidgets('idle with pending shows photo previews instead of file names', (
    tester,
  ) async {
    await pumpL10n(
      tester,
      const BackupStatusView(
        status: BackupStatus.idle,
        securedCount: 2,
        pending: [
          LocalImageFile(
            path: '/p/holiday.jpg',
            name: 'holiday.jpg',
            sizeBytes: 100,
          ),
          LocalImageFile(path: '/p/cat.png', name: 'cat.png', sizeBytes: 50),
        ],
      ),
    );
    await tester.pump();

    expect(find.text('2 photos not yet secured'), findsOneWidget);
    expect(find.text('holiday.jpg — not yet secured'), findsNothing);
    expect(find.text('cat.png — not yet secured'), findsNothing);
    expect(find.byKey(const ValueKey('/p/holiday.jpg')), findsOneWidget);
    expect(find.byKey(const ValueKey('/p/cat.png')), findsOneWidget);
    expect(find.byType(GridView), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(find.byType(LocalFileThumbnailPlaceholder), findsNWidgets(2));
    expect(find.textContaining('2 already safe'), findsOneWidget);
  });

  testWidgets('German locale shows German pending copy', (tester) async {
    await pumpL10n(
      tester,
      locale: AppLocale.de,
      const BackupStatusView(
        status: BackupStatus.idle,
        pending: [
          LocalImageFile(path: '/p/a.jpg', name: 'a.jpg', sizeBytes: 1),
        ],
      ),
    );
    await tester.pump();

    expect(find.text('1 Foto noch nicht gesichert'), findsOneWidget);
    expect(find.text('a.jpg — noch nicht gesichert'), findsNothing);
    expect(find.byKey(const ValueKey('/p/a.jpg')), findsOneWidget);
  });

  testWidgets('pending previews scroll inside the card and keep the title', (
    tester,
  ) async {
    final pending = [
      for (var i = 0; i < 40; i++)
        LocalImageFile(path: '/p/$i.jpg', name: '$i.jpg', sizeBytes: 1),
    ];
    await pumpL10n(
      tester,
      BackupStatusView(status: BackupStatus.idle, pending: pending),
    );
    await tester.pump();

    final title = find.text('40 photos not yet secured');
    expect(title, findsOneWidget);
    expect(find.textContaining('…and '), findsNothing);
    expect(find.byKey(const ValueKey('/p/0.jpg')), findsOneWidget);
    expect(find.byKey(const ValueKey('/p/39.jpg')), findsNothing);

    final titleDy = tester.getTopLeft(title).dy;
    final cardBottom = tester.getBottomLeft(find.byType(BackupStatusView)).dy;

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('/p/39.jpg')),
      500,
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('/p/39.jpg')), findsOneWidget);
    expect(tester.getTopLeft(title).dy, titleDy);
    expect(tester.getBottomLeft(find.byType(BackupStatusView)).dy, cardBottom);
  });

  testWidgets('pending preview uses a local photo file', (tester) async {
    final dir = Directory.systemTemp.createTempSync('fotoly-pending-preview');
    addTearDown(() => dir.deleteSync(recursive: true));
    final photo = File('${dir.path}/one.png')..writeAsBytesSync(_onePixelPng);

    await pumpL10n(
      tester,
      BackupStatusView(
        status: BackupStatus.idle,
        pending: [
          LocalImageFile(
            path: photo.path,
            name: 'one.png',
            sizeBytes: photo.lengthSync(),
          ),
        ],
      ),
    );
    await tester.pump();

    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets('oversized photos explain the plan and offer checkout', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var taps = 0;
    await pumpL10n(
      tester,
      locale: AppLocale.de,
      BackupStatusView(
        status: BackupStatus.idle,
        securedCount: 4,
        maxUploadBytes: 25 * 1024 * 1024,
        onUnlockPlan: () => taps++,
        tooLarge: [
          LocalImageFile(
            path: '/p/collage.jpg',
            name: 'collage.jpg',
            sizeBytes: 30 * 1024 * 1024,
          ),
        ],
      ),
    );
    await tester.pump();

    expect(find.text('1 Foto ist größer als 25 MB'), findsOneWidget);
    expect(
      find.text('Dein Tarif erlaubt maximal 25 MB pro Datei.'),
      findsOneWidget,
    );
    expect(
      find.text('Mit Premium gehen bis zu 50 MB pro Foto.'),
      findsOneWidget,
    );
    expect(find.text('30 MB'), findsOneWidget);
    expect(find.textContaining('noch nicht gesichert'), findsNothing);
    final checkout = find.text('Premium freischalten');
    expect(checkout, findsOneWidget);
    await tester.tap(checkout);
    expect(taps, 1);
  });

  testWidgets('photos above every plan do not offer an upgrade', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpL10n(
      tester,
      locale: AppLocale.de,
      BackupStatusView(
        status: BackupStatus.idle,
        maxUploadBytes: 25 * 1024 * 1024,
        onUnlockPlan: () {},
        tooLarge: [
          LocalImageFile(
            path: '/p/huge.jpg',
            name: 'huge.jpg',
            sizeBytes: 100 * 1024 * 1024 + 1,
          ),
        ],
      ),
    );
    await tester.pump();

    expect(
      find.text(
        '1 Foto ist auch für Premium Max zu groß. Exportiere es kleiner.',
      ),
      findsOneWidget,
    );
    expect(find.text('Premium freischalten'), findsNothing);
    expect(find.text('Premium Max freischalten'), findsNothing);
  });

  testWidgets('pending and oversized photos fit a short home slot', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpL10n(
      tester,
      locale: AppLocale.de,
      const SizedBox(
        height: 240,
        child: BackupStatusView(
          status: BackupStatus.idle,
          maxUploadBytes: 25 * 1024 * 1024,
          pending: [
            LocalImageFile(
              path: '/p/soon.jpg',
              name: 'soon.jpg',
              sizeBytes: 1024,
            ),
          ],
          tooLarge: [
            LocalImageFile(
              path: '/p/big.jpg',
              name: 'big.jpg',
              sizeBytes: 30 * 1024 * 1024,
            ),
          ],
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('1 Foto noch nicht gesichert'), findsOneWidget);

    // The pending preview is taller than this slot. Drag the title so the
    // list scrolls; a drag on the grid would move the thumbnails instead.
    await tester.drag(
      find.text('1 Foto noch nicht gesichert'),
      const Offset(0, -800),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('1 Foto ist größer als 25 MB'), findsOneWidget);
  });

  testWidgets('tapping a pending preview opens a large photo', (tester) async {
    final dir = Directory.systemTemp.createTempSync('fotoly-preview-open');
    addTearDown(() => dir.deleteSync(recursive: true));
    final holiday = File('${dir.path}/holiday.png')
      ..writeAsBytesSync(_onePixelPng);
    final cat = File('${dir.path}/cat.png')..writeAsBytesSync(_onePixelPng);

    await pumpL10n(
      tester,
      BackupStatusView(
        status: BackupStatus.idle,
        pending: [
          LocalImageFile(
            path: holiday.path,
            name: 'holiday.png',
            sizeBytes: holiday.lengthSync(),
          ),
          LocalImageFile(
            path: cat.path,
            name: 'cat.png',
            sizeBytes: cat.lengthSync(),
          ),
        ],
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(ValueKey(holiday.path)));
    await tester.pumpAndSettle();

    expect(find.byType(LocalFileViewer), findsOneWidget);
    expect(find.text('holiday.png'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(LocalFileViewer),
        matching: find.byType(Image),
      ),
      findsOneWidget,
    );

    await tester.fling(
      find.byType(GalleryZoom).hitTestable(),
      const Offset(-500, 0),
      2000,
    );
    await tester.pumpAndSettle();

    expect(find.text('cat.png'), findsOneWidget);
    expect(find.text('holiday.png'), findsNothing);

    await tester.tap(find.byTooltip('Close preview'));
    await tester.pumpAndSettle();

    expect(find.byType(LocalFileViewer), findsNothing);
    expect(find.text('2 photos not yet secured'), findsOneWidget);
  });

  testWidgets('tapping an oversized preview opens that photo', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpL10n(
      tester,
      locale: AppLocale.de,
      const BackupStatusView(
        status: BackupStatus.idle,
        maxUploadBytes: 25 * 1024 * 1024,
        tooLarge: [
          LocalImageFile(
            path: '/p/collage.jpg',
            name: 'collage.jpg',
            sizeBytes: 30 * 1024 * 1024,
          ),
        ],
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('/p/collage.jpg')));
    await tester.pumpAndSettle();

    expect(find.byType(LocalFileViewer), findsOneWidget);
    expect(find.text('collage.jpg'), findsOneWidget);
    expect(find.byTooltip('Vorschau schließen'), findsOneWidget);

    await tester.tap(find.byTooltip('Vorschau schließen'));
    await tester.pumpAndSettle();

    expect(find.byType(LocalFileViewer), findsNothing);
    expect(find.text('1 Foto ist größer als 25 MB'), findsOneWidget);
  });

  testWidgets('a double tap keeps the large preview open', (tester) async {
    await pumpL10n(
      tester,
      const BackupStatusView(
        status: BackupStatus.idle,
        pending: [
          LocalImageFile(
            path: '/p/holiday.jpg',
            name: 'holiday.jpg',
            sizeBytes: 100,
          ),
        ],
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('/p/holiday.jpg')));
    await tester.pump();
    await tester.pump();
    expect(find.byType(LocalFileViewer), findsOneWidget);

    await tester.tap(find.byType(LocalFileViewer));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byType(LocalFileViewer), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(LocalFileViewer), findsOneWidget);

    await tester.tap(find.byType(GalleryZoom));
    await tester.pumpAndSettle();

    expect(find.byType(LocalFileViewer), findsNothing);
    expect(find.text('1 photo not yet secured'), findsOneWidget);
  });

  testWidgets('appearance card lists three modes and selects Dark', (
    tester,
  ) async {
    await pumpAppearance(tester, preference: AppThemePreference.dark);

    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('Light'), findsOneWidget);
    expect(find.text('Dark'), findsOneWidget);
    expect(find.text('System'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
  });

  testWidgets('tapping Light updates ThemeModeController', (tester) async {
    final locale = LocaleController(prefs: MemoryPrefsStore());
    await locale.setLocale(AppLocale.en);
    final theme = ThemeModeController(prefs: MemoryPrefsStore());
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<LocaleController>.value(value: locale),
          ChangeNotifierProvider<ThemeModeController>.value(value: theme),
        ],
        child: MaterialApp(home: const Scaffold(body: AppearanceCard())),
      ),
    );

    await tester.tap(find.text('Light'));
    await tester.pump();
    expect(theme.preference, AppThemePreference.light);
  });

  testWidgets('language card uses theme surface in dark mode', (tester) async {
    final locale = LocaleController(prefs: MemoryPrefsStore());
    await locale.setLocale(AppLocale.en);
    await tester.pumpWidget(
      ChangeNotifierProvider<LocaleController>.value(
        value: locale,
        child: MaterialApp(
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: ThemeMode.dark,
          home: const Scaffold(body: LanguageCard()),
        ),
      ),
    );

    final card = tester.widget<Card>(find.byType(Card));
    expect(card.color, isNull);
    expect(
      find.byWidgetPredicate(
        (w) => w is Text && w.style?.color == AppTheme.deepNight,
      ),
      findsNothing,
    );
  });

  testWidgets('welcome header is a light card without a dark gradient', (
    tester,
  ) async {
    await pumpL10n(
      tester,
      HomeWelcomeHeader(
        username: 'fox',
        email: 'fox@test.de',
        pendingCount: 0,
        securedCount: 3,
        hasFolders: true,
        now: DateTime(2026, 8, 13, 20),
      ),
    );

    expect(find.text('Good evening'), findsOneWidget);
    expect(find.text('fox'), findsOneWidget);
    expect(
      find.byWidgetPredicate((w) {
        if (w is! DecoratedBox) return false;
        final dec = w.decoration;
        return dec is BoxDecoration && dec.gradient != null;
      }),
      findsNothing,
    );
    final greeting = tester.widget<Text>(find.text('Good evening'));
    expect(greeting.style?.color, isNot(Colors.white));
  });
}

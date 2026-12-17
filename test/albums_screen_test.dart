import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fotoly_mobile/l10n/locale_controller.dart';
import 'package:fotoly_mobile/screens/album_detail_screen.dart';
import 'package:fotoly_mobile/screens/albums_screen.dart';
import 'package:fotoly_mobile/services/album_service.dart';
import 'package:fotoly_mobile/services/auth_service.dart';
import 'package:fotoly_mobile/services/gallery_service.dart';
import 'package:fotoly_mobile/services/pixelfox_api_client.dart';
import 'package:fotoly_mobile/services/storage.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import 'fake_api_http.dart';

Widget stubImage({
  required String url,
  required BoxFit fit,
  int? memCacheWidth,
  int? memCacheHeight,
}) {
  return ColoredBox(color: Colors.grey, child: Text(url, maxLines: 1));
}

Future<void> pumpAlbums(
  WidgetTester tester, {
  required AlbumService albums,
  GalleryService? gallery,
  AuthService? auth,
}) async {
  final locale = LocaleController(prefs: MemoryPrefsStore());
  await locale.setLocale(AppLocale.en);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<LocaleController>.value(value: locale),
        ChangeNotifierProvider<AlbumService>.value(value: albums),
        if (gallery != null)
          ChangeNotifierProvider<GalleryService>.value(value: gallery),
        if (auth != null)
          ChangeNotifierProvider<AuthService>.value(value: auth),
      ],
      child: MaterialApp(home: AlbumsScreen(imageBuilder: stubImage)),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('shows the network error when the album list is unreachable', (
    tester,
  ) async {
    final albums = AlbumService(
      clientProvider: () => PixelfoxApiClient(
        apiKey: 'k',
        httpClient: FakeApiHttp(
          transportError: http.ClientException('offline'),
        ),
      ),
    );
    await pumpAlbums(tester, albums: albums);

    expect(find.text('No connection. Please try again later.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.text('Could not load albums.'), findsNothing);
  });

  testWidgets(
    'keeps albums and snacks the network error when a refresh is offline',
    (tester) async {
      var offline = false;
      final albums = AlbumService(
        clientProvider: () => PixelfoxApiClient(
          apiKey: 'k',
          httpClient: offline
              ? FakeApiHttp(transportError: http.ClientException('offline'))
              : FakeApiHttp(
                  albumsBody:
                      '{"albums":[{"id":7,"title":"Coast","image_count":1}]}',
                ),
        ),
      );
      await pumpAlbums(tester, albums: albums);
      expect(find.text('Coast'), findsOneWidget);

      offline = true;
      await tester.tap(find.byTooltip('Refresh albums'));
      await tester.pumpAndSettle();

      expect(find.text('Coast'), findsOneWidget);
      expect(
        find.text('No connection. Please try again later.'),
        findsOneWidget,
      );
    },
  );

  testWidgets('empty state offers a new album', (tester) async {
    final albums = AlbumService(
      clientProvider: () => PixelfoxApiClient(
        apiKey: 'k',
        httpClient: FakeApiHttp(albumsBody: '{"albums":[]}'),
      ),
    );
    await pumpAlbums(tester, albums: albums);
    expect(find.text('No albums yet'), findsOneWidget);
    expect(find.text('New album'), findsWidgets);
  });

  testWidgets('sorts albums locally and keeps the order on refresh', (
    tester,
  ) async {
    final fake = FakeApiHttp(
      albumsBody: '''
        {"albums":[
          {"id":1,"title":"Zulu","image_count":1,"created_at":"2026-08-01T10:00:00Z","updated_at":"2026-08-05T10:00:00Z"},
          {"id":2,"title":"alpha","image_count":9,"created_at":"2026-08-02T10:00:00Z","updated_at":"2026-10-01T10:00:00Z"},
          {"id":3,"title":"Bravo","image_count":9,"updated_at":"invalid"},
          {"id":4,"title":"Delta","image_count":4,"created_at":"2026-08-03T10:00:00Z","updated_at":"2026-08-04T10:00:00Z"}
        ]}
      ''',
    );
    final requests = <ApiRequestLog>[];
    final albums = AlbumService(
      clientProvider: () => PixelfoxApiClient(
        apiKey: 'k',
        httpClient: fake,
        requestLog: requests,
      ),
    );
    await pumpAlbums(tester, albums: albums);

    Iterable<String> titles() => tester
        .widgetList<ListTile>(find.byType(ListTile))
        .map((tile) => (tile.title! as Text).data!);

    expect(titles(), ['alpha', 'Bravo', 'Delta', 'Zulu']);
    const orders = {
      'Title (Z–A)': ['Zulu', 'Delta', 'Bravo', 'alpha'],
      'Newest albums first': ['Delta', 'alpha', 'Zulu', 'Bravo'],
      'Oldest albums first': ['Zulu', 'alpha', 'Delta', 'Bravo'],
      'Recently updated first': ['alpha', 'Zulu', 'Delta', 'Bravo'],
      'Most photos first': ['alpha', 'Bravo', 'Delta', 'Zulu'],
      'Fewest photos first': ['Zulu', 'Delta', 'alpha', 'Bravo'],
    };
    var selected = 'Title (A–Z)';
    for (final entry in orders.entries) {
      await tester.tap(find.byTooltip('Sort albums'));
      await tester.pumpAndSettle();
      final selectedItem = find.ancestor(
        of: find.text(selected),
        matching: find.byWidgetPredicate((w) => w is CheckedPopupMenuItem),
      );
      expect(tester.widget<CheckedPopupMenuItem>(selectedItem).checked, isTrue);
      await tester.tap(find.text(entry.key));
      await tester.pumpAndSettle();
      expect(titles(), entry.value);
      selected = entry.key;
    }
    expect(requests, hasLength(1));

    await tester.tap(find.byTooltip('Refresh albums'));
    await tester.pumpAndSettle();
    expect(titles(), orders[selected]);
    expect(requests, hasLength(2));
  });

  testWidgets('switches between album list and a two-column grid', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    final fake = FakeApiHttp(
      albumsBody: '''
          {"albums":[
            {"id":1,"title":"Delta","image_count":1},
            {"id":2,"title":"Coast","image_count":2},
            {"id":3,"title":"Alps","image_count":3}
          ]}
        ''',
    );
    final albums = AlbumService(
      clientProvider: () => PixelfoxApiClient(apiKey: 'k', httpClient: fake),
    );
    await pumpAlbums(tester, albums: albums);

    expect(find.byType(ListTile), findsNWidgets(3));
    await tester.tap(find.byTooltip('Show grid view'));
    await tester.pumpAndSettle();

    void expectTwoColumns() {
      final alps = tester.getTopLeft(find.byKey(const ValueKey('album-3')));
      final coast = tester.getTopLeft(find.byKey(const ValueKey('album-2')));
      final delta = tester.getTopLeft(find.byKey(const ValueKey('album-1')));
      expect(coast.dy, alps.dy);
      expect(coast.dx, greaterThan(alps.dx));
      expect(delta.dy, greaterThan(alps.dy));
      expect(delta.dx, alps.dx);
    }

    expectTwoColumns();
    tester.view.physicalSize = const Size(1200, 1000);
    await tester.pumpAndSettle();
    expectTwoColumns();

    await tester.tap(find.byTooltip('Show list view'));
    await tester.pumpAndSettle();
    expect(find.byType(GridView), findsNothing);
    expect(find.byType(ListTile), findsNWidgets(3));
  });

  testWidgets('both album views show the cover and album details mark it', (
    tester,
  ) async {
    final fake = FakeApiHttp(
      profileBody: File(
        'test/fixtures/profile_success.json',
      ).readAsStringSync(),
      albumsBody:
          '{"albums":[{"id":7,"title":"Coast","image_count":2,"is_public":true,"view_url":"/a/coast","cover_image_uuid":"pic","cover_stable_url":"https://example/cover.jpg"}]}',
      imagesBody:
          '{"items":[{"image_uuid":"pic","stable_url":"https://example/pic.jpg"}],"has_more":false}',
    );
    final auth = AuthService(
      secureStore: MemorySecureStore(),
      clientFactory: ({apiKey, accessToken}) => PixelfoxApiClient(
        apiKey: apiKey,
        accessToken: accessToken,
        httpClient: fake,
      ),
    );
    await auth.loginWithApiKey('k');
    final albums = AlbumService(clientProvider: () => auth.client!);
    final gallery = GalleryService(clientProvider: () => auth.client!);
    await pumpAlbums(tester, albums: albums, gallery: gallery, auth: auth);

    expect(find.text('https://example/cover.jpg'), findsOneWidget);
    expect(find.byIcon(Icons.photo_album_outlined), findsNothing);

    await tester.tap(find.byTooltip('Show grid view'));
    await tester.pumpAndSettle();
    expect(find.text('https://example/cover.jpg'), findsOneWidget);
    expect(find.byIcon(Icons.photo_album_outlined), findsNothing);

    await tester.tap(find.text('Coast'));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.star), findsOneWidget);
    expect(find.text('https://example/pic.jpg'), findsOneWidget);
  });

  testWidgets('lists an album and opens its photos', (tester) async {
    final fake = FakeApiHttp(
      profileBody: File(
        'test/fixtures/profile_success.json',
      ).readAsStringSync(),
      albumsBody:
          '{"albums":[{"id":7,"title":"Coast","image_count":2,"is_public":true,"view_url":"/a/coast"}]}',
      imagesBody:
          '{"items":[{"image_uuid":"pic","stable_url":"https://example/pic.jpg"}],"has_more":false}',
    );
    final auth = AuthService(
      secureStore: MemorySecureStore(),
      clientFactory: ({apiKey, accessToken}) => PixelfoxApiClient(
        apiKey: apiKey,
        accessToken: accessToken,
        httpClient: fake,
      ),
    );
    await auth.loginWithApiKey('k');
    final albums = AlbumService(clientProvider: () => auth.client!);
    final gallery = GalleryService(clientProvider: () => auth.client!);
    await pumpAlbums(tester, albums: albums, gallery: gallery, auth: auth);

    expect(find.text('Coast'), findsOneWidget);
    expect(find.textContaining('Public'), findsOneWidget);

    await tester.tap(find.text('Coast'));
    await tester.pumpAndSettle();

    expect(find.byType(AlbumDetailScreen), findsOneWidget);
    expect(find.text('https://example/pic.jpg'), findsOneWidget);
  });

  testWidgets('create sheet adds the album to the list', (tester) async {
    final fake = FakeApiHttp(
      albumsBody: '{"albums":[]}',
      albumWriteStatus: 201,
      albumWriteBody:
          '{"id":3,"title":"Holiday","image_count":0,"is_public":false}',
    );
    final albums = AlbumService(
      clientProvider: () => PixelfoxApiClient(apiKey: 'k', httpClient: fake),
    );
    await pumpAlbums(tester, albums: albums);

    await tester.tap(find.byKey(const Key('albums-create')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Holiday');
    await tester.ensureVisible(find.byKey(const Key('album-save')));
    await tester.tap(find.byKey(const Key('album-save')));
    await tester.pumpAndSettle();

    expect(find.text('Holiday'), findsOneWidget);
    expect(find.text('Album created'), findsOneWidget);
  });

  testWidgets('new album button stays above the system navigation bar', (
    tester,
  ) async {
    const navBar = 48.0;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.viewPadding = const FakeViewPadding(bottom: navBar);
    tester.view.padding = const FakeViewPadding(bottom: navBar);
    addTearDown(tester.view.reset);

    final albums = AlbumService(
      clientProvider: () => PixelfoxApiClient(
        apiKey: 'k',
        httpClient: FakeApiHttp(albumsBody: '{"albums":[]}'),
      ),
    );
    await pumpAlbums(tester, albums: albums);
    await tester.tap(find.byKey(const Key('albums-create')));
    await tester.pumpAndSettle();

    final button = tester.getRect(find.byKey(const Key('album-save')));
    expect(1600 - button.bottom, greaterThanOrEqualTo(navBar));
  });
}

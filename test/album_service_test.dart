import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fotoly_mobile/models/pixelfox_album.dart';
import 'package:fotoly_mobile/services/album_service.dart';
import 'package:fotoly_mobile/services/network_failure.dart';
import 'package:fotoly_mobile/services/pixelfox_api_client.dart';
import 'package:http/http.dart' as http;

import 'fake_api_http.dart';

void main() {
  const created = '''
{"id":1,"title":"Alpha","description":"Tage","image_count":0,"is_public":true,"is_nsfw":false,"share_link":"tok","view_url":"/a/tok","image_sort_order":"asc","has_share_password":true}
''';

  PixelfoxApiClient client(FakeApiHttp fake, List<ApiRequestLog> log) {
    return PixelfoxApiClient(apiKey: 'k', httpClient: fake, requestLog: log);
  }

  test('create, update, and delete keep the local list', () async {
    final fake = FakeApiHttp(
      albumsBody: '{"albums":[{"id":2,"title":"Zebra","image_count":3}]}',
      albumWriteBody: created,
      albumWriteStatus: 201,
    );
    final log = <ApiRequestLog>[];
    final service = AlbumService(clientProvider: () => client(fake, log));

    await service.refresh();
    expect(service.albums.single.title, 'Zebra');

    final made = await service.create(
      const AlbumInput(
        title: 'Alpha',
        description: 'Tage',
        isPublic: true,
        imageSortOrder: PixelfoxAlbum.sortOldest,
        sharePassword: 'secret',
      ),
    );
    expect(made.viewUrl, '/a/tok');
    expect(made.isOldestFirst, isTrue);
    expect(service.albums.map((album) => album.title), ['Alpha', 'Zebra']);
    final createLog = log.singleWhere((entry) => entry.method == 'POST');
    expect(createLog.jsonBody!['title'], 'Alpha');
    expect(createLog.jsonBody!['share_password'], 'secret');
    expect(createLog.jsonBody!['image_sort_order'], 'asc');

    fake.albumWriteStatus = 200;
    fake.albumWriteBody =
        '{"id":1,"title":"Alpha 2","description":"Tage","image_count":0,"is_public":true}';
    await service.update(1, const AlbumInput(title: 'Alpha 2'));
    expect(service.byId(1)?.title, 'Alpha 2');

    fake.albumWriteStatus = 204;
    fake.albumWriteBody = '';
    await service.delete(1);
    expect(service.byId(1), isNull);
    expect(service.albums.single.id, 2);
  });

  test('setImageCount updates one album and preserves its timestamps', () async {
    final fake = FakeApiHttp(
      albumsBody:
          '{"albums":[{"id":4,"title":"Trip","image_count":1,"created_at":"2026-08-01T10:00:00Z","updated_at":"2026-08-02T10:00:00Z"}]}',
    );
    final service = AlbumService(
      clientProvider: () => PixelfoxApiClient(apiKey: 'k', httpClient: fake),
    );
    await service.refresh();
    service.setImageCount(4, 5);
    expect(service.byId(4)?.imageCount, 5);
    expect(service.byId(4)?.createdAt, DateTime.utc(2026, 8, 1, 10));
    expect(service.byId(4)?.updatedAt, DateTime.utc(2026, 8, 2, 10));
  });

  test('refresh and update use the cover from the response', () async {
    final fake = FakeApiHttp(
      albumsBody:
          '{"albums":[{"id":4,"title":"Trip","image_count":1,"cover_image_uuid":"cover-1","cover_stable_url":"https://example/old.jpg"}]}',
      albumWriteStatus: 200,
      albumWriteBody:
          '{"id":4,"title":"Trip 2","image_count":1,"cover_image_uuid":"cover-2","cover_stable_url":"https://example/new.jpg"}',
    );
    final service = AlbumService(
      clientProvider: () => PixelfoxApiClient(apiKey: 'k', httpClient: fake),
    );
    await service.refresh();
    expect(service.byId(4)?.coverImageUuid, 'cover-1');
    expect(service.byId(4)?.coverStableUrl, 'https://example/old.jpg');

    await service.update(4, const AlbumInput(title: 'Trip 2'));
    expect(service.byId(4)?.coverImageUuid, 'cover-2');
    expect(service.byId(4)?.coverStableUrl, 'https://example/new.jpg');
    expect(service.byId(4)?.title, 'Trip 2');
  });

  test('disposal ignores a late album list and closes its client', () async {
    final response = Completer<http.Response>();
    final client = _AlbumListClient(response.future);
    final service = AlbumService(clientProvider: () => client);
    final refresh = service.refresh();
    service.dispose();
    response.complete(
      http.Response('{"albums":[{"id":1,"title":"Trip"}]}', 200),
    );
    await refresh;

    expect(service.albums, isEmpty);
    expect(client.closeCount, 1);
  });

  test(
    'transport failure before the first load is an unreachable network error',
    () async {
      final client = _ClosingAlbumClient(
        FakeApiHttp(transportError: http.ClientException('offline')),
      );
      final service = AlbumService(clientProvider: () => client);

      await service.refresh();

      expect(service.loaded, isFalse);
      expect(service.loading, isFalse);
      expect(service.albums, isEmpty);
      expect(service.error, NetworkErrorCodes.unreachable);
      expect(service.snackMessage, isNull);
      expect(client.closeCount, 1);
    },
  );

  testWidgets(
    'a hung album list times out as unreachable and closes the client once',
    (tester) async {
      final hung = Completer<http.Response>();
      final client = _AlbumListClient(hung.future);
      final service = AlbumService(clientProvider: () => client);
      final pending = service.refresh();
      await tester.pump(kReachabilityTimeout);
      await tester.pump();

      expect(service.loaded, isFalse);
      expect(service.loading, isFalse);
      expect(service.albums, isEmpty);
      expect(service.error, NetworkErrorCodes.unreachable);
      expect(service.snackMessage, isNull);
      expect(client.closeCount, 1);

      hung.complete(http.Response('{"albums":[{"id":9,"title":"Late"}]}', 200));
      await pending;
      expect(service.albums, isEmpty);
      expect(service.error, NetworkErrorCodes.unreachable);
      expect(client.closeCount, 1);
    },
  );

  test(
    'transport failure after a load keeps albums and sets the network snack',
    () async {
      var offline = false;
      final service = AlbumService(
        clientProvider: () => PixelfoxApiClient(
          apiKey: 'k',
          httpClient: offline
              ? FakeApiHttp(transportError: http.ClientException('offline'))
              : FakeApiHttp(
                  albumsBody:
                      '{"albums":[{"id":2,"title":"Zebra","image_count":3}]}',
                ),
        ),
      );

      await service.refresh();
      offline = true;
      await service.refresh();

      expect(service.loaded, isTrue);
      expect(service.loading, isFalse);
      expect(service.albums.single.title, 'Zebra');
      expect(service.error, isNull);
      expect(service.snackMessage, NetworkErrorCodes.unreachable);
    },
  );

  test(
    'an album API error after a load keeps albums and snacks the server message',
    () async {
      var fail = false;
      final service = AlbumService(
        clientProvider: () => PixelfoxApiClient(
          apiKey: 'k',
          httpClient: fail
              ? FakeApiHttp(albumsStatus: 500, albumsBody: '{}')
              : FakeApiHttp(
                  albumsBody:
                      '{"albums":[{"id":2,"title":"Zebra","image_count":3}]}',
                ),
        ),
      );

      await service.refresh();
      fail = true;
      await service.refresh();

      expect(service.loaded, isTrue);
      expect(service.albums.single.title, 'Zebra');
      expect(service.error, isNull);
      expect(service.snackMessage, 'Could not load albums');
    },
  );

  test('an album API error stays the server message', () async {
    final service = AlbumService(
      clientProvider: () => PixelfoxApiClient(
        apiKey: 'k',
        httpClient: FakeApiHttp(albumsStatus: 500, albumsBody: '{}'),
      ),
    );

    await service.refresh();

    expect(service.loaded, isFalse);
    expect(service.error, 'Could not load albums');
    expect(service.snackMessage, isNull);
  });
}

class _AlbumListClient extends PixelfoxApiClient {
  _AlbumListClient(Future<http.Response> response)
    : super(apiKey: 'k', httpClient: _HeldAlbumListHttp(response));

  int closeCount = 0;

  @override
  void close() {
    closeCount++;
    super.close();
  }
}

class _ClosingAlbumClient extends PixelfoxApiClient {
  _ClosingAlbumClient(FakeApiHttp httpClient)
    : super(apiKey: 'k', httpClient: httpClient);

  int closeCount = 0;

  @override
  void close() {
    closeCount++;
    super.close();
  }
}

class _HeldAlbumListHttp extends FakeApiHttp {
  _HeldAlbumListHttp(this.response);

  final Future<http.Response> response;

  @override
  Future<http.Response> get(Uri url, {Map<String, String>? headers}) =>
      response;
}

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/api_config.dart';
import '../config/app_brand.dart';
import '../models/album_sharing.dart';
import '../models/google_play_subscription.dart';
import '../models/pixelfox_album.dart';
import '../models/pixelfox_image.dart';
import '../models/upload_result.dart';
import '../models/upload_session.dart';
import '../models/user_profile.dart';

/// Thrown when the API returns a non-success status.
class PixelfoxApiException implements Exception {
  PixelfoxApiException(this.message, {this.statusCode, this.body});

  final String message;
  final int? statusCode;
  final String? body;

  @override
  String toString() =>
      'PixelfoxApiException($statusCode): $message${body != null ? ' — $body' : ''}';
}

/// Username matched more than one active account. Invite again with [candidates].
class AlbumMemberAmbiguousException extends PixelfoxApiException {
  AlbumMemberAmbiguousException({
    required this.candidates,
    required String message,
    super.statusCode,
    super.body,
  }) : super(message);

  final List<AlbumMemberCandidate> candidates;
}

/// Low-level request recorder for tests (captures session body + upload auth).
class ApiRequestLog {
  ApiRequestLog({
    required this.method,
    required this.url,
    this.headers = const {},
    this.jsonBody,
    this.multipartFilename,
    this.multipartByteLength,
  });

  final String method;
  final String url;
  final Map<String, String> headers;
  final Map<String, dynamic>? jsonBody;
  final String? multipartFilename;
  final int? multipartByteLength;
}

/// Injectable HTTP so unit tests drive the real client with a fake network.
abstract class ApiHttp {
  Future<http.Response> get(Uri url, {Map<String, String>? headers});

  Future<http.Response> post(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Encoding? encoding,
  });

  Future<http.Response> patch(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Encoding? encoding,
  });

  Future<http.Response> put(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Encoding? encoding,
  });

  Future<http.Response> delete(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Encoding? encoding,
  });

  Future<http.StreamedResponse> send(http.BaseRequest request);
}

class DefaultApiHttp implements ApiHttp {
  DefaultApiHttp([http.Client? client]) : _client = client ?? http.Client();

  final http.Client _client;
  var _closed = false;

  void close() {
    if (_closed) return;
    _closed = true;
    _client.close();
  }

  @override
  Future<http.Response> get(Uri url, {Map<String, String>? headers}) =>
      _client.get(url, headers: headers);

  @override
  Future<http.Response> post(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Encoding? encoding,
  }) => _client.post(url, headers: headers, body: body, encoding: encoding);

  @override
  Future<http.Response> patch(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Encoding? encoding,
  }) => _client.patch(url, headers: headers, body: body, encoding: encoding);

  @override
  Future<http.Response> put(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Encoding? encoding,
  }) => _client.put(url, headers: headers, body: body, encoding: encoding);

  @override
  Future<http.Response> delete(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Encoding? encoding,
  }) => _client.delete(url, headers: headers, body: body, encoding: encoding);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _client.send(request);
}

class AuthProviderInfo {
  const AuthProviderInfo({required this.id, required this.name});

  final String id;
  final String name;

  factory AuthProviderInfo.fromJson(Map<String, dynamic> json) {
    return AuthProviderInfo(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
    );
  }
}

class AuthSession {
  const AuthSession({required this.token, required this.user});

  final String token;
  final UserProfile user;

  factory AuthSession.fromJson(Map<String, dynamic> json) {
    return AuthSession(
      token: json['token'] as String? ?? '',
      user: UserProfile.fromJson(json['user'] as Map<String, dynamic>),
    );
  }
}

/// Pixelfox Public API v1 client.
///
/// Auth: `X-API-Key` or `Authorization: Bearer pxls_…`.
class PixelfoxApiClient {
  PixelfoxApiClient({
    this.apiKey,
    this.accessToken,
    ApiHttp? httpClient,
    String? baseUrl,
    this._requestLog,
  }) : baseUrl = baseUrl ?? ApiConfig.baseUrl,
       _ownsHttp = httpClient == null,
       _http = httpClient ?? DefaultApiHttp();

  final String? apiKey;
  final String? accessToken;
  final String baseUrl;
  final bool _ownsHttp;
  final ApiHttp _http;
  final List<ApiRequestLog>? _requestLog;

  /// Closes the HTTP client this instance created. Injected clients are left
  /// open because callers reuse them.
  void close() {
    final transport = _http;
    if (_ownsHttp && transport is DefaultApiHttp) transport.close();
  }

  String get _apiRoot => '$baseUrl${ApiConfig.apiPrefix}';

  Map<String, String> get _jsonHeaders => {'Accept': 'application/json'};

  Map<String, String> get _authHeaders {
    final headers = Map<String, String>.from(_jsonHeaders);
    final session = accessToken?.trim();
    if (session != null && session.isNotEmpty) {
      headers['Authorization'] = 'Bearer $session';
      return headers;
    }
    final key = apiKey?.trim();
    if (key != null && key.isNotEmpty) {
      headers[ApiConfig.apiKeyHeader] = key;
    }
    return headers;
  }

  Future<List<AuthProviderInfo>> listAuthProviders() async {
    final uri = Uri.parse('$_apiRoot/auth/providers');
    _log(
      ApiRequestLog(method: 'GET', url: uri.toString(), headers: _jsonHeaders),
    );
    final response = await _http.get(uri, headers: _jsonHeaders);
    if (response.statusCode != 200) {
      throw PixelfoxApiException(
        'Could not load login providers',
        statusCode: response.statusCode,
        body: response.body,
      );
    }
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final items = json['providers'] as List<dynamic>? ?? const [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(AuthProviderInfo.fromJson)
        .where((p) => p.id.isNotEmpty)
        .toList();
  }

  Future<AuthSession> loginWithPassword({
    required String email,
    required String password,
  }) async {
    return _postAuthSession(
      Uri.parse('$_apiRoot/auth/login'),
      {'email': email, 'password': password},
      invalidMessage: 'Invalid email or password',
    );
  }

  Future<String> register({
    required String username,
    required String email,
    required String password,
  }) async {
    final uri = Uri.parse(ApiConfig.authRegisterUrl());
    final body = {'username': username, 'email': email, 'password': password};
    final headers = {..._jsonHeaders, 'Content-Type': 'application/json'};
    _log(
      ApiRequestLog(
        method: 'POST',
        url: uri.toString(),
        headers: headers,
        jsonBody: body,
      ),
    );
    final response = await _http.post(
      uri,
      headers: headers,
      body: jsonEncode(body),
    );
    if (response.statusCode != 201) {
      throw PixelfoxApiException(
        _apiErrorMessage(response.body, 'Registration failed'),
        statusCode: response.statusCode,
        body: response.body,
      );
    }
    try {
      final json = jsonDecode(response.body);
      if (json is Map<String, dynamic>) {
        final returned = (json['email'] as String?)?.trim() ?? '';
        if (returned.isNotEmpty) return returned;
      }
    } catch (_) {}
    return email;
  }

  Future<AuthSession> exchangeAuthCode(String code) async {
    return _postAuthSession(Uri.parse('$_apiRoot/auth/token'), {
      'code': code,
    }, invalidMessage: 'Social login failed');
  }

  Future<void> logoutSession() async {
    final uri = Uri.parse('$_apiRoot/auth/logout');
    _log(
      ApiRequestLog(method: 'POST', url: uri.toString(), headers: _authHeaders),
    );
    final response = await _http.post(uri, headers: _authHeaders);
    if (response.statusCode == 204 || response.statusCode == 200) {
      return;
    }
    if (response.statusCode == 401) {
      return;
    }
    throw PixelfoxApiException(
      'Logout failed',
      statusCode: response.statusCode,
      body: response.body,
    );
  }

  /// One-time website login. The app token stays in the request headers.
  Future<Uri> createWebHandoff({String next = '/pricing'}) async {
    final uri = Uri.parse(ApiConfig.authWebHandoffUrl());
    final body = <String, dynamic>{'next': next};
    final headers = {..._authHeaders, 'Content-Type': 'application/json'};
    _log(
      ApiRequestLog(
        method: 'POST',
        url: uri.toString(),
        headers: headers,
        jsonBody: body,
      ),
    );

    final response = await _http.post(
      uri,
      headers: headers,
      body: jsonEncode(body),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw PixelfoxApiException(
        'Could not create web handoff',
        statusCode: response.statusCode,
      );
    }
    final handoff = _absoluteHttpUri(response.body);
    if (handoff == null) {
      throw PixelfoxApiException(
        'Web handoff response is missing a url',
        statusCode: response.statusCode,
      );
    }
    return handoff;
  }

  /// Reads `url` from a handoff body. Rejects anything that is not an
  /// absolute http(s) URI, and never echoes the payload (it may contain
  /// a credential).
  Uri? _absoluteHttpUri(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final value = decoded['url'];
      if (value is! String) return null;
      final parsed = Uri.tryParse(value.trim());
      if (parsed == null || !parsed.hasScheme || parsed.host.isEmpty) {
        return null;
      }
      final scheme = parsed.scheme.toLowerCase();
      if (scheme != 'http' && scheme != 'https') return null;
      return parsed;
    } catch (_) {
      return null;
    }
  }

  Uri oauthStartUri(String provider) {
    return Uri.parse(
      '$_apiRoot/auth/$provider/start',
    ).replace(queryParameters: {'redirect_uri': ApiConfig.appRedirectUri});
  }

  Future<AuthSession> _postAuthSession(
    Uri uri,
    Map<String, dynamic> body, {
    required String invalidMessage,
  }) async {
    final headers = {..._jsonHeaders, 'Content-Type': 'application/json'};
    _log(
      ApiRequestLog(
        method: 'POST',
        url: uri.toString(),
        headers: headers,
        jsonBody: body,
      ),
    );
    final response = await _http.post(
      uri,
      headers: headers,
      body: jsonEncode(body),
    );
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw PixelfoxApiException(
        _apiErrorMessage(response.body, invalidMessage),
        statusCode: response.statusCode,
        body: response.body,
      );
    }
    if (response.statusCode != 200) {
      throw PixelfoxApiException(
        _apiErrorMessage(response.body, 'Login failed'),
        statusCode: response.statusCode,
        body: response.body,
      );
    }
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final session = AuthSession.fromJson(json);
    if (session.token.trim().isEmpty) {
      throw PixelfoxApiException('Login failed: missing session token');
    }
    return session;
  }

  String _apiErrorMessage(String body, String fallback) {
    try {
      final json = jsonDecode(body);
      if (json is Map<String, dynamic>) {
        final message = json['message'] as String?;
        if (message != null && message.trim().isNotEmpty) {
          return message;
        }
      }
    } catch (_) {}
    return fallback;
  }

  /// Validates the key by loading the user profile.
  Future<UserProfile> getProfile() async {
    final uri = Uri.parse('$_apiRoot/user/profile');
    _log(
      ApiRequestLog(method: 'GET', url: uri.toString(), headers: _authHeaders),
    );
    final response = await _http.get(uri, headers: _authHeaders);
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw PixelfoxApiException(
        accessToken != null && accessToken!.trim().isNotEmpty
            ? 'Session expired — please sign in again'
            : 'Invalid API key — check the key in your ${AppBrand.current.displayName} settings',
        statusCode: response.statusCode,
        body: response.body,
      );
    }
    if (response.statusCode != 200) {
      throw PixelfoxApiException(
        'Could not load profile',
        statusCode: response.statusCode,
        body: response.body,
      );
    }
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    return UserProfile.fromJson(json);
  }

  /// Lists the authenticated user’s albums.
  Future<List<PixelfoxAlbum>> listAlbums() async {
    final uri = Uri.parse('$_apiRoot/albums');
    _log(
      ApiRequestLog(method: 'GET', url: uri.toString(), headers: _authHeaders),
    );
    final response = await _http.get(uri, headers: _authHeaders);
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw PixelfoxApiException(
        'Invalid API key — check the key in your ${AppBrand.current.displayName} settings',
        statusCode: response.statusCode,
        body: response.body,
      );
    }
    if (response.statusCode != 200) {
      throw PixelfoxApiException(
        'Could not load albums',
        statusCode: response.statusCode,
        body: response.body,
      );
    }
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final list = json['albums'] as List<dynamic>? ?? const [];
    return list
        .whereType<Map>()
        .map((e) => PixelfoxAlbum.fromJson(Map<String, dynamic>.from(e)))
        .toList()
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
  }

  /// Lists account images with optional cursor paging.
  ///
  /// [albumId] restricts the page to one owned album. Omit [sort] for newest
  /// first; `asc` is oldest first. The album's own sort applies on the public
  /// album page.
  Future<PixelfoxImagePage> listImages({
    int limit = 50,
    String? cursor,
    int? albumId,
    String? sort,
  }) async {
    final uri = Uri.parse('$_apiRoot/images').replace(
      queryParameters: {
        'limit': '$limit',
        if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
        if (albumId != null) 'album_id': '$albumId',
        if (sort != null && sort.isNotEmpty) 'sort': sort,
      },
    );
    _log(
      ApiRequestLog(method: 'GET', url: uri.toString(), headers: _authHeaders),
    );
    final response = await _http.get(uri, headers: _authHeaders);
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw PixelfoxApiException(
        'Invalid API key — check the key in your ${AppBrand.current.displayName} settings',
        statusCode: response.statusCode,
        body: response.body,
      );
    }
    if (response.statusCode != 200) {
      throw PixelfoxApiException(
        'Could not load images',
        statusCode: response.statusCode,
        body: response.body,
      );
    }
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    return PixelfoxImagePage.fromJson(json);
  }

  /// Creates an upload session. Prefer [originalOnly] for simple backups.
  Future<UploadSession> createUploadSession({
    required int fileSize,
    bool originalOnly = true,
    int? albumId,
    bool? isNsfw,
  }) async {
    final uri = Uri.parse('$_apiRoot/upload/sessions');
    final body = <String, dynamic>{
      'file_size': fileSize,
      if (originalOnly) 'processing': {'profile': 'original_only'},
      'album_id': ?albumId,
      'is_nsfw': ?isNsfw,
    };

    final headers = {..._authHeaders, 'Content-Type': 'application/json'};
    _log(
      ApiRequestLog(
        method: 'POST',
        url: uri.toString(),
        headers: headers,
        jsonBody: body,
      ),
    );

    final response = await _http.post(
      uri,
      headers: headers,
      body: jsonEncode(body),
    );

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw PixelfoxApiException(
        'Could not create upload session',
        statusCode: response.statusCode,
        body: response.body,
      );
    }
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    return UploadSession.fromJson(json);
  }

  /// Multipart upload to the session [uploadUrl] using the session token.
  Future<UploadResult> uploadFile({
    required UploadSession session,
    required String filename,
    required List<int> bytes,
    String fieldName = 'file',
  }) {
    return _sendMultipart(
      session: session,
      filename: filename,
      length: bytes.length,
      file: http.MultipartFile.fromBytes(fieldName, bytes, filename: filename),
    );
  }

  /// Session + multipart. [openRead] is subscribed only while the body is sent,
  /// so the image does not have to sit in a [List] first.
  Future<UploadResult> uploadImageStream({
    required String filename,
    required int length,
    required Stream<List<int>> Function() openRead,
    bool originalOnly = true,
    int? albumId,
    bool? isNsfw,
    String fieldName = 'file',
  }) async {
    final session = await createUploadSession(
      fileSize: length,
      originalOnly: originalOnly,
      albumId: albumId,
      isNsfw: isNsfw,
    );
    return _sendMultipart(
      session: session,
      filename: filename,
      length: length,
      file: http.MultipartFile(
        fieldName,
        openRead(),
        length,
        filename: filename,
      ),
    );
  }

  Future<UploadResult> _sendMultipart({
    required UploadSession session,
    required String filename,
    required int length,
    required http.MultipartFile file,
  }) async {
    if (session.maxBytes > 0 && length > session.maxBytes) {
      throw PixelfoxApiException(
        'File exceeds session max_bytes (${session.maxBytes})',
      );
    }

    final uri = Uri.parse(session.uploadUrl);
    final request = http.MultipartRequest('POST', uri);
    request.headers['Authorization'] = 'Bearer ${session.token}';
    request.headers['Accept'] = 'application/json';
    request.files.add(file);

    _log(
      ApiRequestLog(
        method: 'POST',
        url: uri.toString(),
        headers: Map<String, String>.from(request.headers),
        multipartFilename: filename,
        multipartByteLength: length,
      ),
    );

    final streamed = await _http.send(request);
    final response = await http.Response.fromStream(streamed);

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw PixelfoxApiException(
        'Upload failed',
        statusCode: response.statusCode,
        body: response.body,
      );
    }
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    return UploadResult.fromJson(json);
  }

  /// Full flow: session + multipart for one image.
  Future<UploadResult> uploadImageBytes({
    required String filename,
    required List<int> bytes,
    bool originalOnly = true,
    int? albumId,
    bool? isNsfw,
  }) async {
    final session = await createUploadSession(
      fileSize: bytes.length,
      originalOnly: originalOnly,
      albumId: albumId,
      isNsfw: isNsfw,
    );
    return uploadFile(session: session, filename: filename, bytes: bytes);
  }

  /// Creates an album. Returns the summary from HTTP 201.
  Future<PixelfoxAlbum> createAlbum(AlbumInput input) async {
    final response = await _sendJson(
      'POST',
      Uri.parse('$_apiRoot/albums'),
      input.toJson(),
    );
    return _readAlbum(response, 'Could not create album');
  }

  /// Updates album metadata. Omitted [AlbumInput.sharePassword] is left as-is.
  Future<PixelfoxAlbum> updateAlbum(int id, AlbumInput input) async {
    final response = await _sendJson(
      'PATCH',
      Uri.parse('$_apiRoot/albums/$id'),
      input.toJson(),
    );
    return _readAlbum(response, 'Could not update album');
  }

  /// Deletes an album. Images stay in the library.
  Future<void> deleteAlbum(int id) async {
    final response = await _sendJson(
      'DELETE',
      Uri.parse('$_apiRoot/albums/$id'),
    );
    _ensureSuccess(response, 'Could not delete album');
  }

  /// Assigns owned images to an album. Unknown images fail the whole request.
  Future<AlbumImageAssignResult> addImagesToAlbum(
    int id,
    List<String> imageUuids,
  ) async {
    final response = await _sendJson(
      'POST',
      Uri.parse('$_apiRoot/albums/$id/images'),
      {'image_uuids': imageUuids},
    );
    _ensureSuccess(response, 'Could not add images to album');
    final decoded = jsonDecode(response.body);
    if (decoded is! Map) {
      throw PixelfoxApiException(
        'Could not add images to album',
        statusCode: response.statusCode,
        body: response.body,
      );
    }
    return AlbumImageAssignResult.fromJson(Map<String, dynamic>.from(decoded));
  }

  /// Removes one image from an album. The library image stays.
  Future<void> removeImageFromAlbum(int id, String imageUuid) async {
    final response = await _sendJson(
      'DELETE',
      Uri.parse('$_apiRoot/albums/$id/images/$imageUuid'),
    );
    _ensureSuccess(response, 'Could not remove image from album');
  }

  /// Sets the cover to an image already in the album.
  /// An empty [imageUuid] clears the cover.
  Future<PixelfoxAlbum> setAlbumCover(
    int id, {
    required String imageUuid,
  }) async {
    final response = await _sendJson(
      'PUT',
      Uri.parse('$_apiRoot/albums/$id/cover'),
      {'image_uuid': imageUuid},
    );
    return _readAlbum(response, 'Could not update album cover');
  }

  /// Active members of an album owned by the caller.
  Future<List<AlbumMember>> listAlbumMembers(int albumId) async {
    final json = await _getJson(
      Uri.parse('$_apiRoot/albums/$albumId/members'),
      'Could not load album members',
    );
    return _memberList(json['members']);
  }

  /// Invites by [username], by a complete [email], or, after an ambiguous
  /// name match, by [userId]. Exactly one of the three must be set.
  Future<AlbumMemberInvite> inviteAlbumMember(
    int albumId, {
    int? userId,
    String? username,
    String? email,
  }) async {
    final selected = <Object?>[
      userId,
      username,
      email,
    ].where((value) => value != null).length;
    if (selected != 1) {
      throw ArgumentError('provide exactly one of userId, username, or email');
    }
    final Map<String, Object> body;
    if (userId != null) {
      body = {'user_id': userId};
    } else if (username != null) {
      body = {'username': username};
    } else {
      body = {'email': email!};
    }
    final response = await _sendJson(
      'POST',
      Uri.parse('$_apiRoot/albums/$albumId/members'),
      body,
    );
    if (response.statusCode == 409) {
      final candidates = albumMemberCandidatesFromBody(response.body);
      if (candidates.isNotEmpty) {
        throw AlbumMemberAmbiguousException(
          candidates: candidates,
          message:
              _serverMessage(response.body) ??
              'username matches more than one active user',
          statusCode: response.statusCode,
          body: response.body,
        );
      }
    }
    _ensureSuccess(response, 'Could not invite album member');
    return AlbumMemberInvite.fromJson(
      _readMap(response, 'Could not invite album member'),
    );
  }

  /// Removes one member grant. The album itself stays.
  Future<void> removeAlbumMember(int albumId, int userId) async {
    final response = await _sendJson(
      'DELETE',
      Uri.parse('$_apiRoot/albums/$albumId/members/$userId'),
    );
    _ensureSuccess(response, 'Could not remove album member');
  }

  /// Private categories of the caller plus public categories.
  Future<List<AlbumCategory>> listAlbumCategories() async {
    final json = await _getJson(
      Uri.parse('$_apiRoot/album-categories'),
      'Could not load album categories',
    );
    return _categoryList(json['categories']);
  }

  /// Creates a private category. The API rejects public categories.
  Future<AlbumCategory> createAlbumCategory(String name) async {
    final response = await _sendJson(
      'POST',
      Uri.parse('$_apiRoot/album-categories'),
      {'name': name},
    );
    _ensureSuccess(response, 'Could not create album category');
    final category = AlbumCategory.tryFromJson(
      _readMap(response, 'Could not create album category'),
    );
    if (category == null) {
      throw PixelfoxApiException(
        'Could not create album category',
        statusCode: response.statusCode,
        body: response.body,
      );
    }
    return category;
  }

  /// Replaces the full category set. Both lists are required and may be empty.
  Future<List<AlbumCategory>> setAlbumCategories(
    int albumId, {
    required List<int> privateCategoryIds,
    required List<int> publicCategoryIds,
  }) async {
    final response = await _sendJson(
      'PUT',
      Uri.parse('$_apiRoot/albums/$albumId/categories'),
      {
        'private_category_ids': privateCategoryIds,
        'public_category_ids': publicCategoryIds,
      },
    );
    _ensureSuccess(response, 'Could not update album categories');
    final json = _readMap(response, 'Could not update album categories');
    return _categoryList(json['categories']);
  }

  Future<GooglePlayCatalog> getGooglePlayCatalog() async {
    final json = await _getJson(
      Uri.parse(ApiConfig.googlePlayCatalogUrl(root: _apiRoot)),
      'Could not load Google Play subscriptions',
    );
    return GooglePlayCatalog.fromJson(json);
  }

  Future<GooglePlayCheckout> beginGooglePlayCheckout(
    GooglePlayProduct product, {
    String? replacementId,
  }) async {
    const fallback = 'Could not reserve Google Play checkout';
    final response = await _sendJson(
      'POST',
      Uri.parse(ApiConfig.googlePlayCheckoutUrl(root: _apiRoot)),
      {
        'product_id': product.productId,
        'base_plan_id': product.basePlanId,
        'replacement_id': ?replacementId,
      },
    );
    _ensureSuccess(response, fallback);
    return GooglePlayCheckout.fromJson(_readMap(response, fallback));
  }

  Future<void> releaseGooglePlayCheckout(String id) async {
    final response = await _sendJson(
      'DELETE',
      Uri.parse(ApiConfig.googlePlayCheckoutUrl(root: _apiRoot, id: id)),
      null,
    );
    _ensureSuccess(response, 'Could not release Google Play checkout');
  }

  Future<GooglePlayPurchaseStatus> verifyGooglePlayPurchase(
    String token,
  ) async {
    // Purchase tokens must stay out of request logs and exceptions.
    final response = await _http.post(
      Uri.parse(ApiConfig.googlePlayVerifyUrl(root: _apiRoot)),
      headers: {..._authHeaders, 'Content-Type': 'application/json'},
      body: jsonEncode({'purchase_token': token}),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw PixelfoxApiException(
        'Could not verify Google Play purchase',
        statusCode: response.statusCode,
      );
    }
    final json = _readMap(response, 'Could not verify Google Play purchase');
    return GooglePlayPurchaseStatus.values.byName(json['status'] as String);
  }

  Future<Map<String, dynamic>> _getJson(Uri uri, String fallback) async {
    _log(
      ApiRequestLog(method: 'GET', url: uri.toString(), headers: _authHeaders),
    );
    final response = await _http.get(uri, headers: _authHeaders);
    _ensureSuccess(response, fallback);
    return _readMap(response, fallback);
  }

  Map<String, dynamic> _readMap(http.Response response, String fallback) {
    final decoded = jsonDecode(response.body);
    if (decoded is! Map) {
      throw PixelfoxApiException(
        fallback,
        statusCode: response.statusCode,
        body: response.body,
      );
    }
    return Map<String, dynamic>.from(decoded);
  }

  List<AlbumMember> _memberList(Object? raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((entry) => AlbumMember.fromJson(Map<String, dynamic>.from(entry)))
        .toList();
  }

  List<AlbumCategory> _categoryList(Object? raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map(
          (entry) =>
              AlbumCategory.tryFromJson(Map<String, dynamic>.from(entry)),
        )
        .whereType<AlbumCategory>()
        .toList();
  }

  Future<http.Response> _sendJson(
    String method,
    Uri uri, [
    Map<String, dynamic>? jsonBody,
  ]) async {
    final headers = {
      ..._authHeaders,
      if (jsonBody != null) 'Content-Type': 'application/json',
    };
    final encoded = jsonBody == null ? null : jsonEncode(jsonBody);
    _log(
      ApiRequestLog(
        method: method,
        url: uri.toString(),
        headers: headers,
        jsonBody: jsonBody,
      ),
    );
    switch (method) {
      case 'POST':
        return _http.post(uri, headers: headers, body: encoded);
      case 'PATCH':
        return _http.patch(uri, headers: headers, body: encoded);
      case 'PUT':
        return _http.put(uri, headers: headers, body: encoded);
      case 'DELETE':
        return _http.delete(uri, headers: headers, body: encoded);
      default:
        throw ArgumentError.value(method, 'method');
    }
  }

  PixelfoxAlbum _readAlbum(http.Response response, String fallback) {
    _ensureSuccess(response, fallback);
    final decoded = jsonDecode(response.body);
    if (decoded is! Map) {
      throw PixelfoxApiException(
        fallback,
        statusCode: response.statusCode,
        body: response.body,
      );
    }
    return PixelfoxAlbum.fromJson(Map<String, dynamic>.from(decoded));
  }

  void _ensureSuccess(http.Response response, String fallback) {
    if (response.statusCode >= 200 && response.statusCode < 300) return;
    throw PixelfoxApiException(
      _serverMessage(response.body) ?? fallback,
      statusCode: response.statusCode,
      body: response.body,
    );
  }

  String? _serverMessage(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        final message = decoded['message'];
        if (message is String && message.trim().isNotEmpty) {
          return message.trim();
        }
      }
    } catch (_) {}
    return null;
  }

  /// Whether the image resource still exists for this account.
  ///
  /// Returns `true` on HTTP 200, `false` on 404.
  /// Throws [PixelfoxApiException] for auth failures and other errors
  /// (caller must not treat those as “missing”).
  Future<bool> imageExists(String imageUuid) async {
    final uri = Uri.parse('$_apiRoot/images/$imageUuid');
    _log(
      ApiRequestLog(method: 'GET', url: uri.toString(), headers: _authHeaders),
    );
    final response = await _http.get(uri, headers: _authHeaders);
    if (response.statusCode == 200) return true;
    if (response.statusCode == 404) return false;
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw PixelfoxApiException(
        'Invalid API key — check the key in your ${AppBrand.current.displayName} settings',
        statusCode: response.statusCode,
        body: response.body,
      );
    }
    throw PixelfoxApiException(
      'Could not verify image',
      statusCode: response.statusCode,
      body: response.body,
    );
  }

  void _log(ApiRequestLog entry) => _requestLog?.add(entry);
}

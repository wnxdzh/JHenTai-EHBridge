/// Complete direct LAN REST client for EH-Bridge (zero Docker changes required)
/// (AI-assisted extension for jiangtian616/JHenTai, Apache-2.0).
import 'package:dio/dio.dart';
import 'package:jhentai/src/setting/eh_bridge_setting.dart';
import 'package:url_launcher/url_launcher.dart';

class EhBridgeApiException implements Exception {
  final String message;

  EhBridgeApiException(this.message);

  @override
  String toString() => message;
}

class EhBridgeRequest {
  late final Dio _dio;

  EhBridgeRequest() {
    _dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 90),
        sendTimeout: const Duration(seconds: 20),
        validateStatus: (status) => status != null && status < 600,
      ),
    );
  }

  Map<String, String> _headers({String? overrideToken}) {
    final String token = (overrideToken ?? ehBridgeSetting.apiToken.value).trim();
    final Map<String, String> h = {'Content-Type': 'application/json'};
    if (token.isNotEmpty) {
      h['X-API-Key'] = token;
    }
    return h;
  }

  String _normalizeBase(String? overrideBaseUrl) {
    String raw = (overrideBaseUrl ?? ehBridgeSetting.normalizedServerUrl).trim();
    if (raw.isEmpty) {
      throw EhBridgeApiException('请先填写 EH-Bridge 局域网地址');
    }
    if (!raw.startsWith('http://') && !raw.startsWith('https://')) {
      raw = 'http://$raw';
    }
    while (raw.endsWith('/')) {
      raw = raw.substring(0, raw.length - 1);
    }
    return raw;
  }

  String coverUrl(int gid) {
    final String base = ehBridgeSetting.normalizedServerUrl;
    if (base.isEmpty || gid <= 0) return '';
    return '$base/api/cover/$gid';
  }

  String resolveUrl(String relativeOrFull) {
    if (relativeOrFull.startsWith('http://') || relativeOrFull.startsWith('https://')) {
      return relativeOrFull;
    }
    final String base = ehBridgeSetting.normalizedServerUrl;
    if (base.isEmpty) return relativeOrFull;
    final String path = relativeOrFull.startsWith('/') ? relativeOrFull : '/$relativeOrFull';
    return '$base$path';
  }

  Map<String, dynamic> _parseBody(Response<dynamic> resp) {
    final dynamic data = resp.data;
    if (resp.statusCode != null && resp.statusCode! >= 200 && resp.statusCode! < 300) {
      if (data is Map<String, dynamic>) return data;
      if (data is Map) return Map<String, dynamic>.from(data);
      return {'ok': true};
    }
    if (data is Map && data['detail'] != null) {
      throw EhBridgeApiException(data['detail'].toString());
    }
    throw EhBridgeApiException('服务器返回 HTTP ${resp.statusCode ?? "未知"}');
  }

  Future<Map<String, dynamic>> _get(String path, {String? baseUrl, String? apiToken}) async {
    final String base = _normalizeBase(baseUrl);
    try {
      final Response<dynamic> resp = await _dio.get(
        '$base$path',
        options: Options(headers: _headers(overrideToken: apiToken)),
      );
      return _parseBody(resp);
    } on EhBridgeApiException {
      rethrow;
    } on DioException catch (e) {
      throw EhBridgeApiException('连接 EH-Bridge 失败：${e.message ?? e.type.name}');
    }
  }

  Future<Map<String, dynamic>> _post(String path, {Object? data}) async {
    final String base = _normalizeBase(null);
    try {
      final Response<dynamic> resp = await _dio.post(
        '$base$path',
        data: data,
        options: Options(headers: _headers()),
      );
      return _parseBody(resp);
    } on EhBridgeApiException {
      rethrow;
    } on DioException catch (e) {
      throw EhBridgeApiException('请求失败：${e.message ?? e.type.name}');
    }
  }

  Future<Map<String, dynamic>> _delete(String path) async {
    final String base = _normalizeBase(null);
    try {
      final Response<dynamic> resp = await _dio.delete(
        '$base$path',
        options: Options(headers: _headers()),
      );
      return _parseBody(resp);
    } on EhBridgeApiException {
      rethrow;
    } on DioException catch (e) {
      throw EhBridgeApiException('删除失败：${e.message ?? e.type.name}');
    }
  }

  Future<Map<String, dynamic>> checkHealth({String? baseUrl, String? apiToken}) async {
    final Map<String, dynamic> health = await _get('/api/health', baseUrl: baseUrl, apiToken: apiToken);
    if (health['auth_required'] == true) {
      await _get('/api/authors', baseUrl: baseUrl, apiToken: apiToken);
    }
    return health;
  }

  // ---------- Authors ----------
  Future<List<Map<String, dynamic>>> fetchAuthors() async {
    final Map<String, dynamic> res = await _get('/api/authors');
    final dynamic items = res['items'];
    if (items is List) {
      return items.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
    return [];
  }

  Future<Map<String, dynamic>> fetchAuthorWorks(String authorId) {
    return _get('/api/authors/${Uri.encodeComponent(authorId)}/works');
  }

  Future<Map<String, dynamic>> favoriteAndSyncAuthor({
    required String ns,
    required String name,
    String alias = '',
    int coverGid = 0,
    int maxPages = 3,
  }) {
    return _post(
      '/api/authors',
      data: {
        'ns': ns,
        'name': name,
        'alias': alias,
        'cover_gid': coverGid,
        'max_pages': maxPages,
      },
    );
  }

  Future<Map<String, dynamic>> syncAuthor(
    String authorId, {
    int maxPages = 5,
    bool incremental = true,
  }) {
    return _post(
      '/api/authors/${Uri.encodeComponent(authorId)}/sync?max_pages=$maxPages&incremental=$incremental',
    );
  }

  Future<Map<String, dynamic>> setAuthorRating(String authorId, int rating) {
    return _post(
      '/api/authors/${Uri.encodeComponent(authorId)}/rating',
      data: {'rating': rating.clamp(0, 5)},
    );
  }

  Future<Map<String, dynamic>> setAuthorCover(String authorId, int gid) {
    return _post(
      '/api/authors/${Uri.encodeComponent(authorId)}/cover',
      data: {'gid': gid},
    );
  }

  Future<Map<String, dynamic>> deleteAuthor(String authorId) {
    return _delete('/api/authors/${Uri.encodeComponent(authorId)}');
  }

  Future<Map<String, dynamic>> saveAuthorLinks(String authorId, List<Map<String, String>> links) {
    return _post(
      '/api/authors/${Uri.encodeComponent(authorId)}/links',
      data: {'links': links},
    );
  }

  Future<Map<String, dynamic>> probeAuthorLinks(String authorId) {
    return _post('/api/authors/${Uri.encodeComponent(authorId)}/probe-links');
  }

  Future<Map<String, dynamic>> aiSearchAuthorLinks(String authorId) {
    return _post('/api/authors/${Uri.encodeComponent(authorId)}/ai-official-search');
  }

  Future<Map<String, dynamic>> runAuthorAiCheck(
    String authorId, {
    bool? requireChinese,
    bool? requireUncensored,
    bool? autoPush,
    bool? syncFirst,
  }) {
    final Map<String, dynamic> body = {};
    if (requireChinese != null) body['require_chinese'] = requireChinese;
    if (requireUncensored != null) body['require_uncensored'] = requireUncensored;
    if (autoPush != null) body['auto_push'] = autoPush;
    if (syncFirst != null) body['sync_first'] = syncFirst;
    return _post('/api/authors/${Uri.encodeComponent(authorId)}/ai-check', data: body);
  }

  Future<Map<String, dynamic>> runAuthorAiDedup(String authorId) {
    return _post('/api/authors/${Uri.encodeComponent(authorId)}/ai-dedup');
  }

  // ---------- Galleries, 115, Archive, Custom Tags & Reader ----------
  Future<Map<String, dynamic>> pushGallery(String galleryUrl) {
    return _post('/api/push', data: {'text': galleryUrl});
  }

  Future<Map<String, dynamic>> pushGalleryTo115(int gid) {
    return _post('/api/galleries/$gid/cache115');
  }

  Future<Map<String, dynamic>> deleteGallery(
    int gid, {
    bool deleteFiles = true,
    bool cacheOnly = false,
  }) {
    return _delete('/api/galleries/$gid?delete_files=$deleteFiles&cache_only=$cacheOnly');
  }

  Future<Map<String, dynamic>> batchDeleteGalleries(
    List<int> gids, {
    bool deleteFiles = true,
    bool cacheOnly = false,
  }) {
    return _post(
      '/api/galleries/batch-delete',
      data: {
        'gids': gids,
        'delete_files': deleteFiles,
        'cache_only': cacheOnly,
      },
    );
  }

  Future<Map<String, dynamic>> cacheAuthorZhUncensored(
    String authorId, {
    bool syncFirst = false,
    int maxPages = 8,
  }) {
    return _post(
      '/api/authors/${Uri.encodeComponent(authorId)}/cache-zh-uncensored',
      data: {
        'sync_first': syncFirst,
        'max_pages': maxPages,
      },
    );
  }

  Future<Map<String, dynamic>> archiveGallery(int gid) {
    return _post('/api/galleries/$gid/archive');
  }

  Future<Map<String, dynamic>> deleteGalleryPages(int gid, List<String> names) {
    return _post(
      '/api/galleries/$gid/pages/delete',
      data: {'names': names},
    );
  }

  Future<Map<String, dynamic>> updateCustomTags(
    int gid, {
    String? customUncensored,
    List<String>? customTags,
  }) {
    final Map<String, dynamic> body = {};
    if (customUncensored != null) body['custom_uncensored'] = customUncensored;
    if (customTags != null) body['custom_tags'] = customTags;
    return _post('/api/galleries/$gid/custom-tags', data: body);
  }

  Future<Map<String, dynamic>> fetchGalleryPages(int gid) {
    return _get('/api/galleries/$gid/pages');
  }

  Future<Map<String, dynamic>> fetchReaderCatalog() {
    return _get('/api/reader/catalog');
  }

  Future<Map<String, dynamic>> aiChat({
    required List<Map<String, String>> messages,
    String authorId = '',
    bool autoExecute = true,
  }) {
    return _post(
      '/api/ai/chat',
      data: {
        'messages': messages,
        'author_id': authorId,
        'auto_execute': autoExecute,
      },
    );
  }

  // ---------- Library / Cache Scans & Settings ----------
  Future<Map<String, dynamic>> scanCacheDir({bool refreshMount = true}) {
    return _post('/api/cache-dir/scan?refresh_mount=$refreshMount');
  }

  Future<Map<String, dynamic>> scanLibraryDir() {
    return _post('/api/library/scan');
  }

  Future<Map<String, dynamic>> fetchSettings() => _get('/api/settings');

  Future<Map<String, dynamic>> updateSettings(Map<String, dynamic> payload) {
    return _post('/api/settings', data: payload);
  }

  Future<List<String>> fetchAiModels({String? baseUrl, String? apiKey}) async {
    final Map<String, dynamic> res = await _post(
      '/api/ai/models',
      data: {
        if (baseUrl != null && baseUrl.isNotEmpty) 'ai_base_url': baseUrl,
        if (apiKey != null && apiKey.isNotEmpty) 'ai_api_key': apiKey,
      },
    );
    final dynamic list = res['models'];
    if (list is List) {
      return list.map((e) => e.toString()).toList();
    }
    return [];
  }

  Future<Map<String, dynamic>> testAiConnection({
    String? baseUrl,
    String? apiKey,
    String? model,
  }) {
    return _post(
      '/api/ai/test',
      data: {
        if (baseUrl != null && baseUrl.isNotEmpty) 'ai_base_url': baseUrl,
        if (apiKey != null && apiKey.isNotEmpty) 'ai_api_key': apiKey,
        if (model != null && model.isNotEmpty) 'ai_model': model,
      },
    );
  }

  Future<void> openExternalUrl(String url) async {
    final Uri? uri = Uri.tryParse(url);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }
}

final EhBridgeRequest ehBridgeRequest = EhBridgeRequest();

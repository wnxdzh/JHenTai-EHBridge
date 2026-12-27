/// Direct LAN HTTP client for EH-Bridge (AI-assisted extension for jiangtian616/JHenTai, Apache-2.0).
import 'package:dio/dio.dart';
import 'package:jhentai/src/setting/eh_bridge_setting.dart';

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
        receiveTimeout: const Duration(seconds: 45),
        sendTimeout: const Duration(seconds: 15),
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
      throw EhBridgeApiException('请先配置 EH-Bridge 服务器地址');
    }
    if (!raw.startsWith('http://') && !raw.startsWith('https://')) {
      raw = 'http://$raw';
    }
    while (raw.endsWith('/')) {
      raw = raw.substring(0, raw.length - 1);
    }
    return raw;
  }

  Map<String, dynamic> _parseBody(Response<dynamic> resp) {
    final dynamic data = resp.data;
    if (resp.statusCode != null && resp.statusCode! >= 200 && resp.statusCode! < 300) {
      if (data is Map<String, dynamic>) {
        return data;
      }
      if (data is Map) {
        return Map<String, dynamic>.from(data);
      }
      return {'ok': true};
    }
    if (data is Map && data['detail'] != null) {
      throw EhBridgeApiException(data['detail'].toString());
    }
    throw EhBridgeApiException('服务器返回 HTTP ${resp.statusCode ?? "未知"}');
  }

  Future<Map<String, dynamic>> checkHealth({String? baseUrl, String? apiToken}) async {
    final String base = _normalizeBase(baseUrl);
    try {
      final Response<dynamic> resp = await _dio.get(
        '$base/api/health',
        options: Options(headers: _headers(overrideToken: apiToken)),
      );
      final Map<String, dynamic> health = _parseBody(resp);
      // Verify token against /api/authors if auth is required
      if (health['auth_required'] == true) {
        final Response<dynamic> authResp = await _dio.get(
          '$base/api/authors',
          options: Options(headers: _headers(overrideToken: apiToken)),
        );
        _parseBody(authResp);
      }
      return health;
    } on EhBridgeApiException {
      rethrow;
    } on DioException catch (e) {
      throw EhBridgeApiException('无法连接到 EH-Bridge：$base\n(${e.message ?? e.type.name})');
    }
  }

  Future<Map<String, dynamic>> pushGallery(String galleryUrl) async {
    final String base = _normalizeBase(null);
    try {
      final Response<dynamic> resp = await _dio.post(
        '$base/api/push',
        data: {'text': galleryUrl},
        options: Options(headers: _headers()),
      );
      return _parseBody(resp);
    } on EhBridgeApiException {
      rethrow;
    } on DioException catch (e) {
      throw EhBridgeApiException('推送画廊失败：${e.message ?? e.type.name}');
    }
  }

  Future<Map<String, dynamic>> favoriteAndSyncAuthor({
    required String ns,
    required String name,
    String alias = '',
    int coverGid = 0,
    int maxPages = 3,
  }) async {
    final String base = _normalizeBase(null);
    try {
      final Response<dynamic> resp = await _dio.post(
        '$base/api/authors',
        data: {
          'ns': ns,
          'name': name,
          'alias': alias,
          'cover_gid': coverGid,
          'max_pages': maxPages,
        },
        options: Options(headers: _headers()),
      );
      return _parseBody(resp);
    } on EhBridgeApiException {
      rethrow;
    } on DioException catch (e) {
      throw EhBridgeApiException('收藏并同步作者失败：${e.message ?? e.type.name}');
    }
  }

  Future<Map<String, dynamic>> pushGalleryTo115(int gid) async {
    final String base = _normalizeBase(null);
    try {
      final Response<dynamic> resp = await _dio.post(
        '$base/api/galleries/$gid/cache115',
        options: Options(headers: _headers()),
      );
      return _parseBody(resp);
    } on EhBridgeApiException {
      rethrow;
    } on DioException catch (e) {
      throw EhBridgeApiException('推送 115 云下载失败：${e.message ?? e.type.name}');
    }
  }
}

final EhBridgeRequest ehBridgeRequest = EhBridgeRequest();

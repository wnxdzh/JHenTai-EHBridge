/// EH-Bridge integration settings (AI-assisted extension for jiangtian616/JHenTai, Apache-2.0).
import 'dart:convert';

import 'package:get/get.dart';
import 'package:jhentai/src/enum/config_enum.dart';
import 'package:jhentai/src/service/jh_service.dart';
import 'package:jhentai/src/service/log.dart';

EhBridgeSetting ehBridgeSetting = EhBridgeSetting();

class EhBridgeSetting with JHLifeCircleBeanWithConfigStorage implements JHLifeCircleBean {
  final RxString serverUrl = ''.obs;
  final RxString apiToken = ''.obs;
  final RxBool autoCache115 = false.obs;
  final RxBool autoCacheZhUncensoredMax = false.obs;

  /// Incremented whenever configuration changes so the built-in EH-Bridge tab reloads cleanly.
  final RxInt reloadNonce = 0.obs;

  bool get isConfigured => normalizedServerUrl.isNotEmpty;

  String get normalizedServerUrl {
    String raw = serverUrl.value.trim();
    if (raw.isEmpty) {
      return '';
    }
    if (!raw.startsWith('http://') && !raw.startsWith('https://')) {
      raw = 'http://$raw';
    }
    while (raw.endsWith('/')) {
      raw = raw.substring(0, raw.length - 1);
    }
    return raw;
  }

  String get webUiUrl {
    final String base = normalizedServerUrl;
    if (base.isEmpty) {
      return '';
    }
    final String token = apiToken.value.trim();
    if (token.isEmpty) {
      return '$base/';
    }
    return '$base/?token=${Uri.encodeQueryComponent(token)}';
  }

  @override
  ConfigEnum get configEnum => ConfigEnum.ehBridgeSetting;

  @override
  void applyBeanConfig(String configString) {
    final Map map = jsonDecode(configString);
    serverUrl.value = (map['serverUrl'] ?? '').toString();
    apiToken.value = (map['apiToken'] ?? '').toString();
    autoCache115.value = map['autoCache115'] == true;
    autoCacheZhUncensoredMax.value = map['autoCacheZhUncensoredMax'] == true;
  }

  @override
  String toConfigString() {
    return jsonEncode({
      'serverUrl': serverUrl.value,
      'apiToken': apiToken.value,
      'autoCache115': autoCache115.value,
      'autoCacheZhUncensoredMax': autoCacheZhUncensoredMax.value,
    });
  }

  @override
  Future<void> doInitBean() async {}

  @override
  void doAfterBeanReady() {}

  Future<void> saveConfig({
    required String url,
    String token = '',
    bool? autoCache,
  }) async {
    String cleanUrl = url.trim();
    String cleanToken = token.trim();
    if (cleanUrl.isNotEmpty) {
      final String parseCandidate =
          (cleanUrl.startsWith('http://') || cleanUrl.startsWith('https://')) ? cleanUrl : 'http://$cleanUrl';
      final Uri? parsed = Uri.tryParse(parseCandidate);
      if (parsed != null && parsed.queryParameters['token']?.trim().isNotEmpty == true) {
        cleanToken = parsed.queryParameters['token']!.trim();
        cleanUrl = '${parsed.scheme}://${parsed.authority}${parsed.path}';
      }
    }
    log.debug('saveEhBridgeConfig: url=$cleanUrl, hasToken=${cleanToken.isNotEmpty}');
    serverUrl.value = cleanUrl;
    apiToken.value = cleanToken;
    if (autoCache != null) {
      autoCache115.value = autoCache;
    }
    reloadNonce.value++;
    await saveBeanConfig();
  }

  Future<void> saveAutoCache115(bool value) async {
    autoCache115.value = value;
    await saveBeanConfig();
  }

  Future<void> saveAutoCacheZhUncensoredMax(bool value) async {
    autoCacheZhUncensoredMax.value = value;
    await saveBeanConfig();
  }
}

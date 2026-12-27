/// Built-in EH-Bridge tab page with WebView & quick server configuration
/// (AI-assisted extension for jiangtian616/JHenTai, Apache-2.0).
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/network/eh_bridge_request.dart';
import 'package:jhentai/src/setting/eh_bridge_setting.dart';
import 'package:jhentai/src/utils/toast_util.dart';
import 'package:webview_flutter/webview_flutter.dart';

class EhBridgePage extends StatefulWidget {
  const EhBridgePage({super.key});

  @override
  State<EhBridgePage> createState() => _EhBridgePageState();
}

class _EhBridgePageState extends State<EhBridgePage> {
  WebViewController? _controller;
  Worker? _reloadWorker;

  int _progress = 0;
  bool _canGoBack = false;
  bool _hasError = false;
  String _errorMessage = '';

  final TextEditingController _urlCtrl = TextEditingController();
  final TextEditingController _tokenCtrl = TextEditingController();
  bool _testing = false;

  @override
  void initState() {
    super.initState();
    _urlCtrl.text = ehBridgeSetting.serverUrl.value;
    _tokenCtrl.text = ehBridgeSetting.apiToken.value;

    if (ehBridgeSetting.isConfigured) {
      _initOrReloadWebView();
    }

    _reloadWorker = ever<int>(ehBridgeSetting.reloadNonce, (_) {
      if (!mounted) return;
      _urlCtrl.text = ehBridgeSetting.serverUrl.value;
      _tokenCtrl.text = ehBridgeSetting.apiToken.value;
      if (ehBridgeSetting.isConfigured) {
        _initOrReloadWebView();
      } else {
        setState(() {
          _controller = null;
        });
      }
    });
  }

  @override
  void dispose() {
    _reloadWorker?.dispose();
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  void _initOrReloadWebView() {
    final String targetUrl = ehBridgeSetting.webUiUrl;
    if (targetUrl.isEmpty) return;

    if (_controller == null) {
      final WebViewController ctrl = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(const Color(0xFF0C0F14))
        ..setNavigationDelegate(
          NavigationDelegate(
            onProgress: (int progress) {
              if (mounted) {
                setState(() => _progress = progress);
              }
            },
            onPageStarted: (_) {
              if (mounted) {
                setState(() {
                  _hasError = false;
                  _errorMessage = '';
                });
              }
            },
            onPageFinished: (_) async {
              final bool back = await _controller?.canGoBack() ?? false;
              if (mounted) {
                setState(() {
                  _progress = 100;
                  _canGoBack = back;
                });
              }
            },
            onWebResourceError: (WebResourceError error) {
              if (error.isForMainFrame == true && mounted) {
                setState(() {
                  _hasError = true;
                  _errorMessage = error.description;
                });
              }
            },
          ),
        );
      _controller = ctrl;
    }

    setState(() {
      _hasError = false;
      _progress = 10;
    });
    _controller!.loadRequest(Uri.parse(targetUrl));
  }

  Future<void> _saveAndConnect({required String url, required String token}) async {
    final String cleanUrl = url.trim();
    if (cleanUrl.isEmpty) {
      toast('请填写 EH-Bridge 服务器地址');
      return;
    }
    setState(() => _testing = true);
    try {
      await ehBridgeRequest.checkHealth(baseUrl: cleanUrl, apiToken: token.trim());
      await ehBridgeSetting.saveConfig(url: cleanUrl, token: token.trim());
      toast('已成功连接 EH-Bridge');
    } catch (e) {
      toast(e.toString(), isShort: false);
    } finally {
      if (mounted) {
        setState(() => _testing = false);
      }
    }
  }

  Future<void> _openConfigSheet() async {
    final TextEditingController modalUrlCtrl = TextEditingController(text: ehBridgeSetting.serverUrl.value);
    final TextEditingController modalTokenCtrl = TextEditingController(text: ehBridgeSetting.apiToken.value);
    bool saving = false;
    String? statusText;
    bool statusOk = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (BuildContext ctx) {
        return StatefulBuilder(
          builder: (BuildContext ctx, StateSetter setSheetState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 16,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Theme.of(ctx).dividerColor,
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Theme.of(ctx).colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(Icons.auto_stories, color: Theme.of(ctx).colorScheme.onPrimaryContainer, size: 20),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'EH-Bridge 服务器配置',
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: modalUrlCtrl,
                    keyboardType: TextInputType.url,
                    decoration: InputDecoration(
                      labelText: 'EH-Bridge 地址',
                      hintText: 'http://192.168.1.100:8787',
                      prefixIcon: const Icon(Icons.dns_outlined),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: modalTokenCtrl,
                    decoration: InputDecoration(
                      labelText: 'API Token（如有鉴权）',
                      hintText: '例如 eh2026',
                      prefixIcon: const Icon(Icons.key_outlined),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  if (statusText != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      statusText!,
                      style: TextStyle(
                        fontSize: 12,
                        color: statusOk ? Colors.green : Theme.of(ctx).colorScheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.wifi_find, size: 18),
                          label: const Text('仅保存'),
                          onPressed: saving
                              ? null
                              : () async {
                                  await ehBridgeSetting.saveConfig(
                                    url: modalUrlCtrl.text,
                                    token: modalTokenCtrl.text,
                                  );
                                  if (ctx.mounted) Navigator.of(ctx).pop();
                                },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: FilledButton.icon(
                          icon: saving
                              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : const Icon(Icons.check_circle_outline, size: 18),
                          label: Text(saving ? '正在测试...' : '测试连接并保存'),
                          onPressed: saving
                              ? null
                              : () async {
                                  setSheetState(() {
                                    saving = true;
                                    statusText = null;
                                  });
                                  try {
                                    await ehBridgeRequest.checkHealth(
                                      baseUrl: modalUrlCtrl.text,
                                      apiToken: modalTokenCtrl.text,
                                    );
                                    await ehBridgeSetting.saveConfig(
                                      url: modalUrlCtrl.text,
                                      token: modalTokenCtrl.text,
                                    );
                                    setSheetState(() {
                                      statusOk = true;
                                      statusText = '连接成功！';
                                    });
                                    if (ctx.mounted) Navigator.of(ctx).pop();
                                  } catch (e) {
                                    setSheetState(() {
                                      statusOk = false;
                                      statusText = e.toString();
                                    });
                                  } finally {
                                    setSheetState(() => saving = false);
                                  }
                                },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );

    modalUrlCtrl.dispose();
    modalTokenCtrl.dispose();
  }

  Widget _buildWelcomeSetup(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(color: cs.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [cs.primary, cs.tertiary],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: const Icon(Icons.auto_stories, color: Colors.white, size: 32),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    '连接你的 EH-Bridge 漫画库',
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '配置一次 NAS 上的 EH-Bridge 地址后，即可在此管理收藏作者、去重作品列表、115 云缓存与 AI 追更，并在画廊详情页一键推送作者。',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant, height: 1.45),
                  ),
                  const SizedBox(height: 20),
                  TextField(
                    controller: _urlCtrl,
                    keyboardType: TextInputType.url,
                    decoration: InputDecoration(
                      labelText: 'EH-Bridge 服务器地址',
                      hintText: 'http://192.168.1.100:8787',
                      prefixIcon: const Icon(Icons.dns_outlined),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _tokenCtrl,
                    decoration: InputDecoration(
                      labelText: 'API Token（可选）',
                      hintText: '如有设置鉴权密钥请填写',
                      prefixIcon: const Icon(Icons.key_outlined),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: FilledButton.icon(
                      icon: _testing
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.rocket_launch_outlined),
                      label: Text(_testing ? '正在验证连接...' : '连接并进入 EH-Bridge'),
                      onPressed: _testing
                          ? null
                          : () => _saveAndConnect(url: _urlCtrl.text, token: _tokenCtrl.text),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildErrorOverlay(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_rounded, size: 54, color: cs.onSurfaceVariant),
            const SizedBox(height: 12),
            const Text('暂时无法连接到 EH-Bridge', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text(
              '${ehBridgeSetting.normalizedServerUrl}\n${_errorMessage.isNotEmpty ? _errorMessage : "请确认手机与 NAS 在同一局域网"}',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              children: [
                FilledButton.icon(
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('重试连接'),
                  onPressed: _initOrReloadWebView,
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.tune, size: 18),
                  label: const Text('修改地址'),
                  onPressed: _openConfigSheet,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final bool configured = ehBridgeSetting.isConfigured;
      return Scaffold(
        appBar: AppBar(
          centerTitle: false,
          titleSpacing: 16,
          title: Row(
            children: [
              const Text('EH-Bridge', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
              if (configured) ...[
                const SizedBox(width: 8),
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _hasError ? Colors.redAccent : Colors.greenAccent,
                  ),
                ),
              ],
            ],
          ),
          actions: [
            if (configured && _canGoBack)
              IconButton(
                tooltip: '返回上一页',
                icon: const Icon(Icons.arrow_back_ios_new, size: 18),
                onPressed: () async {
                  if (await _controller?.canGoBack() ?? false) {
                    await _controller?.goBack();
                  }
                },
              ),
            if (configured)
              IconButton(
                tooltip: '刷新页面',
                icon: const Icon(Icons.refresh_rounded, size: 22),
                onPressed: _initOrReloadWebView,
              ),
            IconButton(
              tooltip: '服务器设置',
              icon: const Icon(Icons.tune_rounded, size: 21),
              onPressed: _openConfigSheet,
            ),
          ],
          bottom: configured && _progress > 0 && _progress < 100
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(2.5),
                  child: LinearProgressIndicator(value: _progress / 100.0, minHeight: 2.5),
                )
              : null,
        ),
        body: !configured
            ? _buildWelcomeSetup(context)
            : _hasError
                ? _buildErrorOverlay(context)
                : (_controller == null
                    ? const Center(child: CircularProgressIndicator())
                    : WebViewWidget(controller: _controller!)),
      );
    });
  }
}

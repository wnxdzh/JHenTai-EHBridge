/// Gallery Details -> Push Author to EH-Bridge sleek bottom sheet
/// (AI-assisted extension for jiangtian616/JHenTai, Apache-2.0).
import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/model/gallery_tag.dart';
import 'package:jhentai/src/network/eh_bridge_request.dart';
import 'package:jhentai/src/pages/layout/mobile_v2/mobile_layout_page_v2_logic.dart';
import 'package:jhentai/src/setting/eh_bridge_setting.dart';
import 'package:jhentai/src/utils/toast_util.dart';

class EhBridgeAuthorCandidate {
  final String ns;
  final String name;
  final String displayAlias;

  const EhBridgeAuthorCandidate({
    required this.ns,
    required this.name,
    required this.displayAlias,
  });

  String get id => '$ns:$name';

  String get nsLabel => switch (ns) {
        'artist' => '画师',
        'cosplayer' => 'Coser',
        'group' => '社团',
        _ => ns,
      };
}

String _extractJpAliasFromTitle(String? titleJpn, String ns) {
  if (titleJpn == null || titleJpn.trim().isEmpty) {
    return '';
  }
  final Match? bracketMatch = RegExp(r'^\s*\[([^\]]+)\]').firstMatch(titleJpn);
  if (bracketMatch == null) {
    return '';
  }
  final String inside = bracketMatch.group(1)!.trim();
  final Match? parenMatch = RegExp(r'^([^\(（]+)[\(（]([^\)）]+)[\)）]$').firstMatch(inside);
  if (parenMatch != null) {
    final String grp = parenMatch.group(1)!.trim();
    final String art = parenMatch.group(2)!.trim();
    return ns == 'group' ? grp : art;
  }
  return inside;
}

List<EhBridgeAuthorCandidate> extractAuthorCandidatesFromTags(
  LinkedHashMap<String, List<GalleryTag>>? tags,
  String? japaneseTitle,
) {
  if (tags == null || tags.isEmpty) {
    return const [];
  }
  final List<EhBridgeAuthorCandidate> result = [];
  const List<String> order = ['artist', 'cosplayer', 'group'];
  for (final String ns in order) {
    final List<GalleryTag>? tagList = tags[ns];
    if (tagList == null) continue;
    for (final GalleryTag gt in tagList) {
      final String key = gt.tagData.key.trim().toLowerCase();
      if (key.isEmpty) continue;
      final String jpAlias = _extractJpAliasFromTitle(japaneseTitle, ns);
      final String translated = (gt.tagData.tagName ?? '').trim();
      final String alias = jpAlias.isNotEmpty ? jpAlias : (translated != key ? translated : '');
      result.add(EhBridgeAuthorCandidate(ns: ns, name: key, displayAlias: alias));
    }
  }
  return result;
}

Future<void> showEhBridgePushSheet({
  required BuildContext context,
  required int gid,
  required String galleryUrl,
  required String title,
  String? japaneseTitle,
  LinkedHashMap<String, List<GalleryTag>>? tags,
}) async {
  final List<EhBridgeAuthorCandidate> candidates = extractAuthorCandidatesFromTags(tags, japaneseTitle);

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (BuildContext ctx) {
      return _EhBridgePushSheetBody(
        gid: gid,
        galleryUrl: galleryUrl,
        title: japaneseTitle?.isNotEmpty == true ? japaneseTitle! : title,
        candidates: candidates,
      );
    },
  );
}

class _EhBridgePushSheetBody extends StatefulWidget {
  final int gid;
  final String galleryUrl;
  final String title;
  final List<EhBridgeAuthorCandidate> candidates;

  const _EhBridgePushSheetBody({
    required this.gid,
    required this.galleryUrl,
    required this.title,
    required this.candidates,
  });

  @override
  State<_EhBridgePushSheetBody> createState() => _EhBridgePushSheetBodyState();
}

class _EhBridgePushSheetBodyState extends State<_EhBridgePushSheetBody> {
  late int _selectedIdx;
  bool _alsoCache115 = ehBridgeSetting.autoCache115.value;
  bool _busy = false;
  bool _done = false;
  String? _statusMsg;
  bool _isError = false;

  late final TextEditingController _urlCtrl;
  late final TextEditingController _tokenCtrl;
  bool _editingServer = false;

  @override
  void initState() {
    super.initState();
    _selectedIdx = 0;
    _urlCtrl = TextEditingController(text: ehBridgeSetting.serverUrl.value);
    _tokenCtrl = TextEditingController(text: ehBridgeSetting.apiToken.value);
    _editingServer = !ehBridgeSetting.isConfigured;
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveInlineConfig() async {
    if (_urlCtrl.text.trim().isEmpty) {
      setState(() {
        _isError = true;
        _statusMsg = '请先填写 EH-Bridge 服务器地址';
      });
      return;
    }
    setState(() {
      _busy = true;
      _statusMsg = '正在验证 EH-Bridge 连接...';
      _isError = false;
    });
    try {
      await ehBridgeRequest.checkHealth(baseUrl: _urlCtrl.text, apiToken: _tokenCtrl.text);
      await ehBridgeSetting.saveConfig(url: _urlCtrl.text, token: _tokenCtrl.text);
      setState(() {
        _editingServer = false;
        _statusMsg = '✅ 连接成功，现在可以一键推送作者了';
        _isError = false;
      });
    } catch (e) {
      setState(() {
        _isError = true;
        _statusMsg = e.toString();
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pushAuthorAndSync() async {
    setState(() {
      _busy = true;
      _done = false;
      _isError = false;
      _statusMsg = '正在解析画廊并收藏作者到 EH-Bridge...';
    });

    try {
      // 1. Push the gallery itself so cover + metadata are saved immediately
      final Map<String, dynamic> pushRes = await ehBridgeRequest.pushGallery(widget.galleryUrl);

      // 2. Resolve author from local tags or server-detected candidate_authors
      EhBridgeAuthorCandidate? target =
          widget.candidates.isNotEmpty ? widget.candidates[_selectedIdx] : null;
      if (target == null && pushRes['candidate_authors'] is List) {
        final List<dynamic> remoteCands = pushRes['candidate_authors'] as List<dynamic>;
        if (remoteCands.isNotEmpty && remoteCands.first is Map) {
          final Map first = remoteCands.first as Map;
          target = EhBridgeAuthorCandidate(
            ns: (first['ns'] ?? 'artist').toString(),
            name: (first['name'] ?? '').toString(),
            displayAlias: (first['alias'] ?? '').toString(),
          );
        }
      }

      String summary;
      if (target != null && target.name.isNotEmpty) {
        final Map<String, dynamic> syncRes = await ehBridgeRequest.favoriteAndSyncAuthor(
          ns: target.ns,
          name: target.name,
          alias: target.displayAlias,
          coverGid: widget.gid,
        );
        final int synced = int.tryParse('${syncRes['synced_count'] ?? 0}') ?? 0;
        summary = '✅ 已收藏作者「${target.displayAlias.isNotEmpty ? target.displayAlias : target.name}」并同步 $synced 部画廊';
      } else {
        summary = '✅ 已推送本作至 EH-Bridge（该作品未标注作者标签）';
      }

      // 3. Optionally trigger 115 cloud download for this work
      if (_alsoCache115) {
        try {
          final Map<String, dynamic> c115 = await ehBridgeRequest.pushGalleryTo115(widget.gid);
          summary += '\n${c115['message'] ?? '☁️ 已提交 115 云下载'}';
        } catch (e) {
          summary += '\n⚠️ 115 推送提示：$e';
        }
      }

      ehBridgeSetting.reloadNonce.value++;
      if (mounted) {
        setState(() {
          _done = true;
          _isError = false;
          _statusMsg = summary;
        });
      }
      toast('已推送至 EH-Bridge');
    } catch (e) {
      if (mounted) {
        setState(() {
          _isError = true;
          _statusMsg = e.toString();
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pushGalleryOnly() async {
    setState(() {
      _busy = true;
      _isError = false;
      _statusMsg = '正在推送当前画廊到 EH-Bridge...';
    });
    try {
      final Map<String, dynamic> res = await ehBridgeRequest.pushGallery(widget.galleryUrl);
      String msg = (res['message'] ?? '✅ 已推送本作').toString();
      if (_alsoCache115) {
        final Map<String, dynamic> c115 = await ehBridgeRequest.pushGalleryTo115(widget.gid);
        msg += '\n${c115['message'] ?? '☁️ 已提交 115 云下载'}';
      }
      ehBridgeSetting.reloadNonce.value++;
      if (mounted) {
        setState(() {
          _done = true;
          _isError = false;
          _statusMsg = msg;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isError = true;
          _statusMsg = e.toString();
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _jumpToEhBridgeTab() {
    Navigator.of(context).pop();
    // Pop back to root mobile layout and switch to EH-Bridge tab (index 2)
    Get.until((route) => route.isFirst);
    if (Get.isRegistered<MobileLayoutPageV2Logic>()) {
      Get.find<MobileLayoutPageV2Logic>().handleTapNavigationBarButton(2);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 14,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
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
                color: Theme.of(context).dividerColor,
                borderRadius: BorderRadius.circular(99),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [cs.primary, cs.tertiary],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.cloud_upload_rounded, color: Colors.white, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('推送至 EH-Bridge', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                    Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '配置服务器',
                icon: Icon(_editingServer ? Icons.close : Icons.tune_rounded, size: 20),
                onPressed: () => setState(() => _editingServer = !_editingServer),
              ),
            ],
          ),
          const SizedBox(height: 16),

          if (_editingServer) ...[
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
            const SizedBox(height: 10),
            TextField(
              controller: _tokenCtrl,
              decoration: InputDecoration(
                labelText: 'API Token（可选）',
                hintText: '例如 eh2026',
                prefixIcon: const Icon(Icons.key_outlined),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: FilledButton(
                onPressed: _busy ? null : _saveInlineConfig,
                child: Text(_busy ? '验证连接中...' : '保存并验证服务器'),
              ),
            ),
          ] else ...[
            if (widget.candidates.isNotEmpty) ...[
              Text('选择要收藏到作者库的标签：', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: List.generate(widget.candidates.length, (int i) {
                  final EhBridgeAuthorCandidate c = widget.candidates[i];
                  final String label = c.displayAlias.isNotEmpty
                      ? '${c.nsLabel}: ${c.displayAlias} (${c.name})'
                      : '${c.nsLabel}: ${c.name}';
                  return ChoiceChip(
                    selected: _selectedIdx == i,
                    label: Text(label, style: const TextStyle(fontSize: 12.5)),
                    onSelected: _busy ? null : (_) => setState(() => _selectedIdx = i),
                  );
                }),
              ),
              const SizedBox(height: 12),
            ] else ...[
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '当前详情尚未加载完作者标签，推送时 EH-Bridge 服务端会自动从 E 站 API 解析作者并收藏。',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ),
              const SizedBox(height: 12),
            ],

            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('同时将本作推送至 115 云下载并自动归档', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
              value: _alsoCache115,
              onChanged: _busy
                  ? null
                  : (bool val) {
                      setState(() => _alsoCache115 = val);
                      ehBridgeSetting.saveAutoCache115(val);
                    },
            ),
          ],

          if (_statusMsg != null) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _isError
                    ? cs.errorContainer.withValues(alpha: 0.6)
                    : (_done ? Colors.green.withValues(alpha: 0.14) : cs.primaryContainer.withValues(alpha: 0.35)),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _statusMsg!,
                style: TextStyle(
                  fontSize: 13,
                  color: _isError ? cs.onErrorContainer : (_done ? Colors.green.shade400 : cs.onSurface),
                  height: 1.4,
                ),
              ),
            ),
          ],

          if (!_editingServer) ...[
            const SizedBox(height: 16),
            if (_done)
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('留在此页'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      icon: const Icon(Icons.auto_stories, size: 18),
                      label: const Text('打开 EH-Bridge 查看'),
                      onPressed: _jumpToEhBridgeTab,
                    ),
                  ),
                ],
              )
            else
              Column(
                children: [
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: FilledButton.icon(
                      icon: _busy
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.person_add_alt_1_rounded, size: 20),
                      label: Text(_busy ? '正在推送并同步作品库...' : '推送作者至 EH-Bridge 并同步作品库'),
                      onPressed: _busy ? null : _pushAuthorAndSync,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: TextButton(
                      onPressed: _busy ? null : _pushGalleryOnly,
                      child: const Text('仅推送本作（不收藏作者）'),
                    ),
                  ),
                ],
              ),
          ],
        ],
      ),
    );
  }
}

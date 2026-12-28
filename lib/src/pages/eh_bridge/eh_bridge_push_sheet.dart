/// Gallery Details -> Push Author to EH-Bridge Apple Liquid Glass bottom sheet
/// (AI-assisted extension for jiangtian616/JHenTai, Apache-2.0).
import 'dart:collection';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/model/gallery_tag.dart';
import 'package:jhentai/src/network/eh_bridge_request.dart';
import 'package:jhentai/src/pages/layout/mobile_v2/mobile_layout_page_v2_logic.dart';
import 'package:jhentai/src/setting/eh_bridge_setting.dart';
import 'package:jhentai/src/utils/toast_util.dart';
import 'package:jhentai/src/widget/apple_glass.dart';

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
  HapticFeedback.lightImpact();
  final List<EhBridgeAuthorCandidate> candidates = extractAuthorCandidatesFromTags(tags, japaneseTitle);

  await showAppleGlassBottomSheet<void>(
    context: context,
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
  bool _alsoCacheZhUncMax = ehBridgeSetting.autoCacheZhUncensoredMax.value;
  bool _busy = false;
  bool _done = false;
  String? _statusMsg;
  bool _isError = false;

  late final TextEditingController _urlCtrl;
  bool _editingServer = false;

  @override
  void initState() {
    super.initState();
    _selectedIdx = 0;
    _urlCtrl = TextEditingController(text: ehBridgeSetting.serverUrl.value);
    _editingServer = !ehBridgeSetting.isConfigured;
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveInlineConfig() async {
    if (_urlCtrl.text.trim().isEmpty) {
      setState(() {
        _isError = true;
        _statusMsg = '请先填写 EH-Bridge 地址';
      });
      return;
    }
    setState(() {
      _busy = true;
      _statusMsg = '正在连接 EH-Bridge...';
      _isError = false;
    });
    try {
      await ehBridgeRequest.checkHealth(baseUrl: _urlCtrl.text);
      await ehBridgeSetting.saveConfig(url: _urlCtrl.text);
      HapticFeedback.lightImpact();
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
    HapticFeedback.lightImpact();
    setState(() {
      _busy = true;
      _done = false;
      _isError = false;
      _statusMsg = '正在解析画廊并收藏作者到漫画库...';
    });

    try {
      final Map<String, dynamic> pushRes = await ehBridgeRequest.pushGallery(widget.galleryUrl);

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
          maxPages: _alsoCacheZhUncMax ? 8 : 3,
        );
        final int synced = int.tryParse('${syncRes['synced_count'] ?? 0}') ?? 0;
        summary = '✅ 已收藏「${target.displayAlias.isNotEmpty ? target.displayAlias : target.name}」并同步 $synced 部画廊';
      } else {
        summary = '✅ 已推送本作至漫画库（未标注作者标签）';
      }

      if (_alsoCacheZhUncMax && target != null && target.name.isNotEmpty) {
        try {
          if (mounted) {
            setState(() => _statusMsg = '$summary\n⚡ 正在自动筛选中文无修正最大体积版并推送 115...');
          }
          final Map<String, dynamic> zhRes = await ehBridgeRequest.cacheAuthorZhUncensored(
            target.id,
            syncFirst: false,
          );
          summary += '\n${zhRes['message'] ?? '⚡ 已执行一键下载中文无修正'}';
        } catch (e) {
          summary += '\n⚠️ 中文无修正批量下载提示：$e';
        }
      } else if (_alsoCache115) {
        try {
          final Map<String, dynamic> c115 = await ehBridgeRequest.pushGalleryTo115(widget.gid);
          summary += '\n${c115['message'] ?? '☁️ 已提交 115 云下载'}';
        } catch (e) {
          summary += '\n⚠️ 115 提示：$e';
        }
      }

      ehBridgeSetting.reloadNonce.value++;
      HapticFeedback.mediumImpact();
      if (mounted) {
        setState(() {
          _done = true;
          _isError = false;
          _statusMsg = summary;
        });
      }
      toast('已推送至漫画库');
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
      _statusMsg = '正在推送当前画廊...';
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
    Get.until((route) => route.isFirst);
    if (Get.isRegistered<MobileLayoutPageV2Logic>()) {
      Get.find<MobileLayoutPageV2Logic>().handleTapNavigationBarButton(2);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool dark = AppleGlass.isDark(context);
    final Color accent = AppleGlass.accent(context);
    final double bottom = MediaQuery.viewInsetsOf(context).bottom + MediaQuery.paddingOf(context).bottom;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 14, 20, bottom + 22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF0A84FF), Color(0xFF5E5CE6)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(13),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF0A84FF).withValues(alpha: 0.32),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: const Icon(CupertinoIcons.cloud_upload_fill, color: Colors.white, size: 21),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '推送至漫画库',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.35,
                        color: AppleGlass.primaryText(context),
                      ),
                    ),
                    Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: AppleGlass.secondaryText(context)),
                    ),
                  ],
                ),
              ),
              AppleGlassCircleButton(
                icon: _editingServer ? CupertinoIcons.xmark : CupertinoIcons.slider_horizontal_3,
                size: 34,
                iconSize: 16,
                onTap: () => setState(() => _editingServer = !_editingServer),
              ),
            ],
          ),
          const SizedBox(height: 16),

          if (_editingServer) ...[
            TextField(
              controller: _urlCtrl,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: 'EH-Bridge 局域网地址',
                hintText: '例如 192.168.1.100:8787',
                prefixIcon: const Icon(CupertinoIcons.globe, size: 19),
                filled: true,
                fillColor: dark ? Colors.white.withValues(alpha: 0.08) : Colors.white.withValues(alpha: 0.8),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
              ),
              onSubmitted: (_) {
                if (!_busy) _saveInlineConfig();
              },
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: _busy ? null : _saveInlineConfig,
                child: Text(_busy ? '连接中...' : '保存并连接', style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            ),
          ] else ...[
            if (widget.candidates.isNotEmpty) ...[
              Text(
                '选择要收藏的作者 / 社团：',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppleGlass.secondaryText(context)),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: List.generate(widget.candidates.length, (int i) {
                  final EhBridgeAuthorCandidate c = widget.candidates[i];
                  final bool selected = _selectedIdx == i;
                  final String label = c.displayAlias.isNotEmpty
                      ? '${c.nsLabel}: ${c.displayAlias}'
                      : '${c.nsLabel}: ${c.name}';
                  return AppleGlassPill(
                    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
                    color: selected ? accent.withValues(alpha: dark ? 0.28 : 0.14) : null,
                    borderColor: selected ? accent.withValues(alpha: 0.5) : null,
                    onTap: _busy ? null : () => setState(() => _selectedIdx = i),
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                        color: selected ? accent : AppleGlass.primaryText(context),
                      ),
                    ),
                  );
                }),
              ),
              const SizedBox(height: 14),
            ] else ...[
              AppleGlassCard(
                borderRadius: 14,
                padding: const EdgeInsets.all(12),
                child: Text(
                  '当前详情尚未加载完作者标签，推送时服务端会自动从 E 站 API 解析作者并收藏。',
                  style: TextStyle(fontSize: 12.5, color: AppleGlass.secondaryText(context)),
                ),
              ),
              const SizedBox(height: 14),
            ],

            AppleGlassCard(
              borderRadius: 16,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '同时下载本作到 115 并自动归档',
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: AppleGlass.primaryText(context)),
                        ),
                      ),
                      CupertinoSwitch(
                        value: _alsoCache115,
                        activeTrackColor: accent,
                        onChanged: _busy
                            ? null
                            : (bool val) {
                                setState(() => _alsoCache115 = val);
                                ehBridgeSetting.saveAutoCache115(val);
                              },
                      ),
                    ],
                  ),
                  Divider(height: 10, thickness: 0.5, color: AppleGlass.borderSubtle(context)),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '⚡ 一键下载作者全部「中文无修正」',
                              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppleGlass.primaryText(context)),
                            ),
                            Text(
                              '自动去重，同名重复只选体积最大的一个',
                              style: TextStyle(fontSize: 11, color: AppleGlass.secondaryText(context)),
                            ),
                          ],
                        ),
                      ),
                      CupertinoSwitch(
                        value: _alsoCacheZhUncMax,
                        activeTrackColor: const Color(0xFF10B981),
                        onChanged: _busy
                            ? null
                            : (bool val) {
                                setState(() => _alsoCacheZhUncMax = val);
                                ehBridgeSetting.saveAutoCacheZhUncensoredMax(val);
                              },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],

          if (_statusMsg != null) ...[
            const SizedBox(height: 12),
            AppleGlassCard(
              borderRadius: 14,
              tintColor: _isError
                  ? CupertinoColors.systemRed.withValues(alpha: 0.14)
                  : (_done ? const Color(0xFF10B981).withValues(alpha: 0.14) : accent.withValues(alpha: 0.12)),
              padding: const EdgeInsets.all(12),
              child: Text(
                _statusMsg!,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: _isError
                      ? CupertinoColors.systemRed
                      : (_done ? const Color(0xFF10B981) : AppleGlass.primaryText(context)),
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
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('留在此页'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      icon: const Icon(CupertinoIcons.book_fill, size: 17),
                      label: const Text('打开漫画库查看', style: TextStyle(fontWeight: FontWeight.w700)),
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
                    height: 48,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
                      ),
                      icon: _busy
                          ? const CupertinoActivityIndicator(color: Colors.white)
                          : const Icon(CupertinoIcons.person_badge_plus_fill, size: 19),
                      label: Text(
                        _busy ? '正在推送并同步...' : '推送作者至漫画库',
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                      ),
                      onPressed: _busy ? null : _pushAuthorAndSync,
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextButton(
                    onPressed: _busy ? null : _pushGalleryOnly,
                    child: Text('仅推送本作（不收藏作者）', style: TextStyle(color: AppleGlass.secondaryText(context))),
                  ),
                ],
              ),
          ],
        ],
      ),
    );
  }
}

/// Native low-heat Apple Music / Apple Books style Author & Circle Detail Page
/// - Supports 1-5 Star Author Rating & Whole-Work / Single-Gallery deletion (disk + DB)
/// - Eliminates real-time hero BackdropFilter shader for cooler iPhone Air thermals
/// (AI-assisted extension for jiangtian616/JHenTai, Apache-2.0).
import 'dart:async';

import 'package:extended_image/extended_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jhentai/src/network/eh_bridge_request.dart';
import 'package:jhentai/src/pages/eh_bridge/eh_bridge_reader_page.dart';
import 'package:jhentai/src/pages/eh_bridge/eh_bridge_sheets.dart';
import 'package:jhentai/src/setting/eh_bridge_setting.dart';
import 'package:jhentai/src/utils/search_util.dart';
import 'package:jhentai/src/utils/toast_util.dart';
import 'package:jhentai/src/widget/apple_glass.dart';

class EhBridgeAuthorDetailPage extends StatefulWidget {
  final String authorId;
  final Map<String, dynamic>? initialAuthor;

  const EhBridgeAuthorDetailPage({
    super.key,
    required this.authorId,
    this.initialAuthor,
  });

  @override
  State<EhBridgeAuthorDetailPage> createState() => _EhBridgeAuthorDetailPageState();
}

class _EhBridgeAuthorDetailPageState extends State<EhBridgeAuthorDetailPage> {
  Map<String, dynamic>? _author;
  Map<String, dynamic>? _officialInfo;
  List<Map<String, dynamic>> _works = [];
  List<Map<String, dynamic>> _canonicalWorks = [];
  List<Map<String, dynamic>> _seriesWorks = [];

  bool _loading = true;
  bool _busyAction = false;
  String? _busyMessage;
  String? _error;

  String _tab = 'cached'; // cached | uncached | works
  String _uncFilter = 'uncensored'; // uncensored | all | censored
  bool _onlyChinese = true;
  bool _showSearch = false;
  bool _showHeaderExtras = false;
  bool _showOfficialTools = false;
  bool _foldSeries = true;
  String _workSort = 'posted_desc'; // posted_desc | posted_asc | created_desc | created_asc | title_asc | title_desc | pages_desc
  final TextEditingController _searchCtrl = TextEditingController();
  final Set<String> _expandedCanonical = {};
  final Set<String> _expandedSeries = {};

  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _author = widget.initialAuthor;
    _loadWorks(initial: true);
    _pollTimer = Timer.periodic(const Duration(seconds: 6), (_) {
      final bool hasActive = _works.any((w) {
        final String st = (w['cache_state'] ?? '').toString();
        return st == 'downloading_115' || st == 'ready_to_archive' || st == 'archiving';
      });
      if (hasActive && mounted && !_busyAction) {
        _loadWorks(silent: true);
      }
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadWorks({bool initial = false, bool silent = false}) async {
    if (!silent && mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final Map<String, dynamic> data = await ehBridgeRequest.fetchAuthorWorks(widget.authorId);
      final Map<String, dynamic> author = Map<String, dynamic>.from((data['author'] as Map?) ?? {});
      final Map<String, dynamic> official = Map<String, dynamic>.from((data['official_info'] as Map?) ?? {});
      final List<Map<String, dynamic>> items = ((data['items'] as List?) ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final List<Map<String, dynamic>> canonical = ((data['canonical_works'] as List?) ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final List<Map<String, dynamic>> series = ((data['series_works'] as List?) ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

      if (!mounted) return;
      setState(() {
        _author = author;
        _officialInfo = official;
        _works = items;
        _canonicalWorks = canonical;
        _seriesWorks = series.isNotEmpty
            ? series
            : canonical
                .map((w) => {
                      'series_key': w['work_key'] ?? w['canonical_title'] ?? '',
                      'series_title': w['canonical_title'] ?? '',
                      'is_series': false,
                      'part_count': 1,
                      'series_badge': '',
                      'effective_uncensored': w['effective_uncensored'],
                      'has_chinese': w['has_chinese'],
                      'has_cached': w['has_cached'],
                      'has_downloading': w['has_downloading'],
                      'recommended_uncached_gids': const [],
                      'parts': [
                        {'part_label': '', 'work': w}
                      ],
                    })
                .toList();
        _loading = false;
        if (initial) {
          final bool hasCached = items.any((w) => (w['cache_state'] ?? 'uncached') != 'uncached');
          _tab = hasCached ? 'cached' : 'works';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _runBusy(String message, Future<void> Function() task) async {
    setState(() {
      _busyAction = true;
      _busyMessage = message;
    });
    try {
      await task();
    } catch (e) {
      toast(e.toString(), isShort: false);
    } finally {
      if (mounted) {
        setState(() {
          _busyAction = false;
          _busyMessage = null;
        });
      }
    }
  }

  Future<void> _syncAuthor({required bool incremental, required int maxPages}) async {
    await _runBusy(
      incremental ? '正在快速增量追更...' : '正在深度拉取 $maxPages 页历史全集...',
      () async {
        final Map<String, dynamic> res = await ehBridgeRequest.syncAuthor(
          widget.authorId,
          incremental: incremental,
          maxPages: maxPages,
        );
        final int cnt = int.tryParse('${res['synced_count'] ?? 0}') ?? 0;
        toast(incremental && cnt == 0 ? '已是最新，暂无新画廊' : '同步完成，更新 $cnt 部画廊');
        await _loadWorks(silent: true);
        ehBridgeSetting.reloadNonce.value++;
      },
    );
  }

  Future<void> _cache115(int gid) async {
    HapticFeedback.lightImpact();
    await _runBusy('正在推送至 115 云下载...', () async {
      final Map<String, dynamic> res = await ehBridgeRequest.pushGalleryTo115(gid);
      toast((res['message'] ?? '已提交 115 云下载').toString());
      await _loadWorks(silent: true);
      ehBridgeSetting.reloadNonce.value++;
    });
  }

  Future<void> _batchCache115(List<int> gids) async {
    if (gids.isEmpty) return;
    HapticFeedback.mediumImpact();
    await _runBusy('正在批量推送 ${gids.length} 部优选作品至 115...', () async {
      int ok = 0;
      for (final int gid in gids) {
        try {
          await ehBridgeRequest.pushGalleryTo115(gid);
          ok++;
        } catch (_) {}
      }
      toast('已成功推送 $ok/${gids.length} 部优选作品至 115');
      await _loadWorks(silent: true);
      ehBridgeSetting.reloadNonce.value++;
    });
  }

  Future<void> _openReader(int gid, String title, {bool manageMode = false}) async {
    final String aName = ((_author?['alias'] ?? '').toString().trim().isNotEmpty)
        ? _author!['alias'].toString().trim()
        : (_author?['name'] ?? widget.authorId).toString();
    final bool? modified = await Navigator.of(context).push<bool>(
      CupertinoPageRoute<bool>(
        settings: const RouteSettings(name: '/eh_bridge_reader'),
        builder: (_) => EhBridgeReaderPage(
          gid: gid,
          title: title,
          authorId: widget.authorId,
          authorName: aName,
          initialManageMode: manageMode,
        ),
      ),
    );
    if (modified == true && mounted) {
      _loadWorks(silent: true);
    }
  }

  Future<void> _cacheZhUncensoredLargest() async {
    HapticFeedback.mediumImpact();
    await _runBusy('⚡ 正在筛选中文无修正最大体积版本并推送 115...', () async {
      final Map<String, dynamic> res = await ehBridgeRequest.cacheAuthorZhUncensored(
        widget.authorId,
        syncFirst: false,
      );
      toast((res['message'] ?? '已执行一键下载中文无修正').toString(), isShort: false);
      await _loadWorks(silent: true);
      ehBridgeSetting.reloadNonce.value++;
    });
  }

  Future<void> _openRelatedCreator(Map<String, dynamic> rel) async {
    final String relId = (rel['id'] ?? '').toString();
    final String ns = (rel['ns'] ?? 'group').toString();
    final String name = (rel['name'] ?? '').toString();
    final String alias = (rel['alias'] ?? '').toString();
    final bool isFav = rel['is_favorited'] == true;

    if (!isFav) {
      await _runBusy('正在收藏并同步 ${alias.isNotEmpty ? alias : name}...', () async {
        await ehBridgeRequest.favoriteAndSyncAuthor(ns: ns, name: name, alias: alias);
        ehBridgeSetting.reloadNonce.value++;
      });
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      CupertinoPageRoute<void>(
        settings: const RouteSettings(name: '/eh_bridge_author'),
        builder: (_) => EhBridgeAuthorDetailPage(authorId: relId),
      ),
    );
    if (mounted) _loadWorks(silent: true);
  }

  Future<void> _setAuthorRating(int rating) async {
    final int cur = int.tryParse('${_author?['rating'] ?? 0}') ?? 0;
    final int target = cur == rating ? 0 : rating;
    HapticFeedback.selectionClick();
    try {
      final Map<String, dynamic> res = await ehBridgeRequest.setAuthorRating(widget.authorId, target);
      if (mounted) {
        setState(() {
          if (res['author'] is Map) {
            _author = Map<String, dynamic>.from(res['author'] as Map);
          } else if (_author != null) {
            _author = {..._author!, 'rating': target};
          }
        });
      }
      ehBridgeSetting.reloadNonce.value++;
      toast(target > 0 ? '已评为 $target 星' : '已取消评分');
    } catch (e) {
      toast(e.toString(), isShort: false);
    }
  }

  Future<void> _confirmDeleteSingleGallery(int gid, String title, bool isCached) async {
    final bool? confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => CupertinoAlertDialog(
        title: const Text('整部删除此作品？'),
        content: Text(
          isCached
              ? '确定永久删除「$title」(GID $gid) 的本地漫画文件夹与库记录吗？此操作不可撤销。'
              : '确定从当前作者库中移除「$title」(GID $gid) 吗？',
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('永久删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _runBusy('正在整部删除本地文件与记录...', () async {
      final Map<String, dynamic> res = await ehBridgeRequest.deleteGallery(gid, deleteFiles: true);
      HapticFeedback.mediumImpact();
      toast((res['message'] ?? '已整部删除').toString());
      await _loadWorks(silent: true);
      ehBridgeSetting.reloadNonce.value++;
    });
  }

  Future<void> _confirmDeleteWholeWork(List<int> gids, String workTitle) async {
    if (gids.isEmpty) return;
    if (gids.length == 1) {
      final Map<String, dynamic>? single = _works.cast<Map<String, dynamic>?>().firstWhere(
            (w) => (int.tryParse('${w?['gid']}') ?? 0) == gids.first,
            orElse: () => null,
          );
      final bool cached = (single?['cache_state'] ?? '') == 'cached';
      await _confirmDeleteSingleGallery(gids.first, workTitle, cached);
      return;
    }
    final bool? confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => CupertinoAlertDialog(
        title: const Text('整部删除作品（含所有版本）？'),
        content: Text('确定删除「$workTitle」的全部 ${gids.length} 个版本及对应的本地归档文件夹吗？此操作不可撤销。'),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('删除全部 (${gids.length}版)'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _runBusy('正在整部删除作品及其本地文件...', () async {
      final Map<String, dynamic> res = await ehBridgeRequest.batchDeleteGalleries(gids, deleteFiles: true);
      HapticFeedback.mediumImpact();
      toast((res['message'] ?? '已整部删除').toString());
      await _loadWorks(silent: true);
      ehBridgeSetting.reloadNonce.value++;
    });
  }

  void _openMoreMenu() {
    final String displayName = (_author?['alias'] ?? '').toString().isNotEmpty
        ? _author!['alias'].toString()
        : (_author?['name'] ?? widget.authorId).toString();
    showAppleGlassActionSheet(
      context: context,
      title: displayName,
      subtitle: widget.authorId,
      actions: [
        AppleGlassSheetAction(
          icon: CupertinoIcons.sparkles,
          title: '与 AI 对话（直接提需求）',
          subtitle: '让 AI 排查重复哈希、改追更偏好或直接执行推 115',
          iconColor: const Color(0xFF8B5CF6),
          onTap: () => showEhBridgeAiChatSheet(
            context,
            authorId: widget.authorId,
            authorName: displayName,
            onMutated: () => _loadWorks(silent: true),
          ),
        ),
        AppleGlassSheetAction(
          icon: CupertinoIcons.bolt_fill,
          title: '一键下载中文无修正（选最大版）',
          subtitle: '筛选全部中文 + 无修正作品，同名重复只取最大体积',
          iconColor: const Color(0xFF10B981),
          onTap: _cacheZhUncensoredLargest,
        ),
        AppleGlassSheetAction(
          icon: CupertinoIcons.arrow_2_circlepath,
          title: '快速增量追更',
          subtitle: '遇到已入库旧作自动停止，秒级完成',
          iconColor: const Color(0xFF007AFF),
          onTap: () => _syncAuthor(incremental: true, maxPages: 4),
        ),
        AppleGlassSheetAction(
          icon: CupertinoIcons.layers_alt_fill,
          title: '深度拉取全集（最多 20 页）',
          subtitle: '补全高产作者/社团的历史老作品（含里站）',
          iconColor: const Color(0xFF5856D6),
          onTap: () => _syncAuthor(incremental: false, maxPages: 20),
        ),
        AppleGlassSheetAction(
          icon: CupertinoIcons.sparkles,
          title: 'AI 一键追更（按中文/无修正偏好）',
          subtitle: '同步最新目录、筛选符合偏好的新作并支持自动推 115',
          iconColor: const Color(0xFFAF52DE),
          onTap: () => _runBusy('AI 正在按追更偏好同步并分析新作...', () async {
            final Map<String, dynamic> r = await ehBridgeRequest.runAuthorAiCheck(widget.authorId);
            final int pushed = int.tryParse('${r['pushed_count'] ?? 0}') ?? 0;
            toast(pushed > 0 ? 'AI 追更完成：已自动推 $pushed 部到 115' : 'AI 追更分析完成');
            await _loadWorks(silent: true);
          }),
        ),
        AppleGlassSheetAction(
          icon: CupertinoIcons.wand_stars,
          title: 'AI 深度去重与系列划分',
          subtitle: '对比封面与内页图像哈希、合并同作异译并划分「1+2」系列',
          iconColor: const Color(0xFF8B5CF6),
          onTap: () => _runBusy('AI 正在对比图像哈希并整理 1+2 系列合集...', () async {
            final Map<String, dynamic> r = await ehBridgeRequest.runAuthorAiDedup(widget.authorId);
            toast((r['summary'] ?? 'AI 整理完成').toString());
            await _loadWorks(silent: true);
          }),
        ),
        AppleGlassSheetAction(
          icon: _showOfficialTools ? CupertinoIcons.chevron_up : CupertinoIcons.chevron_down,
          title: _showOfficialTools ? '隐藏官方主页与正版检索' : '显示官方主页与正版检索 (默认隐藏)',
          subtitle: '包含 AI 一键检索、DLsite / FANZA 检索与绑定主页',
          iconColor: const Color(0xFF64748B),
          onTap: () => setState(() => _showOfficialTools = !_showOfficialTools),
        ),
        if (_showOfficialTools) ...[
          AppleGlassSheetAction(
            icon: CupertinoIcons.sparkles,
            title: 'AI 一键检索正版与官方主页',
            subtitle: '联合 DLsite 探测与 AI 推理补全 Pixiv / X / Fantia',
            iconColor: const Color(0xFF10B981),
            onTap: () => _runBusy('AI 正在检索作者官方主页与正版渠道...', () async {
              final Map<String, dynamic> r = await ehBridgeRequest.aiSearchAuthorLinks(widget.authorId);
              final int added = int.tryParse('${r['added_count'] ?? 0}') ?? 0;
              toast('${r['summary'] ?? 'AI 检索完成'}（新增 $added 条）');
              await _loadWorks(silent: true);
            }),
          ),
          AppleGlassSheetAction(
            icon: CupertinoIcons.search_circle_fill,
            title: '自动探测 DLsite 正版主页',
            subtitle: '按社团名、画师名与代表作反查 RG 主页',
            iconColor: const Color(0xFF10B981),
            onTap: () => _runBusy('正在探测 DLsite 正版主页...', () async {
              final Map<String, dynamic> r = await ehBridgeRequest.probeAuthorLinks(widget.authorId);
              final int added = int.tryParse('${r['added_count'] ?? 0}') ?? 0;
              toast(added > 0 ? '新发现 $added 个 DLsite 主页' : '未发现更多新主页，可手动绑定');
              await _loadWorks(silent: true);
            }),
          ),
          AppleGlassSheetAction(
            icon: CupertinoIcons.link_circle_fill,
            title: '编辑 / 绑定官方主页',
            subtitle: '手动添加 DLsite、FANZA、Pixiv、X 等',
            iconColor: const Color(0xFF0EA5E9),
            onTap: () async {
              final List<Map<String, dynamic>> cur = ((_author?['custom_links'] as List?) ?? [])
                  .whereType<Map>()
                  .map((e) => Map<String, dynamic>.from(e))
                  .toList();
              final bool saved = await showEhBridgeLinksSheet(
                context,
                authorId: widget.authorId,
                currentCustomLinks: cur,
              );
              if (saved && mounted) {
                _loadWorks(silent: true);
                ehBridgeSetting.reloadNonce.value++;
              }
            },
          ),
        ],
        AppleGlassSheetAction(
          icon: CupertinoIcons.trash,
          title: '取消收藏此作者',
          subtitle: '不会删除已归档到本地硬盘的漫画',
          destructive: true,
          onTap: () async {
            final bool? ok = await showCupertinoDialog<bool>(
              context: context,
              builder: (BuildContext ctx) => CupertinoAlertDialog(
                title: const Text('取消收藏？'),
                content: Text('确定取消收藏「$displayName」吗？本地硬盘已归档的漫画不会被删除。'),
                actions: [
                  CupertinoDialogAction(
                    onPressed: () => Navigator.of(ctx).pop(false),
                    child: const Text('取消'),
                  ),
                  CupertinoDialogAction(
                    isDestructiveAction: true,
                    onPressed: () => Navigator.of(ctx).pop(true),
                    child: const Text('取消收藏'),
                  ),
                ],
              ),
            );
            if (ok == true) {
              await ehBridgeRequest.deleteAuthor(widget.authorId);
              ehBridgeSetting.reloadNonce.value++;
              toast('已取消收藏');
              if (mounted) Navigator.of(context).pop();
            }
          },
        ),
      ],
    );
  }

  void _openWorkActions(
    Map<String, dynamic> item, {
    String? coreTitle,
    List<int>? workGids,
  }) {
    final int gid = int.tryParse('${item['gid']}') ?? 0;
    final String title = (item['title_jpn'] ?? item['title'] ?? '').toString();
    final String hash = (item['torrent_hash'] ?? '').toString();
    final String sourceUrl = (item['source_url'] ?? 'https://e-hentai.org/g/$gid/').toString();
    final String cleanCore = (coreTitle ?? title)
        .replaceAll(RegExp(r'^\[[^\]]+\]\s*'), '')
        .split('#')
        .first
        .trim();

    final bool isCached = (item['cache_state'] ?? '') == 'cached' && (item['local_path'] ?? '').toString().isNotEmpty;

    showAppleGlassActionSheet(
      context: context,
      title: title,
      subtitle: 'GID $gid · ${item['filecount'] ?? 0} 页 · ${item['torrent_size'] ?? '未知体积'}',
      actions: [
        if (isCached)
          AppleGlassSheetAction(
            icon: CupertinoIcons.square_grid_3x2_fill,
            title: '删减广告页（三列管理）',
            subtitle: '浏览缩小图并删除多余广告页面',
            iconColor: CupertinoColors.systemRed,
            onTap: () => _openReader(gid, title, manageMode: true),
          ),
        if (_showOfficialTools && cleanCore.isNotEmpty)
          AppleGlassSheetAction(
            icon: CupertinoIcons.cart_fill,
            title: '在 DLsite 搜索本作正版',
            iconColor: const Color(0xFF10B981),
            onTap: () => ehBridgeRequest.openExternalUrl(
              'https://www.dlsite.com/maniax/fsr/=/keyword/${Uri.encodeComponent(cleanCore)}/',
            ),
          ),
        if (_showOfficialTools && cleanCore.isNotEmpty)
          AppleGlassSheetAction(
            icon: CupertinoIcons.bag_fill,
            title: '在 FANZA 搜索本作正版',
            iconColor: const Color(0xFF059669),
            onTap: () => ehBridgeRequest.openExternalUrl(
              'https://www.dmm.co.jp/dc/doujin/-/list/narrow/=/word=${Uri.encodeComponent(cleanCore)}/',
            ),
          ),
        AppleGlassSheetAction(
          icon: CupertinoIcons.tag_fill,
          title: '自定义标签 & AI 无修正标记',
          subtitle: 'AI 去码重绘后可独立打标，重同步不丢失',
          iconColor: const Color(0xFFF59E0B),
          onTap: () async {
            final bool updated = await showEhBridgeCustomTagSheet(context, item);
            if (updated && mounted) _loadWorks(silent: true);
          },
        ),
        AppleGlassSheetAction(
          icon: CupertinoIcons.photo_fill,
          title: '设为作者封面',
          iconColor: const Color(0xFF007AFF),
          onTap: () async {
            await ehBridgeRequest.setAuthorCover(widget.authorId, gid);
            toast('已更新作者封面');
            ehBridgeSetting.reloadNonce.value++;
            await _loadWorks(silent: true);
          },
        ),
        if (hash.isNotEmpty)
          AppleGlassSheetAction(
            icon: CupertinoIcons.doc_on_clipboard,
            title: '复制磁力链接',
            iconColor: const Color(0xFF6366F1),
            onTap: () async {
              await Clipboard.setData(ClipboardData(text: 'magnet:?xt=urn:btih:$hash'));
              toast('已复制磁力链接');
            },
          ),
        if ((item['cache_state'] ?? '') != 'cached' && hash.isNotEmpty)
          AppleGlassSheetAction(
            icon: CupertinoIcons.archivebox_fill,
            title: '立即检查并归档到本地',
            iconColor: const Color(0xFF3B82F6),
            onTap: () => _runBusy('正在刷新 115 挂载并检查归档...', () async {
              await ehBridgeRequest.archiveGallery(gid);
              toast('已执行归档检查');
              await _loadWorks(silent: true);
            }),
          ),
        AppleGlassSheetAction(
          icon: CupertinoIcons.globe,
          title: '在浏览器中打开 E 站原页',
          iconColor: const Color(0xFF64748B),
          onTap: () => ehBridgeRequest.openExternalUrl(sourceUrl),
        ),
        if (workGids != null && workGids.length > 1)
          AppleGlassSheetAction(
            icon: CupertinoIcons.trash_fill,
            title: '整部删除此作品（全部 ${workGids.length} 个版本）',
            subtitle: '同时删除本地漫画文件夹与库内所有合并版本',
            destructive: true,
            onTap: () => _confirmDeleteWholeWork(workGids, coreTitle ?? title),
          ),
        AppleGlassSheetAction(
          icon: CupertinoIcons.delete_solid,
          title: workGids != null && workGids.length > 1 ? '仅删除当前这一版（GID $gid）' : '整部删除此作品（含本地文件）',
          subtitle: isCached ? '同步删除飞牛硬盘上的漫画文件夹' : '从当前画师列表中彻底移除',
          destructive: true,
          onTap: () => _confirmDeleteSingleGallery(gid, title, isCached),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final double topPad = MediaQuery.paddingOf(context).top;
    final double bottomPad = MediaQuery.paddingOf(context).bottom;
    final Map<String, dynamic> author = _author ?? {};
    final int coverGid = int.tryParse('${author['cover_gid'] ?? 0}') ?? 0;
    final String coverUrl = ehBridgeRequest.coverUrl(coverGid);
    final String alias = (author['alias'] ?? '').toString().trim();
    final String rawName = (author['name'] ?? widget.authorId).toString();
    final String displayTitle = alias.isNotEmpty ? alias : rawName;

    final int cachedCount = _works.where((w) => (w['cache_state'] ?? 'uncached') != 'uncached').length;
    final int uncachedCount = _works.length - cachedCount;

    return AppleGlassBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (_loading && _works.isEmpty)
              const Center(child: CupertinoActivityIndicator(radius: 14))
            else if (_error != null && _works.isEmpty)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: AppleGlassCard(
                    padding: const EdgeInsets.all(22),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(CupertinoIcons.exclamationmark_circle, size: 42, color: CupertinoColors.systemRed),
                        const SizedBox(height: 10),
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 14),
                        FilledButton(onPressed: () => _loadWorks(), child: const Text('重新加载')),
                      ],
                    ),
                  ),
                ),
              )
            else
              CustomScrollView(
                physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                slivers: [
                  // Cinematic Apple Music style blurred cover hero
                  SliverToBoxAdapter(
                    child: _buildCinematicHero(context, coverUrl, displayTitle, author, topPad),
                  ),
                  CupertinoSliverRefreshControl(onRefresh: () => _loadWorks(silent: true)),

                  // Optional AI Report Panel (hidden until header extras expanded)
                  if (_showHeaderExtras && author['ai_report'] is Map && (author['ai_report'] as Map).isNotEmpty)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                      sliver: SliverToBoxAdapter(
                        child: _buildAiReportPanel(context, Map<String, dynamic>.from(author['ai_report'] as Map)),
                      ),
                    ),

                  // Native Segmented Control + Compact Filter Bar
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                    sliver: SliverToBoxAdapter(
                      child: _buildTabsAndFilters(
                        context,
                        cachedCount,
                        uncachedCount,
                        _seriesWorks.isNotEmpty ? _seriesWorks.length : _canonicalWorks.length,
                      ),
                    ),
                  ),

                  // Works Content List
                  ..._buildCurrentTabSlivers(context),

                  SliverToBoxAdapter(child: SizedBox(height: bottomPad + 36)),
                ],
              ),

            // Floating Frosted Top Navigation Buttons
            Positioned(
              top: topPad + 8,
              left: 14,
              right: 14,
              child: Row(
                children: [
                  AppleGlassCircleButton(
                    icon: CupertinoIcons.back,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  const Spacer(),
                  AppleGlassCircleButton(
                    icon: _showSearch ? CupertinoIcons.xmark : CupertinoIcons.search,
                    onTap: () {
                      setState(() {
                        _showSearch = !_showSearch;
                        if (!_showSearch) _searchCtrl.clear();
                      });
                    },
                  ),
                  const SizedBox(width: 10),
                  AppleGlassCircleButton(
                    icon: CupertinoIcons.ellipsis,
                    onTap: _openMoreMenu,
                  ),
                ],
              ),
            ),

            // Busy Floating Glass Pill Indicator
            if (_busyAction && _busyMessage != null)
              Positioned(
                top: topPad + 54,
                left: 24,
                right: 24,
                child: Center(
                  child: AppleGlassSurface(
                    borderRadius: 999,
                    blur: 24,
                    elevated: true,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CupertinoActivityIndicator(radius: 8),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            _busyMessage!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppleGlass.primaryText(context)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildCinematicHero(
    BuildContext context,
    String coverUrl,
    String displayTitle,
    Map<String, dynamic> author,
    double topPad,
  ) {
    final bool dark = AppleGlass.isDark(context);
    final Map<String, dynamic> off = _officialInfo ?? {};
    final List<Map<String, dynamic>> related = ((off['related_creators'] as List?) ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final List<Map<String, dynamic>> officialLinks = ((off['official_links'] as List?) ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final List<Map<String, dynamic>> storeSearches = ((off['store_searches'] as List?) ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final String intro = (off['intro'] ?? '').toString().trim();
    final String ns = (author['ns'] ?? 'artist').toString();
    final String nsLabel = ns == 'group' ? '社团 / 团队' : (ns == 'cosplayer' ? 'Coser' : '画师');

    final int curRating = int.tryParse('${author['rating'] ?? 0}') ?? 0;

    return Stack(
      children: [
        // Low-heat gradient scrim over subtle cover tint (Zero real-time BackdropFilter pass)
        if (coverUrl.isNotEmpty)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 290 + topPad,
            child: ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Opacity(
                    opacity: dark ? 0.28 : 0.22,
                    child: ExtendedImage.network(coverUrl, cache: true, fit: BoxFit.cover),
                  ),
                  Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: dark
                            ? [
                                const Color(0xFF07090F).withValues(alpha: 0.42),
                                const Color(0xFF07090F).withValues(alpha: 0.86),
                                const Color(0xFF07090F),
                              ]
                            : [
                                Colors.white.withValues(alpha: 0.45),
                                const Color(0xFFEDF1F8).withValues(alpha: 0.88),
                                const Color(0xFFEDF1F8),
                              ],
                        stops: const [0.0, 0.72, 1.0],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

        // Foreground Hero Card Content
        Padding(
          padding: EdgeInsets.fromLTRB(16, topPad + 56, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Hero(
                    tag: 'eh_author_${widget.authorId}',
                    child: Container(
                      width: 102,
                      height: 138,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        boxShadow: AppleGlass.softShadow(context, elevated: true),
                        border: Border.all(color: Colors.white.withValues(alpha: dark ? 0.18 : 0.9), width: 1),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(17),
                        child: coverUrl.isNotEmpty
                            ? ExtendedImage.network(coverUrl, cache: true, fit: BoxFit.cover)
                            : Container(
                                color: AppleGlass.surfaceSecondary(context),
                                child: const Icon(CupertinoIcons.book_fill, size: 34),
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppleGlassPill(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                          color: AppleGlass.accent(context).withValues(alpha: 0.15),
                          borderColor: AppleGlass.accent(context).withValues(alpha: 0.28),
                          child: Text(
                            nsLabel,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppleGlass.accent(context),
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          displayTitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 23,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.6,
                            height: 1.18,
                            color: AppleGlass.primaryText(context),
                          ),
                        ),
                        const SizedBox(height: 6),
                        AppleGlassPill(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          color: AppleGlass.accent(context).withValues(alpha: dark ? 0.22 : 0.12),
                          borderColor: AppleGlass.accent(context).withValues(alpha: 0.38),
                          onTap: () {
                            final String ns = (author['ns'] ?? '').toString().trim();
                            final String rawName = (author['name'] ?? '').toString().trim();
                            String kw;
                            if (ns.isNotEmpty && rawName.isNotEmpty) {
                              kw = '$ns:"$rawName"';
                            } else if (widget.authorId.contains(':')) {
                              final int idx = widget.authorId.indexOf(':');
                              kw = '${widget.authorId.substring(0, idx)}:"${widget.authorId.substring(idx + 1)}"';
                            } else {
                              kw = 'artist:"${widget.authorId}"';
                            }
                            newSearch(keyword: kw, forceNewRoute: true);
                          },
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(CupertinoIcons.tag_fill, size: 12, color: AppleGlass.accent(context)),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  widget.authorId,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: AppleGlass.accent(context),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(CupertinoIcons.search, size: 11.5, color: AppleGlass.accent(context)),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        // Interactive 1-5 Star Author Rating Bar
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (int star = 1; star <= 5; star++)
                              GestureDetector(
                                onTap: () => _setAuthorRating(star),
                                child: Padding(
                                  padding: const EdgeInsets.only(right: 5),
                                  child: Icon(
                                    star <= curRating ? CupertinoIcons.star_fill : CupertinoIcons.star,
                                    size: 19,
                                    color: star <= curRating
                                        ? const Color(0xFFF59E0B)
                                        : AppleGlass.secondaryText(context).withValues(alpha: 0.45),
                                  ),
                                ),
                              ),
                            const SizedBox(width: 4),
                            Text(
                              curRating > 0 ? '$curRating.0' : '未评分',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: curRating > 0 ? const Color(0xFFD97706) : AppleGlass.secondaryText(context),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        AppleGlassPill(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
                          onTap: () => setState(() => _showHeaderExtras = !_showHeaderExtras),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _showHeaderExtras ? '收起工具与详情' : '工具与详情',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: AppleGlass.secondaryText(context),
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                _showHeaderExtras ? CupertinoIcons.chevron_up : CupertinoIcons.chevron_down,
                                size: 11,
                                color: AppleGlass.secondaryText(context),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),

              if (_showHeaderExtras) ...[
                const SizedBox(height: 10),
                Text(
                  '${_canonicalWorks.length} 部独立作品 · 共 ${_works.length} 画廊',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppleGlass.secondaryText(context),
                  ),
                ),

              if (intro.isNotEmpty) ...[
                const SizedBox(height: 12),
                AppleGlassCard(
                  borderRadius: 14,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  child: Text(
                    intro,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, height: 1.4, color: AppleGlass.secondaryText(context)),
                  ),
                ),
              ],

              // Affiliated Team / Circle Bidirectional Glass Chips
              if (related.isNotEmpty) ...[
                const SizedBox(height: 14),
                SizedBox(
                  height: 36,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: related.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (BuildContext ctx, int i) {
                      final Map<String, dynamic> r = related[i];
                      final String label = (r['alias'] ?? '').toString().isNotEmpty
                          ? r['alias'].toString()
                          : (r['name'] ?? '').toString();
                      final bool fav = r['is_favorited'] == true;
                      return AppleGlassPill(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                        color: const Color(0xFF8B5CF6).withValues(alpha: dark ? 0.22 : 0.12),
                        borderColor: const Color(0xFF8B5CF6).withValues(alpha: 0.35),
                        onTap: () => _openRelatedCreator(r),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              r['ns'] == 'group' ? CupertinoIcons.group_solid : CupertinoIcons.paintbrush_fill,
                              size: 13.5,
                              color: dark ? const Color(0xFFC4B5FD) : const Color(0xFF7C3AED),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '$label · ${r['work_count'] ?? 0}作${fav ? '' : ' +收藏'}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: dark ? const Color(0xFFEDE9FE) : const Color(0xFF5B21B6),
                              ),
                            ),
                            const SizedBox(width: 3),
                            Icon(
                              CupertinoIcons.chevron_forward,
                              size: 12,
                              color: dark ? const Color(0xFFC4B5FD) : const Color(0xFF7C3AED),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],

              // Directly visible AI Quick Action Row + Hidden-by-default Official Tools Toggle
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    AppleGlassPill(
                      padding: const EdgeInsets.symmetric(horizontal: 10.5, vertical: 5.5),
                      color: const Color(0xFF8B5CF6).withValues(alpha: dark ? 0.28 : 0.14),
                      borderColor: const Color(0xFF8B5CF6).withValues(alpha: 0.45),
                      onTap: () => _runBusy('AI 正在对比图像哈希并整理 1+2 系列合集...', () async {
                        final Map<String, dynamic> r = await ehBridgeRequest.runAuthorAiDedup(widget.authorId);
                        toast((r['summary'] ?? 'AI 去重整理完成').toString());
                        await _loadWorks(silent: true);
                      }),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(CupertinoIcons.wand_stars, size: 12.5, color: Color(0xFFA855F7)),
                          SizedBox(width: 4),
                          Text('AI 哈希去重', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFFC084FC))),
                        ],
                      ),
                    ),
                    const SizedBox(width: 7),
                    AppleGlassPill(
                      padding: const EdgeInsets.symmetric(horizontal: 10.5, vertical: 5.5),
                      color: const Color(0xFFAF52DE).withValues(alpha: dark ? 0.24 : 0.12),
                      borderColor: const Color(0xFFAF52DE).withValues(alpha: 0.40),
                      onTap: () => _runBusy('AI 正在按追更偏好同步并分析新作...', () async {
                        final Map<String, dynamic> r = await ehBridgeRequest.runAuthorAiCheck(widget.authorId);
                        final int pushed = int.tryParse('${r['pushed_count'] ?? 0}') ?? 0;
                        toast(pushed > 0 ? 'AI 追更完成：已自推 $pushed 部到 115' : 'AI 追更分析完成');
                        await _loadWorks(silent: true);
                      }),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(CupertinoIcons.sparkles, size: 12.5, color: Color(0xFFC084FC)),
                          SizedBox(width: 4),
                          Text('AI 一键追更', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFFC084FC))),
                        ],
                      ),
                    ),
                    const SizedBox(width: 7),
                    AppleGlassPill(
                      padding: const EdgeInsets.symmetric(horizontal: 10.5, vertical: 5.5),
                      color: const Color(0xFF0A84FF).withValues(alpha: dark ? 0.24 : 0.12),
                      borderColor: const Color(0xFF0A84FF).withValues(alpha: 0.42),
                      onTap: () => showEhBridgeAiChatSheet(
                        context,
                        authorId: widget.authorId,
                        authorName: (author['alias'] ?? '').toString().isNotEmpty
                            ? author['alias'].toString()
                            : (author['name'] ?? widget.authorId).toString(),
                        onMutated: () => _loadWorks(silent: true),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(CupertinoIcons.sparkles, size: 12.5, color: dark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB)),
                          const SizedBox(width: 4),
                          Text(
                            'AI 对话',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: dark ? const Color(0xFF93C5FD) : const Color(0xFF1D4ED8),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 7),
                    AppleGlassPill(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
                      onTap: () => setState(() => _showOfficialTools = !_showOfficialTools),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _showOfficialTools ? CupertinoIcons.chevron_up : CupertinoIcons.chevron_down,
                            size: 11.5,
                            color: AppleGlass.secondaryText(context),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            _showOfficialTools ? '收起官方检索' : '官方检索',
                            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: AppleGlass.secondaryText(context)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (_showOfficialTools) ...[
                const SizedBox(height: 10),
                SizedBox(
                  height: 34,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: AppleGlassPill(
                          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                          color: const Color(0xFF8B5CF6).withValues(alpha: dark ? 0.28 : 0.14),
                          borderColor: const Color(0xFF8B5CF6).withValues(alpha: 0.45),
                          onTap: () => _runBusy('AI 正在检索作者官方主页与正版渠道...', () async {
                            final Map<String, dynamic> r = await ehBridgeRequest.aiSearchAuthorLinks(widget.authorId);
                            final int added = int.tryParse('${r['added_count'] ?? 0}') ?? 0;
                            toast('${r['summary'] ?? 'AI 检索完成'}（新增 $added 条）');
                            await _loadWorks(silent: true);
                          }),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(CupertinoIcons.sparkles, size: 12.5, color: Color(0xFFA855F7)),
                              SizedBox(width: 5),
                              Text('AI 一键检索', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFFC084FC))),
                            ],
                          ),
                        ),
                      ),
                      ...officialLinks.map((Map<String, dynamic> lk) {
                        final String plat = (lk['platform'] ?? lk['label'] ?? '').toString();
                        final bool isStore = (lk['cls'] ?? '') == 'plat-store';
                        final Color tint = isStore ? const Color(0xFF10B981) : const Color(0xFF0A84FF);
                        return Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: AppleGlassPill(
                            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                            color: tint.withValues(alpha: dark ? 0.20 : 0.12),
                            borderColor: tint.withValues(alpha: 0.35),
                            onTap: () => ehBridgeRequest.openExternalUrl((lk['url'] ?? '').toString()),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  isStore ? CupertinoIcons.bag_fill : CupertinoIcons.link,
                                  size: 12.5,
                                  color: tint,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  (lk['label'] ?? plat).toString(),
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: dark ? Colors.white : tint,
                                  ),
                                ),
                                const SizedBox(width: 3),
                                Icon(CupertinoIcons.arrow_up_right, size: 11, color: tint),
                              ],
                            ),
                          ),
                        );
                      }),
                      ...storeSearches.map((Map<String, dynamic> st) {
                        return Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: AppleGlassPill(
                            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                            onTap: () => ehBridgeRequest.openExternalUrl((st['url'] ?? '').toString()),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(CupertinoIcons.search, size: 11.5, color: AppleGlass.secondaryText(context)),
                                const SizedBox(width: 4),
                                Text(
                                  (st['label'] ?? '').toString(),
                                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: AppleGlass.primaryText(context)),
                                ),
                              ],
                            ),
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ],
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAiReportPanel(BuildContext context, Map<String, dynamic> report) {
    final bool dark = AppleGlass.isDark(context);
    final List<Map<String, dynamic>> recs = ((report['recommend_cache'] ?? report['recommended_chinese_to_cache']) as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final List<Map<String, dynamic>> missing = ((report['missing_chinese'] ?? report['missing_chinese_works']) as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final int autoPushed = int.tryParse('${report['pushed_count'] ?? 0}') ?? 0;

    return AppleGlassCard(
      borderRadius: 18,
      tintColor: const Color(0xFF7C3AED).withValues(alpha: dark ? 0.18 : 0.08),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(CupertinoIcons.sparkles, size: 16, color: Color(0xFFA855F7)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  (report['summary'] ?? 'AI 追更分析结果').toString(),
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppleGlass.primaryText(context)),
                ),
              ),
              if (autoPushed > 0) ...[
                const SizedBox(width: 6),
                _miniTag('已自推 $autoPushed部', const Color(0xFF10B981)),
              ],
            ],
          ),
          if (recs.isNotEmpty) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Text('符合偏好待缓存 (${recs.length})', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF10B981))),
                ),
                AppleGlassPill(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  color: const Color(0xFF8B5CF6),
                  borderColor: Colors.transparent,
                  onTap: () => _runBusy('正在将 ${recs.length} 部 AI 推荐新作推入 115...', () async {
                    int ok = 0;
                    for (final Map<String, dynamic> r in recs) {
                      final int g = int.tryParse('${r['gid']}') ?? 0;
                      if (g > 0) {
                        try {
                          await ehBridgeRequest.pushGalleryTo115(g);
                          ok++;
                        } catch (_) {}
                      }
                    }
                    toast('⚡ 已推入 $ok / ${recs.length} 部推荐新作到 115');
                    await _loadWorks(silent: true);
                  }),
                  child: const Text('一键推全部', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white)),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ...recs.take(5).map((r) {
              final int gid = int.tryParse('${r['gid']}') ?? 0;
              return Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        (r['work_title'] ?? r['title'] ?? 'GID $gid').toString(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: AppleGlass.primaryText(context)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    AppleGlassPill(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      color: AppleGlass.accent(context),
                      onTap: () => _cache115(gid),
                      child: const Text('推 115', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white)),
                    ),
                  ],
                ),
              );
            }),
          ],
          if (missing.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('暂无汉化 / 缺失中文 (${missing.length})', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFFF59E0B))),
            const SizedBox(height: 4),
            ...missing.take(4).map((m) => Text(
                  '• ${m['work_title'] ?? 'GID ${m['gid']}'} (${m['available_lang'] ?? '外语'})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: AppleGlass.secondaryText(context)),
                )),
          ],
        ],
      ),
    );
  }

  Widget _buildTabsAndFilters(BuildContext context, int cachedCnt, int uncachedCnt, int canonicalCnt) {
    final bool dark = AppleGlass.isDark(context);
    final Color accent = AppleGlass.accent(context);

    Widget uncChip(String val, String label) {
      final bool active = _uncFilter == val;
      return AppleGlassPill(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5.5),
        color: active ? accent.withValues(alpha: dark ? 0.28 : 0.14) : null,
        borderColor: active ? accent.withValues(alpha: 0.45) : null,
        onTap: () => setState(() => _uncFilter = val),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            color: active ? accent : AppleGlass.secondaryText(context),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: double.infinity,
          child: CupertinoSlidingSegmentedControl<String>(
            groupValue: _tab,
            thumbColor: dark ? const Color(0xFF283044) : Colors.white,
            backgroundColor: dark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFF0F172A).withValues(alpha: 0.065),
            children: {
              'cached': Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Text('已缓存 ($cachedCnt)', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              ),
              'uncached': Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Text('未缓存 ($uncachedCnt)', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              ),
              'works': Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Text('作品列表 ($canonicalCnt)', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              ),
            },
            onValueChanged: (String? v) {
              if (v != null) {
                HapticFeedback.selectionClick();
                setState(() => _tab = v);
              }
            },
          ),
        ),
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              if (_tab != 'cached') ...[
                uncChip('uncensored', '无修正'),
                const SizedBox(width: 6),
                uncChip('all', '不限'),
                const SizedBox(width: 6),
                uncChip('censored', '有码'),
                const SizedBox(width: 10),
                AppleGlassPill(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5.5),
                  color: _onlyChinese ? const Color(0xFFF59E0B).withValues(alpha: dark ? 0.24 : 0.15) : null,
                  borderColor: _onlyChinese ? const Color(0xFFF59E0B).withValues(alpha: 0.45) : null,
                  onTap: () => setState(() => _onlyChinese = !_onlyChinese),
                  child: Text(
                    _onlyChinese ? '✓ 仅中文' : '全部语言',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: _onlyChinese ? FontWeight.w700 : FontWeight.w500,
                      color: _onlyChinese ? const Color(0xFFD97706) : AppleGlass.secondaryText(context),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              AppleGlassPill(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5.5),
                color: _foldSeries ? const Color(0xFF8B5CF6).withValues(alpha: dark ? 0.24 : 0.14) : null,
                borderColor: _foldSeries ? const Color(0xFF8B5CF6).withValues(alpha: 0.45) : null,
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _foldSeries = !_foldSeries);
                },
                child: Text(
                  _foldSeries ? '📚 系列合并' : '📄 平铺单本',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: _foldSeries ? FontWeight.w700 : FontWeight.w500,
                    color: _foldSeries ? (dark ? const Color(0xFFC4B5FD) : const Color(0xFF6D28D9)) : AppleGlass.secondaryText(context),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              AppleGlassPill(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5.5),
                onTap: _showWorkSortSheet,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _workSortLabel,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppleGlass.primaryText(context)),
                    ),
                    const SizedBox(width: 3),
                    Icon(CupertinoIcons.chevron_down, size: 11, color: AppleGlass.secondaryText(context)),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              AppleGlassPill(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5.5),
                color: const Color(0xFF10B981).withValues(alpha: dark ? 0.25 : 0.15),
                borderColor: const Color(0xFF10B981).withValues(alpha: 0.45),
                onTap: _cacheZhUncensoredLargest,
                child: Text(
                  '⚡ 下载中文无修正(最大版)',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: dark ? const Color(0xFF6EE7B7) : const Color(0xFF047857),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_showSearch) ...[
          const SizedBox(height: 10),
          CupertinoSearchTextField(
            controller: _searchCtrl,
            placeholder: '搜索作品标题、标签或自改标签...',
            onChanged: (_) => setState(() {}),
            style: TextStyle(color: AppleGlass.primaryText(context), fontSize: 14),
          ),
        ],
      ],
    );
  }

  String get _workSortLabel {
    switch (_workSort) {
      case 'posted_asc':
        return '发布(旧→新)';
      case 'created_desc':
        return '添加日期(新)';
      case 'created_asc':
        return '添加日期(旧)';
      case 'title_asc':
        return '按名字(A→Z)';
      case 'title_desc':
        return '按名字(倒序)';
      case 'pages_desc':
        return '按页数最多';
      default:
        return '发布(新→旧)';
    }
  }

  void _showWorkSortSheet() {
    showAppleGlassActionSheet(
      context: context,
      title: '作品排序方式',
      subtitle: '适用于已缓存、未缓存与系列列表',
      actions: [
        for (final List<String> opt in const [
          ['posted_desc', 'E站发布时间（最新优先）'],
          ['posted_asc', 'E站发布时间（最早优先）'],
          ['created_desc', '添加/入库日期（最新优先）'],
          ['created_asc', '添加/入库日期（最早优先）'],
          ['title_asc', '按作品名称（A → Z / 日中文）'],
          ['title_desc', '按作品名称（倒序）'],
          ['pages_desc', '按页数（最多优先）'],
        ])
          AppleGlassSheetAction(
            icon: _workSort == opt[0] ? CupertinoIcons.checkmark : CupertinoIcons.layers_alt_fill,
            title: opt[1],
            iconColor: _workSort == opt[0] ? AppleGlass.accent(context) : AppleGlass.secondaryText(context),
            onTap: () => setState(() => _workSort = opt[0]),
          ),
      ],
    );
  }

  void _sortSeriesItems(List<Map<String, dynamic>> arr) {
    String titleOf(Map<String, dynamic> x) => (x['series_title'] ?? '').toString().toLowerCase();
    int postedOf(Map<String, dynamic> x) => int.tryParse('${x['latest_posted'] ?? 0}') ?? 0;
    String createdOf(Map<String, dynamic> x) => (x['latest_created_at'] ?? '').toString();
    int pagesOf(Map<String, dynamic> x) => int.tryParse('${x['max_pages'] ?? 0}') ?? 0;

    arr.sort((a, b) {
      switch (_workSort) {
        case 'posted_asc':
          return postedOf(a).compareTo(postedOf(b));
        case 'created_desc':
          return createdOf(b).compareTo(createdOf(a));
        case 'created_asc':
          return createdOf(a).compareTo(createdOf(b));
        case 'title_asc':
          return titleOf(a).compareTo(titleOf(b));
        case 'title_desc':
          return titleOf(b).compareTo(titleOf(a));
        case 'pages_desc':
          return pagesOf(b).compareTo(pagesOf(a));
        default:
          return postedOf(b).compareTo(postedOf(a));
      }
    });
  }

  void _sortRawGalleryItems(List<Map<String, dynamic>> arr) {
    String titleOf(Map<String, dynamic> x) => ((x['title_jpn'] ?? '').toString().isNotEmpty ? x['title_jpn'] : x['title'] ?? '').toString().toLowerCase();
    int postedOf(Map<String, dynamic> x) => int.tryParse('${x['posted'] ?? 0}') ?? 0;
    String createdOf(Map<String, dynamic> x) => (x['created_at'] ?? '').toString();
    int pagesOf(Map<String, dynamic> x) => int.tryParse('${x['filecount'] ?? 0}') ?? 0;

    arr.sort((a, b) {
      switch (_workSort) {
        case 'posted_asc':
          return postedOf(a).compareTo(postedOf(b));
        case 'created_desc':
          return createdOf(b).compareTo(createdOf(a));
        case 'created_asc':
          return createdOf(a).compareTo(createdOf(b));
        case 'title_asc':
          return titleOf(a).compareTo(titleOf(b));
        case 'title_desc':
          return titleOf(b).compareTo(titleOf(a));
        case 'pages_desc':
          return pagesOf(b).compareTo(pagesOf(a));
        default:
          return postedOf(b).compareTo(postedOf(a));
      }
    });
  }

  List<Widget> _buildCurrentTabSlivers(BuildContext context) {
    final String q = _searchCtrl.text.trim().toLowerCase();

    if (_foldSeries || _tab == 'works') {
      final List<Map<String, dynamic>> list = [];
      int beforeUnc = 0;

      for (final Map<String, dynamic> s in _seriesWorks) {
        final List rawParts = (s['parts'] as List?) ?? [];
        List<Map<String, dynamic>> tabParts = [];
        for (final dynamic pt in rawParts) {
          if (pt is! Map || pt['work'] is! Map) continue;
          final Map<String, dynamic> w = Map<String, dynamic>.from(pt['work'] as Map);
          final bool cachedOrDl = w['has_cached'] == true || w['has_downloading'] == true;
          if (_tab == 'cached' && !cachedOrDl) continue;
          if (_tab == 'uncached') {
            if (cachedOrDl) continue;
            if (_onlyChinese && w['has_chinese'] != true) continue;
          }
          if (_tab == 'works' && _onlyChinese && w['has_chinese'] != true) continue;
          tabParts.add({'part_label': pt['part_label'] ?? '', 'work': w});
        }
        if (tabParts.isEmpty) continue;
        beforeUnc++;

        tabParts = tabParts.where((pt) {
          final Map<String, dynamic> w = pt['work'] as Map<String, dynamic>;
          if (_tab != 'cached') {
            if (_uncFilter == 'uncensored' && w['effective_uncensored'] != true) return false;
            if (_uncFilter == 'censored' && w['effective_uncensored'] == true) return false;
          }
          if (q.isNotEmpty) {
            final String hay = '${s['series_title'] ?? ''} ${w['canonical_title'] ?? ''} ${w['variants'] ?? ''}'.toLowerCase();
            if (!hay.contains(q)) return false;
          }
          return true;
        }).toList();
        if (tabParts.isEmpty) continue;

        final List<String> labels = tabParts.map((p) => (p['part_label'] ?? '#').toString()).toList();
        final String badge = tabParts.length <= 1
            ? ''
            : (labels.length <= 4 && labels.every((l) => l.length <= 5)
                ? labels.join('+')
                : '${labels.first}..${labels.last} 共${tabParts.length}部');
        int maxPosted = 0;
        String maxCreated = '';
        int maxPages = 0;
        int totalVars = 0;
        int cachedCnt = 0;
        int dlCnt = 0;
        final List<int> uncachedGids = [];
        int coverGid = int.tryParse('${s['best_cover_gid'] ?? 0}') ?? 0;

        for (final Map<String, dynamic> pt in tabParts) {
          final Map<String, dynamic> w = pt['work'] as Map<String, dynamic>;
          if (w['has_cached'] == true) {
            cachedCnt++;
            final Map? cv = w['cached_variant'] as Map?;
            if (cv != null && coverGid == (int.tryParse('${s['best_cover_gid'] ?? 0}') ?? 0)) {
              coverGid = int.tryParse('${cv['gid'] ?? coverGid}') ?? coverGid;
            }
          }
          if (w['has_downloading'] == true) dlCnt++;
          totalVars += ((w['variants'] as List?) ?? []).length;
          final int wp = int.tryParse('${w['latest_posted'] ?? 0}') ?? 0;
          if (wp > maxPosted) maxPosted = wp;
          final String wc = (w['latest_created_at'] ?? '').toString();
          if (wc.compareTo(maxCreated) > 0) maxCreated = wc;
          final int mpg = int.tryParse('${w['max_pages'] ?? 0}') ?? 0;
          if (mpg > maxPages) maxPages = mpg;
          final Map? rec = (w['recommended_cache_variant'] ?? w['best_variant']) as Map?;
          if (w['has_cached'] != true && w['has_downloading'] != true && rec != null && (rec['torrent_hash'] ?? '').toString().isNotEmpty) {
            final int gid = int.tryParse('${rec['gid']}') ?? 0;
            if (gid > 0) uncachedGids.add(gid);
          }
        }
        if (tabParts.length == 1) {
          final Map<String, dynamic> w = tabParts.first['work'] as Map<String, dynamic>;
          final Map? repV = (w['cached_variant'] ?? w['recommended_cache_variant'] ?? w['best_variant']) as Map?;
          if (repV != null) coverGid = int.tryParse('${repV['gid']}') ?? coverGid;
        }

        list.add({
          ...s,
          'is_series': tabParts.length > 1,
          'part_count': tabParts.length,
          'series_badge': badge,
          'best_cover_gid': coverGid,
          'cached_parts_count': cachedCnt,
          'downloading_parts_count': dlCnt,
          'total_variants_count': totalVars,
          'has_cached': cachedCnt > 0,
          'has_downloading': dlCnt > 0,
          'effective_uncensored': tabParts.any((p) => (p['work'] as Map)['effective_uncensored'] == true),
          'has_chinese': tabParts.any((p) => (p['work'] as Map)['has_chinese'] == true),
          'latest_posted': maxPosted,
          'latest_created_at': maxCreated,
          'max_pages': maxPages,
          'recommended_uncached_gids': uncachedGids,
          'parts': tabParts,
        });
      }

      _sortSeriesItems(list);

      final List<int> pushableGids = [];
      for (final Map<String, dynamic> s in list) {
        final List parts = (s['parts'] as List?) ?? [];
        for (final dynamic pt in parts) {
          if (pt is! Map || pt['work'] is! Map) continue;
          final Map w = pt['work'] as Map;
          if (w['has_cached'] != true && w['has_downloading'] != true && w['recommended_cache_variant'] is Map) {
            final Map rec = w['recommended_cache_variant'] as Map;
            if ((rec['torrent_hash'] ?? '').toString().isNotEmpty) {
              final int gid = int.tryParse('${rec['gid']}') ?? 0;
              if (gid > 0) pushableGids.add(gid);
            }
          }
        }
      }

      final int hidden = beforeUnc - list.length;
      return [
        if (_tab == 'works' && pushableGids.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            sliver: SliverToBoxAdapter(
              child: AppleGlassCard(
                borderRadius: 16,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                onTap: () => _batchCache115(pushableGids),
                child: Row(
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: AppleGlass.accent(context).withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(CupertinoIcons.bolt_fill, size: 17, color: AppleGlass.accent(context)),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '一键优选推送 ${pushableGids.length} 部待缓存作品',
                            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppleGlass.primaryText(context)),
                          ),
                          Text(
                            '优先：无修正 ▸ 中文 ▸ 大体积',
                            style: TextStyle(fontSize: 11.5, color: AppleGlass.secondaryText(context)),
                          ),
                        ],
                      ),
                    ),
                    Icon(CupertinoIcons.chevron_forward, size: 15, color: AppleGlass.accent(context)),
                  ],
                ),
              ),
            ),
          ),
        if (hidden > 0 && _tab != 'cached' && _uncFilter != 'all' && q.isEmpty)
          _buildHiddenFilterHintSliver(context, hidden),
        if (list.isEmpty)
          _buildEmptyWorksSliver(context)
        else
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverList.separated(
              itemCount: list.length,
              separatorBuilder: (_, __) => const SizedBox(height: 12),
              itemBuilder: (BuildContext ctx, int i) => _buildSeriesOrWorkCard(
                ctx,
                list[i],
                hideVariantCounts: _tab == 'cached',
              ),
            ),
          ),
      ];
    }

    // Flat single-work mode (_foldSeries == false)
    List<Map<String, dynamic>> list = _works.where((w) {
      final bool isCachedSide = (w['cache_state'] ?? 'uncached') != 'uncached';
      return _tab == 'cached' ? isCachedSide : !isCachedSide;
    }).toList();

    _sortRawGalleryItems(list);

    if (_tab == 'uncached' && _onlyChinese) {
      list = list.where((w) => w['is_chinese'] == true).toList();
    }
    final int beforeUnc = list.length;
    if (_tab != 'cached') {
      if (_uncFilter == 'uncensored') {
        list = list.where((w) => w['effective_uncensored'] == true).toList();
      } else if (_uncFilter == 'censored') {
        list = list.where((w) => w['effective_uncensored'] != true).toList();
      }
    }
    if (q.isNotEmpty) {
      list = list.where((w) {
        final String hay = '${w['title'] ?? ''} ${w['title_jpn'] ?? ''} ${w['gid'] ?? ''} ${w['tags_zh'] ?? ''} ${w['custom_tags'] ?? ''}'.toLowerCase();
        return hay.contains(q);
      }).toList();
    }

    final int hidden = beforeUnc - list.length;
    return [
      if (hidden > 0 && _tab != 'cached' && _uncFilter != 'all' && q.isEmpty)
        _buildHiddenFilterHintSliver(context, hidden),
      if (list.isEmpty)
        _buildEmptyWorksSliver(context)
      else
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverList.separated(
            itemCount: list.length,
            separatorBuilder: (_, __) => const SizedBox(height: 12),
            itemBuilder: (BuildContext ctx, int i) => _buildGalleryWorkCard(ctx, list[i]),
          ),
        ),
    ];
  }

  Widget _buildHiddenFilterHintSliver(BuildContext context, int hidden) {
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      sliver: SliverToBoxAdapter(
        child: AppleGlassCard(
          borderRadius: 14,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '当前筛选隐藏了 $hidden 部作品',
                  style: TextStyle(fontSize: 12, color: AppleGlass.secondaryText(context)),
                ),
              ),
              GestureDetector(
                onTap: () => setState(() => _uncFilter = 'all'),
                child: Text(
                  '查看全部',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppleGlass.accent(context)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyWorksSliver(BuildContext context) {
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      sliver: SliverToBoxAdapter(
        child: AppleGlassCard(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 34),
          child: Column(
            children: [
              Icon(CupertinoIcons.collections, size: 36, color: AppleGlass.secondaryText(context).withValues(alpha: 0.5)),
              const SizedBox(height: 10),
              Text(
                '当前筛选下暂无作品',
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppleGlass.primaryText(context)),
              ),
              const SizedBox(height: 4),
              Text(
                '可尝试切换上方「不限」或关闭「仅中文」查看全部',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: AppleGlass.secondaryText(context)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildUncBadge(Map<String, dynamic> item) {
    final String c = (item['custom_uncensored'] ?? '').toString();
    if (c == 'ai_decensored') {
      return _miniTag('✨ AI无修正', const Color(0xFFF59E0B));
    }
    if (c == 'manual_uncensored') {
      return _miniTag('自标无修正', const Color(0xFF0EA5E9));
    }
    if (c == 'force_censored') {
      return _miniTag('有码', const Color(0xFF64748B));
    }
    if (item['is_uncensored'] == true) {
      return _miniTag(item['uncensored_type'] == 'decensored' ? '去码' : '无修正', const Color(0xFF10B981));
    }
    return const SizedBox.shrink();
  }

  Widget _miniTag(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.35), width: 0.5),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: color, height: 1.1),
      ),
    );
  }

  Widget _buildGalleryWorkCard(BuildContext context, Map<String, dynamic> item) {
    final int gid = int.tryParse('${item['gid']}') ?? 0;
    final String st = (item['cache_state'] ?? 'uncached').toString();
    final String title = ((item['title_jpn'] ?? '').toString().isNotEmpty ? item['title_jpn'] : item['title'] ?? '').toString();
    final String hash = (item['torrent_hash'] ?? '').toString();
    final bool isCached = st == 'cached' && (item['local_path'] ?? '').toString().isNotEmpty;
    final bool isActive = st == 'downloading_115' || st == 'ready_to_archive' || st == 'archiving';
    final int pct = st == 'downloading_115' ? (int.tryParse('${item['progress_115'] ?? 0}') ?? 0) : 100;

    return AppleGlassCard(
      borderRadius: 20,
      padding: const EdgeInsets.all(11),
      onTap: isCached
          ? () => _openReader(gid, title)
          : () => _openWorkActions(item),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(13),
            child: ExtendedImage.network(
              ehBridgeRequest.coverUrl(gid),
              width: 84,
              height: 118,
              cache: true,
              fit: BoxFit.cover,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 5,
                  runSpacing: 4,
                  children: [
                    if (isCached) _miniTag('已归档', const Color(0xFF10B981)),
                    if (isActive) _miniTag('115 $pct%', const Color(0xFF0A84FF)),
                    if (item['is_chinese'] == true) _miniTag('中文', const Color(0xFFF59E0B)),
                    _buildUncBadge(item),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                    height: 1.28,
                    color: AppleGlass.primaryText(context),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${item['filecount'] ?? 0} 页 · ★${item['rating'] ?? '-'} · ${item['torrent_size'] ?? '无种子'}',
                  style: TextStyle(fontSize: 11.5, color: AppleGlass.secondaryText(context)),
                ),
                if (isActive) ...[
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: LinearProgressIndicator(
                      value: (pct / 100.0).clamp(0.05, 1.0),
                      minHeight: 5,
                      backgroundColor: AppleGlass.surfaceSecondary(context),
                      valueColor: AlwaysStoppedAnimation<Color>(AppleGlass.accent(context)),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    if (isCached)
                      AppleGlassPill(
                        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6.5),
                        color: const Color(0xFF10B981),
                        borderColor: Colors.transparent,
                        onTap: () => _openReader(gid, title),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(CupertinoIcons.book_fill, size: 13, color: Colors.white),
                            SizedBox(width: 5),
                            Text('阅读', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white)),
                          ],
                        ),
                      )
                    else if (!isActive && hash.isNotEmpty)
                      AppleGlassPill(
                        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6.5),
                        color: AppleGlass.accent(context),
                        borderColor: Colors.transparent,
                        onTap: () => _cache115(gid),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(CupertinoIcons.cloud_download_fill, size: 13, color: Colors.white),
                            SizedBox(width: 5),
                            Text('115 缓存', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white)),
                          ],
                        ),
                      ),
                    const Spacer(),
                    AppleGlassCircleButton(
                      icon: CupertinoIcons.ellipsis,
                      size: 30,
                      iconSize: 15,
                      onTap: () => _openWorkActions(item),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCanonicalWorkCard(BuildContext context, Map<String, dynamic> work, {bool hideVariantCounts = false}) {
    final String key = (work['canonical_key'] ?? work['canonical_title'] ?? '').toString();
    final String title = (work['canonical_title'] ?? '').toString();
    final Map<String, dynamic> best = Map<String, dynamic>.from((work['best_variant'] as Map?) ?? {});
    final Map<String, dynamic>? cached = work['cached_variant'] is Map
        ? Map<String, dynamic>.from(work['cached_variant'] as Map)
        : null;
    final Map<String, dynamic> rec = work['recommended_cache_variant'] is Map
        ? Map<String, dynamic>.from(work['recommended_cache_variant'] as Map)
        : best;
    final List<Map<String, dynamic>> variants = ((work['variants'] as List?) ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    final int bestGid = int.tryParse('${best['gid']}') ?? 0;
    final int recGid = int.tryParse('${rec['gid']}') ?? bestGid;
    final int cachedGid = int.tryParse('${cached?['gid'] ?? 0}') ?? 0;
    final bool hasCached = cached != null && (cached['local_path'] ?? '').toString().isNotEmpty;
    final bool hasDownloading = work['has_downloading'] == true;
    final bool expanded = _expandedCanonical.contains(key);

    return AppleGlassCard(
      borderRadius: 20,
      padding: const EdgeInsets.all(11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                onTap: hasCached ? () => _openReader(cachedGid, title) : null,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(13),
                  child: ExtendedImage.network(
                    ehBridgeRequest.coverUrl(bestGid),
                    width: 84,
                    height: 118,
                    cache: true,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 5,
                      runSpacing: 4,
                      children: [
                        if (hasCached) _miniTag('已缓存', const Color(0xFF10B981)),
                        if (hasDownloading) _miniTag('缓存中', const Color(0xFF0A84FF)),
                        if (!hideVariantCounts && variants.length > 1) _miniTag('合并 ${variants.length} 版', const Color(0xFF8B5CF6)),
                        if (rec['is_chinese'] == true) _miniTag('中文', const Color(0xFFF59E0B)),
                        _buildUncBadge(cached ?? rec),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.25,
                        height: 1.25,
                        color: AppleGlass.primaryText(context),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '优选：${rec['filecount'] ?? 0} 页 · ★${rec['rating'] ?? '-'} · ${rec['torrent_size'] ?? '未知'}',
                      style: TextStyle(fontSize: 11.5, color: AppleGlass.secondaryText(context)),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        if (hasCached)
                          AppleGlassPill(
                            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6.5),
                            color: const Color(0xFF10B981),
                            borderColor: Colors.transparent,
                            onTap: () => _openReader(cachedGid, title),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(CupertinoIcons.book_fill, size: 13, color: Colors.white),
                                SizedBox(width: 5),
                                Text('阅读', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white)),
                              ],
                            ),
                          )
                        else if (!hasDownloading && (rec['torrent_hash'] ?? '').toString().isNotEmpty)
                          AppleGlassPill(
                            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6.5),
                            color: AppleGlass.accent(context),
                            borderColor: Colors.transparent,
                            onTap: () => _cache115(recGid),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(CupertinoIcons.cloud_download_fill, size: 13, color: Colors.white),
                                SizedBox(width: 5),
                                Text('优选缓存', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white)),
                              ],
                            ),
                          ),
                        const Spacer(),
                        if (!hideVariantCounts && variants.length > 1)
                          AppleGlassPill(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                            onTap: () {
                              setState(() {
                                if (expanded) {
                                  _expandedCanonical.remove(key);
                                } else {
                                  _expandedCanonical.add(key);
                                }
                              });
                            },
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text('${variants.length} 版', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppleGlass.secondaryText(context))),
                                Icon(
                                  expanded ? CupertinoIcons.chevron_up : CupertinoIcons.chevron_down,
                                  size: 12,
                                  color: AppleGlass.secondaryText(context),
                                ),
                              ],
                            ),
                          ),
                        const SizedBox(width: 6),
                        AppleGlassCircleButton(
                          icon: CupertinoIcons.ellipsis,
                          size: 30,
                          iconSize: 15,
                          onTap: () => _openWorkActions(
                            cached ?? rec,
                            coreTitle: title,
                            workGids: variants.map((v) => int.tryParse('${v['gid']}') ?? 0).where((x) => x > 0).toList(),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (expanded && variants.length > 1) ...[
            const SizedBox(height: 10),
            Divider(height: 0.5, color: AppleGlass.borderSubtle(context)),
            const SizedBox(height: 8),
            ...List.generate(variants.length, (int idx) {
              final Map<String, dynamic> v = variants[idx];
              final int vGid = int.tryParse('${v['gid']}') ?? 0;
              final bool vCached = (v['cache_state'] ?? '') == 'cached' && (v['local_path'] ?? '').toString().isNotEmpty;
              return Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '#${idx + 1} ${v['title_jpn'] ?? v['title'] ?? ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppleGlass.primaryText(context)),
                          ),
                          Text(
                            '${v['effective_uncensored'] == true ? '无修正 · ' : ''}${v['is_chinese'] == true ? '中文 · ' : ''}${v['filecount'] ?? 0}页 · ${v['torrent_size'] ?? '无种子'}',
                            style: TextStyle(fontSize: 10.5, color: AppleGlass.secondaryText(context)),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (vCached)
                      AppleGlassPill(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                        color: const Color(0xFF10B981).withValues(alpha: 0.16),
                        onTap: () => _openReader(vGid, (v['title_jpn'] ?? v['title'] ?? '').toString()),
                        child: const Text('阅读', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF10B981))),
                      )
                    else if ((v['torrent_hash'] ?? '').toString().isNotEmpty)
                      AppleGlassPill(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                        onTap: () => _cache115(vGid),
                        child: Text('推 115', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppleGlass.accent(context))),
                      ),
                    const SizedBox(width: 6),
                    GestureDetector(
                      onTap: () => _confirmDeleteSingleGallery(
                        vGid,
                        (v['title_jpn'] ?? v['title'] ?? 'GID $vGid').toString(),
                        vCached,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(
                          CupertinoIcons.trash,
                          size: 15,
                          color: CupertinoColors.systemRed.withValues(alpha: 0.85),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  Widget _buildSeriesOrWorkCard(BuildContext context, Map<String, dynamic> swork, {bool hideVariantCounts = false}) {
    final List<Map<String, dynamic>> parts = ((swork['parts'] as List?) ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    if (swork['is_series'] != true || parts.length <= 1) {
      if (parts.isNotEmpty && parts.first['work'] is Map) {
        return _buildCanonicalWorkCard(
          context,
          Map<String, dynamic>.from(parts.first['work'] as Map),
          hideVariantCounts: hideVariantCounts,
        );
      }
      return const SizedBox.shrink();
    }

    final String skey = (swork['series_key'] ?? swork['series_title'] ?? '').toString();
    final String title = (swork['series_title'] ?? '').toString();
    final String badge = (swork['series_badge'] ?? '').toString();
    final int partCount = int.tryParse('${swork['part_count'] ?? parts.length}') ?? parts.length;
    final int cachedParts = int.tryParse('${swork['cached_parts_count'] ?? 0}') ?? 0;
    final int coverGid = int.tryParse('${swork['best_cover_gid'] ?? 0}') ?? 0;
    final List<int> missingGids = ((swork['recommended_uncached_gids'] as List?) ?? [])
        .map((e) => int.tryParse('$e') ?? 0)
        .where((x) => x > 0)
        .toList();
    final List<int> allSeriesGids = [];
    for (final pt in parts) {
      final Map w = (pt['work'] as Map?) ?? {};
      for (final dynamic v in (w['variants'] as List?) ?? []) {
        if (v is Map) {
          final int g = int.tryParse('${v['gid']}') ?? 0;
          if (g > 0) allSeriesGids.add(g);
        }
      }
    }
    final bool expanded = _expandedSeries.contains(skey);
    final bool dark = AppleGlass.isDark(context);

    return AppleGlassCard(
      borderRadius: 20,
      tintColor: const Color(0xFF7C3AED).withValues(alpha: dark ? 0.14 : 0.05),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(13),
                child: ExtendedImage.network(
                  ehBridgeRequest.coverUrl(coverGid),
                  width: 82,
                  height: 114,
                  cache: true,
                  fit: BoxFit.cover,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 5,
                      runSpacing: 4,
                      children: [
                        _miniTag('系列 $badge', const Color(0xFF8B5CF6)),
                        if (!hideVariantCounts)
                          _miniTag(
                            cachedParts == partCount ? '全系列已缓 $cachedParts/$partCount' : '已缓 $cachedParts/$partCount部',
                            cachedParts == partCount ? const Color(0xFF10B981) : const Color(0xFF0A84FF),
                          ),
                        if (swork['has_chinese'] == true) _miniTag('中文', const Color(0xFFF59E0B)),
                        if (swork['effective_uncensored'] == true) _miniTag('无修正', const Color(0xFF10B981)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.25,
                        height: 1.25,
                        color: AppleGlass.primaryText(context),
                      ),
                    ),
                    if (!hideVariantCounts) ...[
                      const SizedBox(height: 4),
                      Text(
                        '共 $partCount 部连载分话${swork['grouping_basis'] == 'ai-series' ? ' · AI系列识别' : ''}',
                        style: TextStyle(fontSize: 11.5, color: AppleGlass.secondaryText(context)),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: parts.map((pt) {
                        final Map<String, dynamic> w = Map<String, dynamic>.from((pt['work'] as Map?) ?? {});
                        final String lbl = (pt['part_label'] ?? '#').toString();
                        final Map? cachedV = w['cached_variant'] as Map?;
                        final Map? recV = (w['recommended_cache_variant'] ?? w['best_variant']) as Map?;
                        final bool isCached = cachedV != null && (cachedV['local_path'] ?? '').toString().isNotEmpty;
                        final bool isDl = w['has_downloading'] == true;
                        final int recGid = int.tryParse('${recV?['gid'] ?? 0}') ?? 0;
                        final int cGid = int.tryParse('${cachedV?['gid'] ?? 0}') ?? 0;
                        final int pages = int.tryParse('${(cachedV ?? recV)?['filecount'] ?? 0}') ?? 0;

                        if (isCached) {
                          return AppleGlassPill(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            color: const Color(0xFF10B981).withValues(alpha: dark ? 0.25 : 0.14),
                            borderColor: const Color(0xFF10B981).withValues(alpha: 0.45),
                            onTap: () => _openReader(cGid, (w['canonical_title'] ?? title).toString()),
                            child: Text(
                              '📖 $lbl · ${pages}p',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: dark ? const Color(0xFF6EE7B7) : const Color(0xFF047857),
                              ),
                            ),
                          );
                        }
                        if (isDl) {
                          return _miniTag('☁️ $lbl 缓存中', const Color(0xFF0A84FF));
                        }
                        if (recGid > 0 && (recV?['torrent_hash'] ?? '').toString().isNotEmpty) {
                          return AppleGlassPill(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            color: AppleGlass.accent(context).withValues(alpha: dark ? 0.24 : 0.12),
                            borderColor: AppleGlass.accent(context).withValues(alpha: 0.4),
                            onTap: () => _cache115(recGid),
                            child: Text(
                              '☁️ $lbl · ${pages}p',
                              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppleGlass.accent(context)),
                            ),
                          );
                        }
                        return _miniTag('$lbl 无种子', const Color(0xFF64748B));
                      }).toList(),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              if (missingGids.isNotEmpty)
                AppleGlassPill(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  color: AppleGlass.accent(context),
                  borderColor: Colors.transparent,
                  onTap: () => _batchCache115(missingGids),
                  child: Text(
                    '⚡ 补齐缺失 ${missingGids.length} 部',
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Colors.white),
                  ),
                ),
              const Spacer(),
              AppleGlassPill(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                onTap: () => setState(() {
                  if (expanded) {
                    _expandedSeries.remove(skey);
                  } else {
                    _expandedSeries.add(skey);
                  }
                }),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(expanded ? '收起分话' : '详情 $partCount 部', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppleGlass.secondaryText(context))),
                    Icon(expanded ? CupertinoIcons.chevron_up : CupertinoIcons.chevron_down, size: 12, color: AppleGlass.secondaryText(context)),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              AppleGlassCircleButton(
                icon: CupertinoIcons.trash,
                size: 30,
                iconSize: 14.5,
                iconColor: CupertinoColors.systemRed,
                onTap: () => _confirmDeleteWholeWork(allSeriesGids, title),
              ),
            ],
          ),
          if (expanded) ...[
            const SizedBox(height: 10),
            Divider(height: 0.5, color: AppleGlass.borderSubtle(context)),
            const SizedBox(height: 8),
            ...parts.map((pt) {
              final Map<String, dynamic> w = Map<String, dynamic>.from((pt['work'] as Map?) ?? {});
              final String lbl = (pt['part_label'] ?? '#').toString();
              final Map? cachedV = w['cached_variant'] as Map?;
              final Map recV = Map<String, dynamic>.from(((w['recommended_cache_variant'] ?? w['best_variant']) as Map?) ?? {});
              final int cGid = int.tryParse('${cachedV?['gid'] ?? 0}') ?? 0;
              final int rGid = int.tryParse('${recV['gid'] ?? 0}') ?? 0;
              final bool isCached = cachedV != null && (cachedV['local_path'] ?? '').toString().isNotEmpty;
              final List<int> wGids = ((w['variants'] as List?) ?? [])
                  .whereType<Map>()
                  .map((v) => int.tryParse('${v['gid']}') ?? 0)
                  .where((x) => x > 0)
                  .toList();
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    _miniTag('第$lbl部', const Color(0xFF8B5CF6)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            (w['canonical_title'] ?? '').toString(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppleGlass.primaryText(context)),
                          ),
                          Text(
                            '${(cachedV ?? recV)['filecount'] ?? 0}页 · ${(cachedV ?? recV)['torrent_size'] ?? '无种子'} · ${(w['variants'] as List? ?? []).length}版本',
                            style: TextStyle(fontSize: 10.5, color: AppleGlass.secondaryText(context)),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    if (isCached)
                      AppleGlassPill(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                        color: const Color(0xFF10B981).withValues(alpha: 0.16),
                        onTap: () => _openReader(cGid, (w['canonical_title'] ?? title).toString()),
                        child: const Text('阅读', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF10B981))),
                      )
                    else if ((recV['torrent_hash'] ?? '').toString().isNotEmpty)
                      AppleGlassPill(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                        onTap: () => _cache115(rGid),
                        child: Text('推 115', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppleGlass.accent(context))),
                      ),
                    const SizedBox(width: 4),
                    GestureDetector(
                      onTap: () => _confirmDeleteWholeWork(wGids, (w['canonical_title'] ?? title).toString()),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(CupertinoIcons.trash, size: 14, color: CupertinoColors.systemRed.withValues(alpha: 0.85)),
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        ],
      ),
    );
  }
}

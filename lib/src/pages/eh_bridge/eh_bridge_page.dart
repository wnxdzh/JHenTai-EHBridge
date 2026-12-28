/// 100% Native Low-Heat Apple Poster-Wall Author Library for EH-Bridge (Zero WebView, Zero BackdropFilter!)
/// - Supports Author 1-5 Star Rating & sorting, plus in-flight request deduplication
/// (AI-assisted extension for jiangtian616/JHenTai, Apache-2.0).
import 'dart:async';

import 'package:extended_image/extended_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/network/eh_bridge_request.dart';
import 'package:jhentai/src/pages/eh_bridge/eh_bridge_author_detail_page.dart';
import 'package:jhentai/src/pages/eh_bridge/eh_bridge_sheets.dart';
import 'package:jhentai/src/setting/eh_bridge_setting.dart';
import 'package:jhentai/src/utils/toast_util.dart';
import 'package:jhentai/src/widget/apple_glass.dart';

class EhBridgePage extends StatefulWidget {
  const EhBridgePage({super.key});

  @override
  State<EhBridgePage> createState() => _EhBridgePageState();
}

class _EhBridgePageState extends State<EhBridgePage> {
  Worker? _reloadWorker;
  Timer? _pollTimer;

  List<Map<String, dynamic>> _authors = [];
  bool _loading = false;
  bool _loadingInFlight = false;
  bool _busyTool = false;
  String? _busyMessage;
  String? _error;
  String _sortMode = 'rating'; // rating | updated | cached
  String _ratingFilter = 'all'; // all | gte4 | gt4 | gte3 | rated | unrated

  final TextEditingController _welcomeUrlCtrl = TextEditingController();
  bool _connectingWelcome = false;

  @override
  void initState() {
    super.initState();
    _welcomeUrlCtrl.text = ehBridgeSetting.serverUrl.value;
    if (ehBridgeSetting.isConfigured) {
      _loadAuthors();
    }

    _reloadWorker = ever<int>(ehBridgeSetting.reloadNonce, (_) {
      if (!mounted) return;
      _welcomeUrlCtrl.text = ehBridgeSetting.serverUrl.value;
      if (ehBridgeSetting.isConfigured) {
        _loadAuthors(silent: _authors.isNotEmpty);
      } else {
        setState(() {
          _authors = [];
          _error = null;
        });
      }
    });

    _pollTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (!mounted || !ehBridgeSetting.isConfigured || _busyTool) return;
      final bool hasActive = _authors.any((a) {
        final Map stats = (a['stats'] as Map?) ?? {};
        return (int.tryParse('${stats['downloading'] ?? 0}') ?? 0) > 0;
      });
      if (hasActive) {
        _loadAuthors(silent: true);
      }
    });
  }

  @override
  void dispose() {
    _reloadWorker?.dispose();
    _pollTimer?.cancel();
    _welcomeUrlCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAuthors({bool silent = false}) async {
    if (!ehBridgeSetting.isConfigured || _loadingInFlight) return;
    _loadingInFlight = true;
    if (!silent && mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final List<Map<String, dynamic>> items = await ehBridgeRequest.fetchAuthors();
      if (mounted) {
        setState(() {
          _authors = items;
          _loading = false;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    } finally {
      _loadingInFlight = false;
    }
  }

  List<Map<String, dynamic>> get _sortedAuthors {
    final List<Map<String, dynamic>> copy = _authors.where((a) {
      final int r = int.tryParse('${a['rating'] ?? 0}') ?? 0;
      switch (_ratingFilter) {
        case 'gte4':
          return r >= 4;
        case 'gt4':
          return r > 4;
        case 'gte3':
          return r >= 3;
        case 'rated':
          return r > 0;
        case 'unrated':
          return r == 0;
        default:
          return true;
      }
    }).toList();
    if (_sortMode == 'cached') {
      copy.sort((a, b) {
        final int ac = int.tryParse('${((a['stats'] as Map?) ?? {})['cached'] ?? 0}') ?? 0;
        final int bc = int.tryParse('${((b['stats'] as Map?) ?? {})['cached'] ?? 0}') ?? 0;
        if (bc != ac) return bc.compareTo(ac);
        return (int.tryParse('${b['rating'] ?? 0}') ?? 0).compareTo(int.tryParse('${a['rating'] ?? 0}') ?? 0);
      });
    } else if (_sortMode == 'updated') {
      copy.sort((a, b) => (b['updated_at'] ?? '').toString().compareTo((a['updated_at'] ?? '').toString()));
    } else {
      copy.sort((a, b) {
        final int ar = int.tryParse('${a['rating'] ?? 0}') ?? 0;
        final int br = int.tryParse('${b['rating'] ?? 0}') ?? 0;
        if (br != ar) return br.compareTo(ar);
        return (b['updated_at'] ?? '').toString().compareTo((a['updated_at'] ?? '').toString());
      });
    }
    return copy;
  }

  void _cycleSortMode() {
    HapticFeedback.selectionClick();
    setState(() {
      _sortMode = _sortMode == 'rating' ? 'cached' : (_sortMode == 'cached' ? 'updated' : 'rating');
    });
  }

  Future<void> _showQuickAuthorMenu(Map<String, dynamic> author) async {
    HapticFeedback.mediumImpact();
    final String id = (author['id'] ?? '').toString();
    final String alias = (author['alias'] ?? '').toString().trim();
    final String display = alias.isNotEmpty ? alias : (author['name'] ?? id).toString();
    final int curRating = int.tryParse('${author['rating'] ?? 0}') ?? 0;

    await showAppleGlassActionSheet(
      context: context,
      title: display,
      subtitle: curRating > 0 ? '当前评分：★ $curRating / 5 · $id' : '未评分 · $id',
      actions: [
        for (int star = 5; star >= 1; star--)
          AppleGlassSheetAction(
            icon: star <= curRating ? CupertinoIcons.star_fill : CupertinoIcons.star,
            title: '评为 $star 星${star == 5 ? '（力荐）' : ''}',
            iconColor: const Color(0xFFF59E0B),
            onTap: () async {
              await ehBridgeRequest.setAuthorRating(id, star);
              HapticFeedback.lightImpact();
              toast('已为「$display」评分 $star 星');
              await _loadAuthors(silent: true);
            },
          ),
        if (curRating > 0)
          AppleGlassSheetAction(
            icon: CupertinoIcons.star_slash,
            title: '清除评分',
            iconColor: const Color(0xFF64748B),
            onTap: () async {
              await ehBridgeRequest.setAuthorRating(id, 0);
              toast('已清除评分');
              await _loadAuthors(silent: true);
            },
          ),
      ],
    );
  }

  Future<void> _connectFromWelcome() async {
    final String url = _welcomeUrlCtrl.text.trim();
    if (url.isEmpty) {
      toast('请填写 EH-Bridge 局域网地址');
      return;
    }
    setState(() => _connectingWelcome = true);
    try {
      await ehBridgeRequest.checkHealth(baseUrl: url);
      await ehBridgeSetting.saveConfig(url: url);
      HapticFeedback.lightImpact();
      toast('已连接漫画库');
    } catch (e) {
      toast(e.toString(), isShort: false);
    } finally {
      if (mounted) setState(() => _connectingWelcome = false);
    }
  }

  Future<void> _runTool(String tip, Future<void> Function() task) async {
    setState(() {
      _busyTool = true;
      _busyMessage = tip;
    });
    try {
      await task();
    } catch (e) {
      toast(e.toString(), isShort: false);
    } finally {
      if (mounted) {
        setState(() {
          _busyTool = false;
          _busyMessage = null;
        });
      }
    }
  }

  void _openMoreToolsMenu() {
    showAppleGlassActionSheet(
      context: context,
      title: '漫画库管理',
      subtitle: ehBridgeSetting.normalizedServerUrl,
      actions: [
        AppleGlassSheetAction(
          icon: CupertinoIcons.person_badge_plus_fill,
          title: '手动添加作者 / 社团',
          subtitle: '输入 E 站英文标签直接收藏并同步',
          iconColor: const Color(0xFF007AFF),
          onTap: () async {
            final bool ok = await showEhBridgeAddAuthorSheet(context);
            if (ok && mounted) _loadAuthors(silent: true);
          },
        ),
        AppleGlassSheetAction(
          icon: CupertinoIcons.archivebox_fill,
          title: '扫描 115 暂存并归档',
          subtitle: '刷新挂载并将新增压缩包解压移入漫画库',
          iconColor: const Color(0xFF10B981),
          onTap: () => _runTool('正在刷新 115 挂载并归档新增漫画...', () async {
            final Map<String, dynamic> r = await ehBridgeRequest.scanCacheDir();
            toast((r['message'] ?? '扫描归档完成').toString(), isShort: false);
            await _loadAuthors(silent: true);
          }),
        ),
        AppleGlassSheetAction(
          icon: CupertinoIcons.folder_fill_badge_plus,
          title: '关联本地已有漫画',
          subtitle: '反向扫描本地目录并标记为已缓存',
          iconColor: const Color(0xFF8B5CF6),
          onTap: () => _runTool('正在扫描本地漫画目录...', () async {
            final Map<String, dynamic> r = await ehBridgeRequest.scanLibraryDir();
            toast((r['message'] ?? '目录关联完成').toString(), isShort: false);
            await _loadAuthors(silent: true);
          }),
        ),
        AppleGlassSheetAction(
          icon: CupertinoIcons.slider_horizontal_3,
          title: '漫画库与 AI 设置',
          subtitle: '路径配置、115 Cookie、本地 / 云端 AI 追更',
          iconColor: const Color(0xFFF59E0B),
          onTap: () => showEhBridgeSettingsSheet(context),
        ),
        AppleGlassSheetAction(
          icon: CupertinoIcons.globe,
          title: '修改 NAS 服务器地址',
          subtitle: ehBridgeSetting.normalizedServerUrl,
          iconColor: const Color(0xFF64748B),
          onTap: () async {
            final bool ok = await showEhBridgeServerConfigSheet(context);
            if (ok && mounted) _loadAuthors();
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final double topPad = MediaQuery.paddingOf(context).top;
    final double bottomPad = MediaQuery.paddingOf(context).bottom;

    return Obx(() {
      final bool configured = ehBridgeSetting.isConfigured;
      final bool dark = AppleGlass.isDark(context);

      return Scaffold(
        backgroundColor: Colors.transparent,
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          centerTitle: false,
          titleSpacing: 18,
          flexibleSpace: const AppleGlassBarBackground(),
          title: Row(
            children: [
              Text(
                '漫画库',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.6,
                  color: AppleGlass.primaryText(context),
                ),
              ),
              if (configured) ...[
                const SizedBox(width: 8),
                Container(
                  width: 7.5,
                  height: 7.5,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _error != null ? CupertinoColors.systemRed : const Color(0xFF34C759),
                    boxShadow: [
                      BoxShadow(
                        color: (_error != null ? CupertinoColors.systemRed : const Color(0xFF34C759))
                            .withValues(alpha: 0.45),
                        blurRadius: 6,
                      ),
                    ],
                  ),
                ),
                if (_authors.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Text(
                    '${_authors.length} 位作者',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: AppleGlass.secondaryText(context),
                    ),
                  ),
                ],
              ],
            ],
          ),
          actions: [
            if (configured) ...[
              if (_authors.isNotEmpty) ...[
                AppleGlassPill(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  onTap: _cycleSortMode,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(CupertinoIcons.star_fill, size: 12, color: Color(0xFFF59E0B)),
                      const SizedBox(width: 4),
                      Text(
                        _sortMode == 'rating' ? '评分优先' : (_sortMode == 'cached' ? '已缓最多' : '最近更新'),
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppleGlass.primaryText(context)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
              ],
              AppleGlassPill(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                color: const Color(0xFF8B5CF6).withValues(alpha: dark ? 0.25 : 0.14),
                borderColor: const Color(0xFF8B5CF6).withValues(alpha: 0.42),
                onTap: () => showEhBridgeAiChatSheet(
                  context,
                  onMutated: () => _loadAuthors(silent: true),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(CupertinoIcons.sparkles, size: 12, color: Color(0xFFA855F7)),
                    SizedBox(width: 3),
                    Text('AI', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFFA855F7))),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              AppleGlassCircleButton(
                icon: CupertinoIcons.refresh,
                tooltip: '刷新',
                size: 34,
                iconSize: 16.5,
                onTap: () => _loadAuthors(),
              ),
              const SizedBox(width: 8),
              AppleGlassCircleButton(
                icon: CupertinoIcons.ellipsis,
                tooltip: '管理与设置',
                size: 34,
                iconSize: 17,
                onTap: _openMoreToolsMenu,
              ),
              const SizedBox(width: 14),
            ],
          ],
        ),
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (!configured)
              _buildWelcomeSetup(context)
            else if (_loading && _authors.isEmpty)
              const Center(child: CupertinoActivityIndicator(radius: 14))
            else if (_error != null && _authors.isEmpty)
              _buildErrorState(context)
            else
              _buildAuthorWall(context, topPad, bottomPad),

            if (_busyTool && _busyMessage != null)
              Positioned(
                top: topPad + kToolbarHeight + 10,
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
      );
    });
  }

  Widget _buildAuthorWall(BuildContext context, double topPad, double bottomPad) {
    final List<Map<String, dynamic>> visible = _sortedAuthors;
    final bool dark = AppleGlass.isDark(context);
    final Color accent = AppleGlass.accent(context);

    Widget rateChip(String key, String label) {
      final bool active = _ratingFilter == key;
      return Padding(
        padding: const EdgeInsets.only(right: 6),
        child: AppleGlassPill(
          padding: const EdgeInsets.symmetric(horizontal: 10.5, vertical: 5.5),
          color: active ? const Color(0xFFF59E0B).withValues(alpha: dark ? 0.28 : 0.16) : null,
          borderColor: active ? const Color(0xFFF59E0B).withValues(alpha: 0.5) : null,
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _ratingFilter = key);
          },
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: active ? (dark ? const Color(0xFFFCD34D) : const Color(0xFFB45309)) : AppleGlass.secondaryText(context),
            ),
          ),
        ),
      );
    }

    return CustomScrollView(
      physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
      slivers: [
        SliverToBoxAdapter(child: SizedBox(height: topPad + kToolbarHeight + 10)),
        CupertinoSliverRefreshControl(onRefresh: () => _loadAuthors(silent: true)),
        if (_authors.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    rateChip('all', '全部 (${_authors.length})'),
                    rateChip('gte4', '★ ≥ 4星'),
                    rateChip('gt4', '★ 仅 5星'),
                    rateChip('gte3', '★ ≥ 3星'),
                    rateChip('rated', '已评分'),
                    rateChip('unrated', '未评分'),
                  ],
                ),
              ),
            ),
          ),
        if (_authors.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: AppleGlassCard(
                  borderRadius: 24,
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 34),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          color: AppleGlass.accent(context).withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Icon(CupertinoIcons.book_fill, size: 28, color: AppleGlass.accent(context)),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        '还没有收藏的作者',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppleGlass.primaryText(context)),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '在任意画廊详情页点击「推送」即可一键收藏作者；或点击右上角 ··· 手动添加。',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13, height: 1.45, color: AppleGlass.secondaryText(context)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          )
        else if (visible.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('当前评分筛选下暂无作者', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppleGlass.primaryText(context))),
                  const SizedBox(height: 10),
                  AppleGlassPill(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    color: accent.withValues(alpha: 0.16),
                    onTap: () => setState(() => _ratingFilter = 'all'),
                    child: Text('显示全部作者', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: accent)),
                  ),
                ],
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 14,
                crossAxisSpacing: 14,
                childAspectRatio: 0.67,
              ),
              delegate: SliverChildBuilderDelegate(
                (BuildContext ctx, int idx) => _buildAuthorPosterCard(ctx, visible[idx]),
                childCount: visible.length,
              ),
            ),
          ),
        SliverToBoxAdapter(child: SizedBox(height: bottomPad + 24)),
      ],
    );
  }

  Widget _buildAuthorPosterCard(BuildContext context, Map<String, dynamic> author) {
    final String id = (author['id'] ?? '').toString();
    final String ns = (author['ns'] ?? 'artist').toString();
    final String alias = (author['alias'] ?? '').toString().trim();
    final String name = (author['name'] ?? '').toString();
    final String display = alias.isNotEmpty ? alias : name;
    final String circle = (author['primary_circle'] ?? '').toString().trim();
    final int coverGid = int.tryParse('${author['cover_gid'] ?? 0}') ?? 0;
    final int officialCnt = int.tryParse('${author['official_link_count'] ?? 0}') ?? 0;
    final Map stats = (author['stats'] as Map?) ?? {};
    final int cached = int.tryParse('${stats['cached'] ?? 0}') ?? 0;
    final int downloading = int.tryParse('${stats['downloading'] ?? 0}') ?? 0;
    final int uncachedZh = int.tryParse('${stats['uncached_zh'] ?? stats['uncached_chinese'] ?? 0}') ?? 0;
    final int rating = int.tryParse('${author['rating'] ?? 0}') ?? 0;
    final String nsLabel = ns == 'group' ? '社团' : (ns == 'cosplayer' ? 'Coser' : '画师');

    return RepaintBoundary(
      child: GestureDetector(
        onLongPress: () => _showQuickAuthorMenu(author),
        onTap: () {
          HapticFeedback.selectionClick();
          Navigator.of(context).push(
            CupertinoPageRoute<void>(
              settings: const RouteSettings(name: '/eh_bridge_author'),
              builder: (_) => EhBridgeAuthorDetailPage(authorId: id, initialAuthor: author),
            ),
          ).then((_) {
            if (mounted) _loadAuthors(silent: true);
          });
        },
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            boxShadow: AppleGlass.softShadow(context, elevated: true),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Cover poster
                Hero(
                  tag: 'eh_author_$id',
                  child: coverGid > 0
                      ? ExtendedImage.network(
                          ehBridgeRequest.coverUrl(coverGid),
                          cache: true,
                          fit: BoxFit.cover,
                        )
                      : Container(
                          color: AppleGlass.surfaceSecondary(context),
                          child: Icon(CupertinoIcons.book_fill, size: 38, color: AppleGlass.secondaryText(context)),
                        ),
                ),

                // Smooth cinematic bottom scrim
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black.withValues(alpha: 0.08),
                          Colors.transparent,
                          Colors.black.withValues(alpha: 0.56),
                          Colors.black.withValues(alpha: 0.88),
                        ],
                        stops: const [0.0, 0.42, 0.72, 1.0],
                      ),
                    ),
                  ),
                ),

                // Top-left low-heat role badge (zero BackdropFilter shader)
                Positioned(
                  top: 10,
                  left: 10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0x990D111A),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.22), width: 0.6),
                    ),
                    child: Text(
                      nsLabel,
                      style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),

                // Top-right rating or downloading badge
                if (downloading > 0 || rating > 0)
                  Positioned(
                    top: 10,
                    right: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: downloading > 0
                            ? const Color(0xE00A84FF)
                            : const Color(0xE6D97706),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (downloading == 0) ...[
                            const Icon(CupertinoIcons.star_fill, size: 10, color: Colors.white),
                            const SizedBox(width: 3),
                          ],
                          Text(
                            downloading > 0 ? '下载 $downloading' : '$rating',
                            style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                  ),

              // Bottom typography & sleek glass chips
              Positioned(
                left: 12,
                right: 12,
                bottom: 12,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      display,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.35,
                        shadows: [Shadow(color: Colors.black54, blurRadius: 8)],
                      ),
                    ),
                    if (circle.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        circle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.78),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                    const SizedBox(height: 7),
                    Wrap(
                      spacing: 5,
                      runSpacing: 4,
                      children: [
                        _posterStatPill('已缓 $cached', const Color(0xFF34D399)),
                        if (uncachedZh > 0) _posterStatPill('中文 $uncachedZh', const Color(0xFFFBBF24)),
                        if (officialCnt > 0) _posterStatPill('正版 $officialCnt', const Color(0xFF60A5FA)),
                      ],
                    ),
                  ],
                ),
              ),

                // Subtle specular outer rim
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.24), width: 0.8),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _posterStatPill(String text, Color dotColor) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.18), width: 0.5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(shape: BoxShape.circle, color: dotColor),
          ),
          const SizedBox(width: 4),
          Text(
            text,
            style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  Widget _buildWelcomeSetup(BuildContext context) {
    final bool dark = AppleGlass.isDark(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: AppleGlassSurface(
            borderRadius: 28,
            blur: 28,
            elevated: true,
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 68,
                  height: 68,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF0A84FF), Color(0xFF5E5CE6)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF0A84FF).withValues(alpha: 0.35),
                        blurRadius: 18,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: const Icon(CupertinoIcons.book_fill, color: Colors.white, size: 32),
                ),
                const SizedBox(height: 18),
                Text(
                  '连接你的本地漫画库',
                  style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                    color: AppleGlass.primaryText(context),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '填写局域网 NAS 上的 EH-Bridge 地址即可直连，无需 API Token。',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13.5, height: 1.45, color: AppleGlass.secondaryText(context)),
                ),
                const SizedBox(height: 20),
                TextField(
                  controller: _welcomeUrlCtrl,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                    labelText: 'EH-Bridge 地址',
                    hintText: '例如 192.168.1.100:8787',
                    prefixIcon: const Icon(CupertinoIcons.globe, size: 19),
                    filled: true,
                    fillColor: dark ? Colors.white.withValues(alpha: 0.08) : Colors.white.withValues(alpha: 0.8),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(15),
                      borderSide: BorderSide(color: AppleGlass.borderSubtle(context)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(15),
                      borderSide: BorderSide(color: AppleGlass.borderSubtle(context)),
                    ),
                  ),
                  onSubmitted: (_) {
                    if (!_connectingWelcome) _connectFromWelcome();
                  },
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppleGlass.accent(context),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
                    ),
                    onPressed: _connectingWelcome ? null : _connectFromWelcome,
                    child: _connectingWelcome
                        ? const CupertinoActivityIndicator(color: Colors.white)
                        : const Text('进入漫画库', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildErrorState(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 26),
        child: AppleGlassCard(
          borderRadius: 24,
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(CupertinoIcons.wifi_slash, size: 46, color: AppleGlass.secondaryText(context)),
              const SizedBox(height: 12),
              Text(
                '无法连接到 EH-Bridge',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppleGlass.primaryText(context)),
              ),
              const SizedBox(height: 6),
              Text(
                '${ehBridgeSetting.normalizedServerUrl}\n${_error ?? ''}',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: AppleGlass.secondaryText(context)),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppleGlass.accent(context),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: () => _loadAuthors(),
                    child: const Text('重试连接'),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: () async {
                      final bool ok = await showEhBridgeServerConfigSheet(context);
                      if (ok && mounted) _loadAuthors();
                    },
                    child: const Text('修改地址'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

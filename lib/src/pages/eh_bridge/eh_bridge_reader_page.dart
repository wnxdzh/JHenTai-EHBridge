/// Native low-heat Apple Photos/Books style manga reader for cached EH-Bridge works
/// - Both strip (条漫) & paged (翻页) modes display synchronized top + bottom HUD toolbars
/// - Dragging the bottom scrubber displays a live 5-page nearby thumbnail preview strip
/// - Eliminates BackdropFilter GPU passes & uses ValueNotifier so scrolling never rebuilds trees
/// - Long press center of screen triggers Taptic haptic & enters 3-column thumbnail manager
/// (AI-assisted extension for jiangtian616/JHenTai, Apache-2.0).
import 'package:extended_image/extended_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jhentai/src/network/eh_bridge_request.dart';
import 'package:jhentai/src/utils/toast_util.dart';
import 'package:jhentai/src/widget/apple_glass.dart';

class _ReaderPageItem {
  final String name;
  final String relPath;
  final String url;
  final String thumbUrl;

  const _ReaderPageItem({
    required this.name,
    required this.relPath,
    required this.url,
    required this.thumbUrl,
  });
}

class EhBridgeReaderPage extends StatefulWidget {
  final int gid;
  final String title;
  final String? authorId;
  final String? authorName;
  final bool initialManageMode;

  const EhBridgeReaderPage({
    super.key,
    required this.gid,
    required this.title,
    this.authorId,
    this.authorName,
    this.initialManageMode = false,
  });

  @override
  State<EhBridgeReaderPage> createState() => _EhBridgeReaderPageState();
}

class _EhBridgeReaderPageState extends State<EhBridgeReaderPage> {
  static const Color _hudFill = Color(0xE8141822);
  static const Color _hudBorder = Color(0x26FFFFFF);

  late int _currentGid;
  String? _currentAuthorId;
  String? _currentAuthorName;
  List<Map<String, dynamic>> _catalogItems = [];
  List<Map<String, dynamic>> _catalogAuthors = [];

  bool _loading = true;
  bool _deleting = false;
  bool _switchingBook = false;
  String? _error;
  List<_ReaderPageItem> _pages = [];
  String _resolvedTitle = '';

  bool _verticalMode = true;
  bool _autoNextEnabled = true;
  bool _showHud = true;
  bool _manageMode = false;
  bool _modified = false;

  /// Reactive page index — avoids calling setState() during scroll/swipe frames (saves battery & thermal).
  final ValueNotifier<int> _currentPageNotifier = ValueNotifier<int>(0);
  /// Non-null while user drags the bottom progress slider; drives the nearby-page thumbnail strip.
  final ValueNotifier<int?> _scrubPageNotifier = ValueNotifier<int?>(null);

  DateTime _ignoreScrollSyncUntil = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _ignoreAutoNextUntil = DateTime.fromMillisecondsSinceEpoch(0);
  final Set<String> _selectedRelPaths = {};
  final ScrollController _scrollCtrl = ScrollController();
  late final ExtendedPageController _pageCtrl;

  @override
  void initState() {
    super.initState();
    _currentGid = widget.gid;
    _currentAuthorId = widget.authorId;
    _currentAuthorName = widget.authorName;
    _resolvedTitle = widget.title;
    _manageMode = widget.initialManageMode;
    _pageCtrl = ExtendedPageController(initialPage: 0);
    _loadPages();
    _loadCatalog();
  }

  @override
  void dispose() {
    _currentPageNotifier.dispose();
    _scrubPageNotifier.dispose();
    _scrollCtrl.dispose();
    _pageCtrl.dispose();
    super.dispose();
  }

  void _parsePages(List<dynamic> rawPages) {
    final List<_ReaderPageItem> items = [];
    for (final dynamic e in rawPages) {
      if (e is! Map) continue;
      final String url = ehBridgeRequest.resolveUrl((e['url'] ?? '').toString());
      final String name = (e['name'] ?? '').toString();
      final String rel = (e['rel_path'] ?? name).toString();
      if (url.isNotEmpty && rel.isNotEmpty) {
        final String sep = url.contains('?') ? '&' : '?';
        items.add(
          _ReaderPageItem(
            name: name,
            relPath: rel,
            url: url,
            thumbUrl: '$url${sep}w=260',
          ),
        );
      }
    }
    _pages = items;
    if (_pages.isEmpty) {
      _currentPageNotifier.value = 0;
    } else if (_currentPageNotifier.value >= _pages.length) {
      _currentPageNotifier.value = _pages.length - 1;
    }
  }

  Future<void> _loadCatalog() async {
    try {
      final Map<String, dynamic> cat = await ehBridgeRequest.fetchReaderCatalog();
      if (!mounted) return;
      final List<Map<String, dynamic>> items = ((cat['items'] as List?) ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final List<Map<String, dynamic>> authors = ((cat['authors'] as List?) ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      setState(() {
        _catalogItems = items;
        _catalogAuthors = authors;
        for (final Map<String, dynamic> it in items) {
          if (int.tryParse('${it['gid']}') == _currentGid) {
            _currentAuthorId ??= (it['author_id'] ?? '').toString();
            _currentAuthorName ??= (it['author_name'] ?? '').toString();
            break;
          }
        }
      });
    } catch (_) {}
  }

  Map<String, dynamic>? _adjacentBook(int delta) {
    if (_catalogItems.length <= 1) return null;
    final int idx = _catalogItems.indexWhere((e) => int.tryParse('${e['gid']}') == _currentGid);
    if (idx < 0) return _catalogItems.first;
    final int nxt = (idx + delta + _catalogItems.length) % _catalogItems.length;
    if (nxt == idx) return null;
    return _catalogItems[nxt];
  }

  Future<void> _switchToGallery(Map<String, dynamic> target) async {
    final int nextGid = int.tryParse('${target['gid']}') ?? 0;
    if (nextGid <= 0 || nextGid == _currentGid || _switchingBook) return;
    final String prevAid = _currentAuthorId ?? '';
    final String nextAid = (target['author_id'] ?? '').toString();
    final String nextAuthor = (target['author_name'] ?? '').toString();
    final String nextTitle = (target['title'] ?? 'GID $nextGid').toString();

    _switchingBook = true;
    _ignoreAutoNextUntil = DateTime.now().add(const Duration(milliseconds: 2000));
    clearMemoryImageCache();

    setState(() {
      _currentGid = nextGid;
      _currentAuthorId = nextAid.isNotEmpty ? nextAid : _currentAuthorId;
      _currentAuthorName = nextAuthor.isNotEmpty ? nextAuthor : _currentAuthorName;
      _resolvedTitle = nextTitle;
      _manageMode = false;
      _selectedRelPaths.clear();
      _scrubPageNotifier.value = null;
      _currentPageNotifier.value = 0;
    });

    final bool crossAuthor = prevAid.isNotEmpty && nextAid.isNotEmpty && prevAid != nextAid;
    toast(crossAuthor && nextAuthor.isNotEmpty ? '跨作者连播：$nextAuthor · $nextTitle' : '切换：$nextTitle');

    await _loadPages();
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _ignoreScrollSyncUntil = DateTime.now().add(const Duration(milliseconds: 300));
      if (_verticalMode && _scrollCtrl.hasClients) {
        _scrollCtrl.jumpTo(0);
      } else if (!_verticalMode && _pageCtrl.hasClients) {
        _pageCtrl.jumpToPage(0);
      }
      _switchingBook = false;
    });
  }

  Future<void> _loadPages() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final Map<String, dynamic> data = await ehBridgeRequest.fetchGalleryPages(_currentGid);
      final List<dynamic> rawPages = (data['pages'] as List?) ?? [];
      if (!mounted) return;
      setState(() {
        _resolvedTitle = (data['title'] ?? _resolvedTitle).toString();
        _parsePages(rawPages);
        _currentPageNotifier.value = 0;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  void _toggleHud() {
    if (_manageMode) return;
    HapticFeedback.selectionClick();
    setState(() => _showHud = !_showHud);
  }

  void _enterManageMode({bool fromLongPress = false}) {
    if (_loading || _pages.isEmpty) return;
    if (fromLongPress) {
      HapticFeedback.mediumImpact();
    } else {
      HapticFeedback.selectionClick();
    }
    setState(() {
      _manageMode = true;
      _showHud = true;
      _selectedRelPaths.clear();
    });
  }

  void _exitManageMode() {
    HapticFeedback.selectionClick();
    setState(() {
      _manageMode = false;
      _selectedRelPaths.clear();
    });
  }

  void _handleLongPressCenter(LongPressStartDetails details) {
    if (_manageMode || _loading || _pages.isEmpty) return;
    final Size sz = MediaQuery.sizeOf(context);
    final double nx = details.globalPosition.dx / sz.width;
    final double ny = details.globalPosition.dy / sz.height;
    if (nx >= 0.14 && nx <= 0.86 && ny >= 0.12 && ny <= 0.88) {
      _enterManageMode(fromLongPress: true);
    }
  }

  void _toggleMode() {
    HapticFeedback.selectionClick();
    final int targetIdx = _currentPageNotifier.value.clamp(0, _pages.isEmpty ? 0 : _pages.length - 1);
    setState(() => _verticalMode = !_verticalMode);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_verticalMode && _pageCtrl.hasClients) {
        _pageCtrl.jumpToPage(targetIdx);
      } else if (_verticalMode && _scrollCtrl.hasClients && _pages.length > 1) {
        _jumpVerticalToFraction(targetIdx);
      }
    });
  }

  void _jumpVerticalToFraction(int targetIdx) {
    if (!_scrollCtrl.hasClients || _pages.length <= 1) return;
    final double maxExt = _scrollCtrl.position.maxScrollExtent;
    if (maxExt <= 0) return;
    final double frac = targetIdx / (_pages.length - 1);
    _ignoreScrollSyncUntil = DateTime.now().add(const Duration(milliseconds: 220));
    _scrollCtrl.jumpTo((frac * maxExt).clamp(0.0, maxExt));
    _currentPageNotifier.value = targetIdx;
    // Refine slightly after dynamic variable-height images settle around jump target
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_verticalMode || !_scrollCtrl.hasClients) return;
      final double newMax = _scrollCtrl.position.maxScrollExtent;
      if (newMax > 0 && (newMax - maxExt).abs() > 120) {
        _ignoreScrollSyncUntil = DateTime.now().add(const Duration(milliseconds: 160));
        _scrollCtrl.jumpTo((frac * newMax).clamp(0.0, newMax));
      }
    });
  }

  void _jumpToPage(int idx) {
    if (_pages.isEmpty) return;
    final int clamped = idx.clamp(0, _pages.length - 1);
    _currentPageNotifier.value = clamped;
    if (!_verticalMode) {
      if (_pageCtrl.hasClients) {
        _pageCtrl.jumpToPage(clamped);
      }
    } else {
      _jumpVerticalToFraction(clamped);
    }
  }

  void _toggleSelectPage(String relPath) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_selectedRelPaths.contains(relPath)) {
        _selectedRelPaths.remove(relPath);
      } else {
        _selectedRelPaths.add(relPath);
      }
    });
  }

  void _quickSelectAdEdges() {
    if (_pages.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() {
      if (_pages.length >= 2) {
        final String first = _pages.first.relPath;
        final String last = _pages.last.relPath;
        if (_selectedRelPaths.contains(first) && _selectedRelPaths.contains(last)) {
          _selectedRelPaths.remove(first);
          _selectedRelPaths.remove(last);
        } else {
          _selectedRelPaths.add(first);
          _selectedRelPaths.add(last);
        }
      } else {
        _selectedRelPaths.add(_pages.first.relPath);
      }
    });
  }

  void _previewSinglePage(_ReaderPageItem item, int index) {
    HapticFeedback.lightImpact();
    showCupertinoDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (BuildContext ctx) => GestureDetector(
        onTap: () => Navigator.of(ctx).pop(),
        child: Container(
          color: Colors.black.withValues(alpha: 0.94),
          child: SafeArea(
            child: Stack(
              fit: StackFit.expand,
              children: [
                Center(
                  child: ExtendedImage.network(
                    item.url,
                    cache: true,
                    fit: BoxFit.contain,
                  ),
                ),
                Positioned(
                  top: 12,
                  left: 16,
                  right: 16,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      AppleGlassPill(
                        color: Colors.black.withValues(alpha: 0.72),
                        child: Text(
                          '第 ${index + 1} 页 · ${item.name}',
                          style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      ),
                      AppleGlassCircleButton(
                        icon: CupertinoIcons.xmark,
                        darkOverlay: true,
                        onTap: () => Navigator.of(ctx).pop(),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmAndDeleteSelected() async {
    if (_selectedRelPaths.isEmpty || _deleting) return;
    final int delCnt = _selectedRelPaths.length;

    final bool? confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => CupertinoAlertDialog(
        title: const Text('删除所选页面？'),
        content: Text('确定从本地目录永久删除所选 $delCnt 张广告/图片吗？此操作不可撤销。'),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('永久删除 ($delCnt)'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _deleting = true);
    try {
      final List<String> targets = _selectedRelPaths.toList();
      final Map<String, dynamic> res = await ehBridgeRequest.deleteGalleryPages(_currentGid, targets);
      clearMemoryImageCache();
      final List<dynamic> newPagesRaw = (res['pages'] as List?) ?? [];
      HapticFeedback.mediumImpact();
      toast((res['message'] ?? '已删除 $delCnt 页').toString());

      if (!mounted) return;
      setState(() {
        _modified = true;
        _selectedRelPaths.clear();
        _parsePages(newPagesRaw);
        _deleting = false;
        if (_pages.isEmpty) {
          _manageMode = false;
        }
      });
      if (_pages.isEmpty && mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _deleting = false);
      }
      toast(e.toString(), isShort: false);
    }
  }

  Future<void> _showReaderCatalogSheet() async {
    if (_catalogAuthors.isEmpty) {
      await _loadCatalog();
    }
    if (!mounted) return;
    HapticFeedback.selectionClick();
    bool onlyCurAuthor = false;
    String filterKw = '';
    final TextEditingController kwCtrl = TextEditingController();

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) {
        return StatefulBuilder(
          builder: (BuildContext ctx, StateSetter setModalState) {
            final double maxH = MediaQuery.sizeOf(ctx).height * 0.78;
            final double bottomPad = MediaQuery.viewInsetsOf(ctx).bottom + MediaQuery.paddingOf(ctx).bottom;
            final String q = filterKw.trim().toLowerCase();

            final List<Map<String, dynamic>> sections = _catalogAuthors.where((sec) {
              if (onlyCurAuthor && (_currentAuthorId ?? '').isNotEmpty) {
                return (sec['author_id'] ?? '').toString() == _currentAuthorId;
              }
              return true;
            }).toList();

            final List<Widget> listChildren = [];
            for (final Map<String, dynamic> sec in sections) {
              final String aName = (sec['author_name'] ?? '').toString();
              final int rating = int.tryParse('${sec['rating'] ?? 0}') ?? 0;
              final List<Map<String, dynamic>> items = ((sec['items'] as List?) ?? [])
                  .whereType<Map>()
                  .map((e) => Map<String, dynamic>.from(e))
                  .where((it) {
                    if (q.isEmpty) return true;
                    return aName.toLowerCase().contains(q) ||
                        (it['title'] ?? '').toString().toLowerCase().contains(q) ||
                        (it['series_title'] ?? '').toString().toLowerCase().contains(q);
                  })
                  .toList();
              if (items.isEmpty) continue;

              listChildren.add(
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
                  child: Row(
                    children: [
                      if (rating > 0) ...[
                        const Icon(CupertinoIcons.star_fill, size: 12.5, color: Color(0xFFF59E0B)),
                        const SizedBox(width: 3),
                        Text('$rating', style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 12, fontWeight: FontWeight.w700)),
                        const SizedBox(width: 6),
                      ],
                      Expanded(
                        child: Text(
                          '$aName · ${items.length} 本',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Color(0xFF93C5FD), fontSize: 13, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
              );

              for (final Map<String, dynamic> it in items) {
                final int g = int.tryParse('${it['gid']}') ?? 0;
                final bool isCur = g == _currentGid;
                final String partLbl = (it['part_label'] ?? '').toString();
                final int pages = int.tryParse('${it['filecount'] ?? 0}') ?? 0;
                listChildren.add(
                  GestureDetector(
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _switchToGallery(it);
                    },
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 7),
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: isCur ? const Color(0xFF0A84FF).withValues(alpha: 0.24) : Colors.white.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(
                          color: isCur ? const Color(0xFF0A84FF) : Colors.white.withValues(alpha: 0.12),
                          width: isCur ? 1.4 : 0.7,
                        ),
                      ),
                      child: Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: ExtendedImage.network(
                              ehBridgeRequest.coverUrl(g),
                              width: 44,
                              height: 60,
                              cache: true,
                              fit: BoxFit.cover,
                              clearMemoryCacheWhenDispose: true,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (partLbl.isNotEmpty || isCur || it['effective_uncensored'] == true || it['is_chinese'] == true)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 3),
                                    child: Wrap(
                                      spacing: 5,
                                      children: [
                                        if (isCur)
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                            decoration: BoxDecoration(color: const Color(0xFF0A84FF), borderRadius: BorderRadius.circular(6)),
                                            child: const Text('阅读中', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
                                          ),
                                        if (partLbl.isNotEmpty)
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                            decoration: BoxDecoration(color: const Color(0xFF8B5CF6).withValues(alpha: 0.35), borderRadius: BorderRadius.circular(6)),
                                            child: Text('第 $partLbl', style: const TextStyle(color: Color(0xFFDDD6FE), fontSize: 10, fontWeight: FontWeight.w700)),
                                          ),
                                        if (it['effective_uncensored'] == true)
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                            decoration: BoxDecoration(color: const Color(0xFF10B981).withValues(alpha: 0.25), borderRadius: BorderRadius.circular(6)),
                                            child: const Text('无修正', style: TextStyle(color: Color(0xFF6EE7B7), fontSize: 10, fontWeight: FontWeight.w600)),
                                          ),
                                        if (it['is_chinese'] == true)
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                            decoration: BoxDecoration(color: const Color(0xFFF59E0B).withValues(alpha: 0.25), borderRadius: BorderRadius.circular(6)),
                                            child: const Text('中文', style: TextStyle(color: Color(0xFFFCD34D), fontSize: 10, fontWeight: FontWeight.w600)),
                                          ),
                                      ],
                                    ),
                                  ),
                                Text(
                                  (it['title'] ?? 'GID $g').toString(),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600, height: 1.25),
                                ),
                                const SizedBox(height: 2),
                                Text('$pages 页', style: TextStyle(color: Colors.white.withValues(alpha: 0.56), fontSize: 11)),
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(CupertinoIcons.chevron_forward, size: 15, color: Colors.white.withValues(alpha: 0.45)),
                        ],
                      ),
                    ),
                  ),
                );
              }
            }

            return Container(
              height: maxH,
              decoration: BoxDecoration(
                color: const Color(0xFF10131C),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                border: Border.all(color: Colors.white.withValues(alpha: 0.14), width: 0.8),
              ),
              padding: EdgeInsets.fromLTRB(16, 12, 16, bottomPad + 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(999)),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '全部选集 · ${_catalogItems.length} 本已缓存',
                          style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700),
                        ),
                      ),
                      AppleGlassPill(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        color: _autoNextEnabled ? const Color(0xFF10B981).withValues(alpha: 0.25) : Colors.white12,
                        borderColor: _autoNextEnabled ? const Color(0xFF10B981) : Colors.white24,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => _autoNextEnabled = !_autoNextEnabled);
                          setModalState(() {});
                        },
                        child: Text(
                          _autoNextEnabled ? '自动连播: 开' : '自动连播: 关',
                          style: TextStyle(
                            color: _autoNextEnabled ? const Color(0xFF6EE7B7) : Colors.white70,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      GestureDetector(
                        onTap: () => Navigator.of(ctx).pop(),
                        child: const Padding(
                          padding: EdgeInsets.all(4),
                          child: Icon(CupertinoIcons.xmark, size: 18, color: Colors.white70),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      AppleGlassPill(
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5.5),
                        color: !onlyCurAuthor ? const Color(0xFF0A84FF) : Colors.white12,
                        borderColor: Colors.transparent,
                        onTap: () => setModalState(() => onlyCurAuthor = false),
                        child: Text('跨作者全部', style: TextStyle(color: !onlyCurAuthor ? Colors.white : Colors.white70, fontSize: 12, fontWeight: FontWeight.w600)),
                      ),
                      const SizedBox(width: 8),
                      AppleGlassPill(
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5.5),
                        color: onlyCurAuthor ? const Color(0xFF0A84FF) : Colors.white12,
                        borderColor: Colors.transparent,
                        onTap: () => setModalState(() => onlyCurAuthor = true),
                        child: Text('仅当前作者', style: TextStyle(color: onlyCurAuthor ? Colors.white : Colors.white70, fontSize: 12, fontWeight: FontWeight.w600)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  CupertinoSearchTextField(
                    controller: kwCtrl,
                    placeholder: '搜索作者名或本子标题...',
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    placeholderStyle: TextStyle(color: Colors.white.withValues(alpha: 0.45), fontSize: 13),
                    backgroundColor: Colors.white.withValues(alpha: 0.08),
                    onChanged: (String v) => setModalState(() => filterKw = v),
                  ),
                  const SizedBox(height: 6),
                  Expanded(
                    child: listChildren.isEmpty
                        ? Center(child: Text('没有匹配的已缓存作品', style: TextStyle(color: Colors.white.withValues(alpha: 0.55))))
                        : ListView(
                            physics: const BouncingScrollPhysics(),
                            children: listChildren,
                          ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
    kwCtrl.dispose();
  }

  BoxDecoration _hudDecoration(double radius) {
    return BoxDecoration(
      color: _hudFill,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: _hudBorder, width: 0.7),
      boxShadow: const [
        BoxShadow(color: Color(0x55000000), blurRadius: 16, offset: Offset(0, 6)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final double topPad = MediaQuery.paddingOf(context).top;
    final double bottomPad = MediaQuery.paddingOf(context).bottom;
    final double bottomDockBottom = bottomPad > 0 ? bottomPad + 8 : 16;

    return PopScope(
      canPop: !_manageMode,
      onPopInvokedWithResult: (bool didPop, _) {
        if (!didPop && _manageMode) {
          _exitManageMode();
        }
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: [
              if (_loading)
                const Center(child: CupertinoActivityIndicator(radius: 14, color: Colors.white))
              else if (_error != null)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(CupertinoIcons.exclamationmark_triangle, color: Colors.white54, size: 42),
                        const SizedBox(height: 12),
                        Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
                        const SizedBox(height: 16),
                        AppleGlassPill(
                          color: Colors.white.withValues(alpha: 0.16),
                          onTap: _loadPages,
                          child: const Text('重试', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                        ),
                      ],
                    ),
                  ),
                )
              else if (_pages.isEmpty)
                const Center(child: Text('暂无可阅读的图片', style: TextStyle(color: Colors.white70)))
              else if (_manageMode)
                _buildThreeColumnManageView(context, topPad, bottomPad)
              else
                GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: _toggleHud,
                  onLongPressStart: _handleLongPressCenter,
                  child: _verticalMode ? _buildVerticalReader() : _buildHorizontalReader(),
                ),

              // Top HUD Bar (shown in BOTH strip & page modes, zero BackdropFilter thermal cost)
              if (!_manageMode)
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  top: _showHud ? topPad + 8 : -(topPad + 96),
                  left: 14,
                  right: 14,
                  child: Container(
                    decoration: _hudDecoration(20),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    child: Row(
                      children: [
                        AppleGlassCircleButton(
                          icon: CupertinoIcons.back,
                          darkOverlay: true,
                          size: 34,
                          iconSize: 17,
                          onTap: () => Navigator.of(context).pop(_modified),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _resolvedTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: -0.2,
                                ),
                              ),
                              if (_pages.isNotEmpty)
                                ValueListenableBuilder<int>(
                                  valueListenable: _currentPageNotifier,
                                  builder: (_, int cur, __) {
                                    return Text(
                                      '第 ${cur + 1} / ${_pages.length} 页 · 长按中间删页',
                                      style: TextStyle(color: Colors.white.withValues(alpha: 0.68), fontSize: 11),
                                    );
                                  },
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        if (_catalogItems.length > 1) ...[
                          AppleGlassPill(
                            color: Colors.white.withValues(alpha: 0.14),
                            borderColor: Colors.white.withValues(alpha: 0.22),
                            padding: const EdgeInsets.symmetric(horizontal: 9.5, vertical: 6),
                            onTap: _showReaderCatalogSheet,
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(CupertinoIcons.collections, size: 13, color: Colors.white),
                                SizedBox(width: 4),
                                Text('选集', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                        if (_pages.isNotEmpty) ...[
                          AppleGlassCircleButton(
                            icon: CupertinoIcons.square_grid_3x2_fill,
                            darkOverlay: true,
                            size: 32,
                            iconSize: 15.5,
                            tooltip: '三列管理与删减广告页',
                            onTap: () => _enterManageMode(),
                          ),
                          const SizedBox(width: 6),
                        ],
                        AppleGlassPill(
                          color: Colors.white.withValues(alpha: 0.14),
                          borderColor: Colors.white.withValues(alpha: 0.22),
                          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                          onTap: _toggleMode,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _verticalMode ? CupertinoIcons.rectangle_split_3x1 : CupertinoIcons.book,
                                size: 13,
                                color: Colors.white,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                _verticalMode ? '条漫' : '翻页',
                                style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              // Nearby-Page Live Thumbnail Preview Strip (floats above bottom bar while scrubbing slider)
              if (!_manageMode && _pages.length > 1)
                ValueListenableBuilder<int?>(
                  valueListenable: _scrubPageNotifier,
                  builder: (_, int? scrubIdx, __) {
                    if (scrubIdx == null || !_showHud) {
                      return const SizedBox.shrink();
                    }
                    final List<int> nearby = [];
                    for (int offset = -2; offset <= 2; offset++) {
                      final int candidate = scrubIdx + offset;
                      if (candidate >= 0 && candidate < _pages.length) {
                        nearby.add(candidate);
                      }
                    }
                    return Positioned(
                      bottom: bottomDockBottom + 80,
                      left: 14,
                      right: 14,
                      child: Container(
                        decoration: _hudDecoration(18),
                        padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  '附近页面预览',
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.72),
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  '松手跳转 第 ${scrubIdx + 1} / ${_pages.length} 页',
                                  style: const TextStyle(
                                    color: Color(0xFF60A5FA),
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            SizedBox(
                              height: 98,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: nearby.map((int pIdx) {
                                  final bool isTarget = pIdx == scrubIdx;
                                  final _ReaderPageItem item = _pages[pIdx];
                                  return Expanded(
                                    child: GestureDetector(
                                      onTap: () {
                                        _scrubPageNotifier.value = null;
                                        _jumpToPage(pIdx);
                                      },
                                      child: Padding(
                                        padding: EdgeInsets.symmetric(horizontal: isTarget ? 3 : 4, vertical: isTarget ? 0 : 6),
                                        child: Container(
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(9),
                                            border: Border.all(
                                              color: isTarget ? const Color(0xFF0A84FF) : Colors.white.withValues(alpha: 0.2),
                                              width: isTarget ? 2.2 : 0.7,
                                            ),
                                            color: const Color(0xFF0B0E14),
                                          ),
                                          child: ClipRRect(
                                            borderRadius: BorderRadius.circular(7),
                                            child: Stack(
                                              fit: StackFit.expand,
                                              children: [
                                                ExtendedImage.network(
                                                  item.thumbUrl,
                                                  cache: true,
                                                  fit: BoxFit.cover,
                                                  clearMemoryCacheWhenDispose: true,
                                                ),
                                                Positioned(
                                                  bottom: 3,
                                                  left: 0,
                                                  right: 0,
                                                  child: Center(
                                                    child: Container(
                                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                                      decoration: BoxDecoration(
                                                        color: isTarget ? const Color(0xFF0A84FF) : Colors.black.withValues(alpha: 0.72),
                                                        borderRadius: BorderRadius.circular(999),
                                                      ),
                                                      child: Text(
                                                        '${pIdx + 1}',
                                                        style: const TextStyle(
                                                          color: Colors.white,
                                                          fontSize: 9.5,
                                                          fontWeight: FontWeight.w700,
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                }).toList(),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),

              // Bottom Scrubber & Menu Bar (available in BOTH Strip 条漫 and Page 翻页 modes!)
              if (!_manageMode && _pages.length > 1)
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  bottom: _showHud ? bottomDockBottom : -130,
                  left: 14,
                  right: 14,
                  child: Container(
                    decoration: _hudDecoration(22),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    child: ValueListenableBuilder<int>(
                      valueListenable: _currentPageNotifier,
                      builder: (_, int currentIdx, __) {
                        return ValueListenableBuilder<int?>(
                          valueListenable: _scrubPageNotifier,
                          builder: (_, int? scrubIdx, __) {
                            final int activeVal = (scrubIdx ?? currentIdx).clamp(0, _pages.length - 1);
                            return Row(
                              children: [
                                GestureDetector(
                                  onTap: activeVal > 0 ? () => _jumpToPage(activeVal - 1) : null,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                                    child: Icon(
                                      CupertinoIcons.chevron_left,
                                      size: 16,
                                      color: activeVal > 0 ? Colors.white : Colors.white24,
                                    ),
                                  ),
                                ),
                                Text(
                                  '${activeVal + 1}',
                                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                                ),
                                Expanded(
                                  child: SliderTheme(
                                    data: SliderTheme.of(context).copyWith(
                                      trackHeight: 3.5,
                                      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7.5),
                                      overlayShape: const RoundSliderOverlayShape(overlayRadius: 15),
                                      activeTrackColor: const Color(0xFF0A84FF),
                                      inactiveTrackColor: Colors.white.withValues(alpha: 0.22),
                                      thumbColor: Colors.white,
                                    ),
                                    child: Slider(
                                      value: activeVal.toDouble(),
                                      min: 0,
                                      max: (_pages.length - 1).toDouble(),
                                      onChangeStart: (double v) {
                                        HapticFeedback.selectionClick();
                                        _scrubPageNotifier.value = v.round().clamp(0, _pages.length - 1);
                                      },
                                      onChanged: (double v) {
                                        final int next = v.round().clamp(0, _pages.length - 1);
                                        if (_scrubPageNotifier.value != next) {
                                          HapticFeedback.selectionClick();
                                          _scrubPageNotifier.value = next;
                                        }
                                      },
                                      onChangeEnd: (double v) {
                                        final int target = v.round().clamp(0, _pages.length - 1);
                                        _scrubPageNotifier.value = null;
                                        _jumpToPage(target);
                                      },
                                    ),
                                  ),
                                ),
                                Text(
                                  '${_pages.length}',
                                  style: TextStyle(color: Colors.white.withValues(alpha: 0.72), fontSize: 12),
                                ),
                                GestureDetector(
                                  onTap: activeVal < _pages.length - 1
                                      ? () => _jumpToPage(activeVal + 1)
                                      : (_adjacentBook(1) != null ? () => _switchToGallery(_adjacentBook(1)!) : null),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                                    child: Icon(
                                      CupertinoIcons.chevron_right,
                                      size: 16,
                                      color: (activeVal < _pages.length - 1 || _adjacentBook(1) != null)
                                          ? Colors.white
                                          : Colors.white24,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 2),
                                if (_catalogItems.length > 1) ...[
                                  GestureDetector(
                                    onTap: _showReaderCatalogSheet,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: const Icon(CupertinoIcons.collections, size: 14.5, color: Colors.white),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                ],
                                GestureDetector(
                                  onTap: () => _enterManageMode(),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                                    decoration: BoxDecoration(
                                      color: Colors.white.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: const Icon(CupertinoIcons.square_grid_3x2, size: 15, color: Colors.white),
                                  ),
                                ),
                              ],
                            );
                          },
                        );
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 3-column miniature thumbnail manager for trimming ad/junk pages (uses w=260 low-heat thumbnails)
  Widget _buildThreeColumnManageView(BuildContext context, double topPad, double bottomPad) {
    final int selCnt = _selectedRelPaths.length;

    return Stack(
      fit: StackFit.expand,
      children: [
        GridView.builder(
          physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
          padding: EdgeInsets.fromLTRB(12, topPad + 76, 12, bottomPad + 94),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            crossAxisSpacing: 8,
            mainAxisSpacing: 8,
            childAspectRatio: 0.68,
          ),
          itemCount: _pages.length,
          itemBuilder: (BuildContext ctx, int idx) {
            final _ReaderPageItem page = _pages[idx];
            final bool selected = _selectedRelPaths.contains(page.relPath);
            return RepaintBoundary(
              child: GestureDetector(
                onTap: () => _toggleSelectPage(page.relPath),
                onLongPress: () => _previewSinglePage(page, idx),
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(
                      color: selected ? CupertinoColors.systemRed : Colors.white.withValues(alpha: 0.16),
                      width: selected ? 2.2 : 0.7,
                    ),
                    color: const Color(0xFF141822),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(11),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Opacity(
                          opacity: selected ? 0.55 : 1.0,
                          child: ExtendedImage.network(
                            page.thumbUrl,
                            cache: true,
                            fit: BoxFit.cover,
                            clearMemoryCacheWhenDispose: true,
                          ),
                        ),
                        Positioned(
                          top: 6,
                          left: 6,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.68),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              'P${idx + 1}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          bottom: 6,
                          right: 6,
                          child: Container(
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: selected ? CupertinoColors.systemRed : Colors.black.withValues(alpha: 0.52),
                              border: Border.all(color: Colors.white, width: 1.5),
                            ),
                            child: selected
                                ? const Icon(CupertinoIcons.checkmark, size: 13, color: Colors.white)
                                : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),

        // Top Bar
        Positioned(
          top: topPad + 8,
          left: 12,
          right: 12,
          child: Container(
            decoration: _hudDecoration(20),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        selCnt > 0 ? '已选中 $selCnt 页广告' : '页面删减管理 · 共 ${_pages.length} 页',
                        style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700),
                      ),
                      Text(
                        '轻点多选广告页 · 长按缩略图放大预览',
                        style: TextStyle(color: Colors.white.withValues(alpha: 0.65), fontSize: 11),
                      ),
                    ],
                  ),
                ),
                AppleGlassPill(
                  color: Colors.white.withValues(alpha: 0.14),
                  borderColor: Colors.white.withValues(alpha: 0.22),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  onTap: _quickSelectAdEdges,
                  child: const Text('首/尾页', style: TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w600)),
                ),
                const SizedBox(width: 8),
                AppleGlassPill(
                  color: const Color(0xFF0A84FF),
                  borderColor: Colors.transparent,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  onTap: _exitManageMode,
                  child: const Text('完成', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                ),
              ],
            ),
          ),
        ),

        // Bottom Delete Action Dock
        Positioned(
          bottom: bottomPad > 0 ? bottomPad + 10 : 18,
          left: 18,
          right: 18,
          child: Container(
            decoration: _hudDecoration(22),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                if (selCnt > 0)
                  AppleGlassPill(
                    color: Colors.white.withValues(alpha: 0.12),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    onTap: _deleting
                        ? null
                        : () {
                            HapticFeedback.selectionClick();
                            setState(() => _selectedRelPaths.clear());
                          },
                    child: const Text('清空勾选', style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600)),
                  ),
                if (selCnt > 0) const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: selCnt > 0 ? CupertinoColors.systemRed : Colors.white.withValues(alpha: 0.14),
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: Colors.white.withValues(alpha: 0.12),
                      disabledForegroundColor: Colors.white54,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
                    ),
                    icon: _deleting
                        ? const CupertinoActivityIndicator(color: Colors.white)
                        : const Icon(CupertinoIcons.trash_fill, size: 17),
                    label: Text(
                      _deleting
                          ? '正在删除...'
                          : (selCnt > 0 ? '永久删除所选 $selCnt 页广告' : '请勾选要删除的广告页'),
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                    ),
                    onPressed: (selCnt > 0 && !_deleting) ? _confirmAndDeleteSelected : null,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildVerticalReader() {
    final Map<String, dynamic>? nextBook = _adjacentBook(1);
    final bool hasNext = nextBook != null;

    return NotificationListener<ScrollNotification>(
      onNotification: (ScrollNotification n) {
        if (n is ScrollUpdateNotification &&
            _scrollCtrl.hasClients &&
            _pages.isNotEmpty &&
            DateTime.now().isAfter(_ignoreScrollSyncUntil)) {
          final double maxExt = _scrollCtrl.position.maxScrollExtent;
          if (maxExt > 0) {
            final int est = ((_scrollCtrl.offset / maxExt) * (_pages.length - 1)).round().clamp(0, _pages.length - 1);
            if (est != _currentPageNotifier.value) {
              _currentPageNotifier.value = est;
            }
          }
        }
        // Pull further past bottom of last page -> auto-advance to next comic (including across authors)
        if (_autoNextEnabled &&
            hasNext &&
            !_switchingBook &&
            DateTime.now().isAfter(_ignoreAutoNextUntil) &&
            n.metrics.maxScrollExtent > 120 &&
            n.metrics.pixels > n.metrics.maxScrollExtent + 58) {
          HapticFeedback.mediumImpact();
          _switchToGallery(nextBook);
        }
        return false;
      },
      child: ListView.builder(
        controller: _scrollCtrl,
        cacheExtent: 1200,
        physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
        padding: EdgeInsets.zero,
        itemCount: _pages.length + (hasNext ? 1 : 0),
        itemBuilder: (BuildContext context, int i) {
          if (hasNext && i == _pages.length) {
            final String nextAuthor = (nextBook['author_name'] ?? '').toString();
            final String nextTitle = (nextBook['title'] ?? '').toString();
            final bool cross = (_currentAuthorId ?? '').isNotEmpty &&
                (nextBook['author_id'] ?? '').toString().isNotEmpty &&
                nextBook['author_id'] != _currentAuthorId;
            return GestureDetector(
              onTap: () => _switchToGallery(nextBook),
              child: Container(
                margin: const EdgeInsets.fromLTRB(18, 28, 18, 64),
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
                decoration: BoxDecoration(
                  color: const Color(0xFF141822),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: const Color(0xFF0A84FF).withValues(alpha: 0.45)),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      cross ? '跨作者下一本 · $nextAuthor' : '下一本 · $nextAuthor',
                      style: const TextStyle(color: Color(0xFF60A5FA), fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      nextTitle,
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _autoNextEnabled ? '继续上拉或点击立即连播' : '点击进入下一本',
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.65), fontSize: 11.5),
                    ),
                  ],
                ),
              ),
            );
          }
          return RepaintBoundary(
            child: ExtendedImage.network(
              _pages[i].url,
              cache: true,
              fit: BoxFit.fitWidth,
              width: double.infinity,
              clearMemoryCacheWhenDispose: true,
              loadStateChanged: (ExtendedImageState st) {
                if (st.extendedImageLoadState == LoadState.loading) {
                  return SizedBox(
                    height: 360,
                    child: Center(
                      child: Text(
                        'P${i + 1}',
                        style: TextStyle(color: Colors.white.withValues(alpha: 0.3), fontSize: 22, fontWeight: FontWeight.w700),
                      ),
                    ),
                  );
                }
                return null;
              },
            ),
          );
        },
      ),
    );
  }

  Widget _buildHorizontalReader() {
    final Map<String, dynamic>? nextBook = _adjacentBook(1);
    return NotificationListener<ScrollNotification>(
      onNotification: (ScrollNotification n) {
        if (_autoNextEnabled &&
            nextBook != null &&
            !_switchingBook &&
            _pages.isNotEmpty &&
            _currentPageNotifier.value >= _pages.length - 1 &&
            DateTime.now().isAfter(_ignoreAutoNextUntil)) {
          final bool overPulled = (n is OverscrollNotification && n.overscroll > 26) ||
              (n.metrics.pixels > n.metrics.maxScrollExtent + 44);
          if (overPulled) {
            HapticFeedback.mediumImpact();
            _switchToGallery(nextBook);
          }
        }
        return false;
      },
      child: ExtendedImageGesturePageView.builder(
        controller: _pageCtrl,
        itemCount: _pages.length,
        onPageChanged: (int i) => _currentPageNotifier.value = i,
        itemBuilder: (BuildContext context, int i) {
          return ExtendedImage.network(
            _pages[i].url,
            cache: true,
            fit: BoxFit.contain,
            clearMemoryCacheWhenDispose: true,
            mode: ExtendedImageMode.gesture,
            initGestureConfigHandler: (_) => GestureConfig(
              minScale: 1.0,
              maxScale: 4.0,
              inPageView: true,
            ),
          );
        },
      ),
    );
  }
}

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
  final bool initialManageMode;

  const EhBridgeReaderPage({
    super.key,
    required this.gid,
    required this.title,
    this.initialManageMode = false,
  });

  @override
  State<EhBridgeReaderPage> createState() => _EhBridgeReaderPageState();
}

class _EhBridgeReaderPageState extends State<EhBridgeReaderPage> {
  static const Color _hudFill = Color(0xE8141822);
  static const Color _hudBorder = Color(0x26FFFFFF);

  bool _loading = true;
  bool _deleting = false;
  String? _error;
  List<_ReaderPageItem> _pages = [];
  String _resolvedTitle = '';

  bool _verticalMode = true;
  bool _showHud = true;
  bool _manageMode = false;
  bool _modified = false;

  /// Reactive page index — avoids calling setState() during scroll/swipe frames (saves battery & thermal).
  final ValueNotifier<int> _currentPageNotifier = ValueNotifier<int>(0);
  /// Non-null while user drags the bottom progress slider; drives the nearby-page thumbnail strip.
  final ValueNotifier<int?> _scrubPageNotifier = ValueNotifier<int?>(null);

  DateTime _ignoreScrollSyncUntil = DateTime.fromMillisecondsSinceEpoch(0);
  final Set<String> _selectedRelPaths = {};
  final ScrollController _scrollCtrl = ScrollController();
  late final ExtendedPageController _pageCtrl;

  @override
  void initState() {
    super.initState();
    _resolvedTitle = widget.title;
    _manageMode = widget.initialManageMode;
    _pageCtrl = ExtendedPageController(initialPage: 0);
    _loadPages();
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

  Future<void> _loadPages() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final Map<String, dynamic> data = await ehBridgeRequest.fetchGalleryPages(widget.gid);
      final List<dynamic> rawPages = (data['pages'] as List?) ?? [];
      if (!mounted) return;
      setState(() {
        _resolvedTitle = (data['title'] ?? widget.title).toString();
        _parsePages(rawPages);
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
      final Map<String, dynamic> res = await ehBridgeRequest.deleteGalleryPages(widget.gid, targets);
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
                                  onTap: activeVal < _pages.length - 1 ? () => _jumpToPage(activeVal + 1) : null,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                                    child: Icon(
                                      CupertinoIcons.chevron_right,
                                      size: 16,
                                      color: activeVal < _pages.length - 1 ? Colors.white : Colors.white24,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 2),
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
        return false;
      },
      child: ListView.builder(
        controller: _scrollCtrl,
        cacheExtent: 1200,
        physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
        padding: EdgeInsets.zero,
        itemCount: _pages.length,
        itemBuilder: (BuildContext context, int i) {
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
    return ExtendedImageGesturePageView.builder(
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
    );
  }
}

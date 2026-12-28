/// Native full-screen Apple Photos/Books style manga reader for cached EH-Bridge works
/// - Long press center of screen triggers Taptic haptic & enters 3-column miniature page manager
/// - Supports permanent deletion of ad/spam pages from local NAS disk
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

  const _ReaderPageItem({
    required this.name,
    required this.relPath,
    required this.url,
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
  bool _loading = true;
  bool _deleting = false;
  String? _error;
  List<_ReaderPageItem> _pages = [];
  String _resolvedTitle = '';

  bool _verticalMode = true;
  bool _showHud = true;
  bool _manageMode = false;
  bool _modified = false;
  int _currentIndex = 0;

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
        items.add(_ReaderPageItem(name: name, relPath: rel, url: url));
      }
    }
    _pages = items;
    if (_pages.isEmpty) {
      _currentIndex = 0;
    } else if (_currentIndex >= _pages.length) {
      _currentIndex = _pages.length - 1;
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
    // Middle zone (avoid accidental triggers on outer 15% edge zones)
    if (nx >= 0.14 && nx <= 0.86 && ny >= 0.12 && ny <= 0.88) {
      _enterManageMode(fromLongPress: true);
    }
  }

  void _toggleMode() {
    HapticFeedback.selectionClick();
    setState(() => _verticalMode = !_verticalMode);
    if (!_verticalMode && _pageCtrl.hasClients) {
      _pageCtrl.jumpToPage(_currentIndex);
    }
  }

  void _jumpToPage(int idx) {
    if (_pages.isEmpty) return;
    final int clamped = idx.clamp(0, _pages.length - 1);
    setState(() => _currentIndex = clamped);
    if (!_verticalMode && _pageCtrl.hasClients) {
      _pageCtrl.jumpToPage(clamped);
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
          color: Colors.black.withValues(alpha: 0.92),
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
                        color: Colors.black.withValues(alpha: 0.65),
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

  @override
  Widget build(BuildContext context) {
    final double topPad = MediaQuery.paddingOf(context).top;
    final double bottomPad = MediaQuery.paddingOf(context).bottom;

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

              // Normal Reading Floating Liquid Glass Top HUD
              if (!_manageMode)
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  top: _showHud ? topPad + 8 : -(topPad + 90),
                  left: 14,
                  right: 14,
                  child: AppleGlassSurface(
                    borderRadius: 22,
                    blur: 26,
                    tintColor: const Color(0xFF141822).withValues(alpha: 0.72),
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
                                Text(
                                  '第 ${_currentIndex + 1} / ${_pages.length} 页 · 长按屏幕中间删页',
                                  style: TextStyle(color: Colors.white.withValues(alpha: 0.68), fontSize: 11),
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

              // Normal Horizontal Reading Bottom Scrubber
              if (!_manageMode && _pages.length > 1 && !_verticalMode)
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  bottom: _showHud ? (bottomPad > 0 ? bottomPad + 8 : 16) : -120,
                  left: 18,
                  right: 18,
                  child: AppleGlassSurface(
                    borderRadius: 24,
                    blur: 26,
                    tintColor: const Color(0xFF141822).withValues(alpha: 0.72),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Row(
                      children: [
                        Text(
                          '${_currentIndex + 1}',
                          style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                        Expanded(
                          child: SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              trackHeight: 3,
                              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                              activeTrackColor: const Color(0xFF0A84FF),
                              inactiveTrackColor: Colors.white.withValues(alpha: 0.22),
                              thumbColor: Colors.white,
                            ),
                            child: Slider(
                              value: _currentIndex.toDouble(),
                              min: 0,
                              max: (_pages.length - 1).toDouble(),
                              onChanged: (double v) {
                                final int next = v.round();
                                if (next != _currentIndex) {
                                  HapticFeedback.selectionClick();
                                  _jumpToPage(next);
                                }
                              },
                            ),
                          ),
                        ),
                        Text(
                          '${_pages.length}',
                          style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 3-column miniature thumbnail manager for trimming ad/junk pages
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
            return GestureDetector(
              onTap: () => _toggleSelectPage(page.relPath),
              onLongPress: () => _previewSinglePage(page, idx),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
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
                          page.url,
                          cache: true,
                          fit: BoxFit.cover,
                        ),
                      ),
                      Positioned(
                        top: 6,
                        left: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.64),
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
                            color: selected ? CupertinoColors.systemRed : Colors.black.withValues(alpha: 0.48),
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
            );
          },
        ),

        // Top Frosted Manager Bar
        Positioned(
          top: topPad + 8,
          left: 12,
          right: 12,
          child: AppleGlassSurface(
            borderRadius: 22,
            blur: 26,
            tintColor: const Color(0xFF161B26).withValues(alpha: 0.80),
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

        // Bottom Frosted Delete Action Dock
        Positioned(
          bottom: bottomPad > 0 ? bottomPad + 10 : 18,
          left: 18,
          right: 18,
          child: AppleGlassSurface(
            borderRadius: 24,
            blur: 28,
            tintColor: const Color(0xFF161B26).withValues(alpha: 0.82),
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
        if (n is ScrollUpdateNotification && _scrollCtrl.hasClients && _pages.isNotEmpty) {
          final double maxExt = _scrollCtrl.position.maxScrollExtent;
          if (maxExt > 0) {
            final int est = ((_scrollCtrl.offset / maxExt) * (_pages.length - 1)).round().clamp(0, _pages.length - 1);
            if (est != _currentIndex) {
              setState(() => _currentIndex = est);
            }
          }
        }
        return false;
      },
      child: ListView.builder(
        controller: _scrollCtrl,
        physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
        padding: EdgeInsets.zero,
        itemCount: _pages.length,
        itemBuilder: (BuildContext context, int i) {
          return ExtendedImage.network(
            _pages[i].url,
            cache: true,
            fit: BoxFit.fitWidth,
            width: double.infinity,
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
          );
        },
      ),
    );
  }

  Widget _buildHorizontalReader() {
    return ExtendedImageGesturePageView.builder(
      controller: _pageCtrl,
      itemCount: _pages.length,
      onPageChanged: (int i) => setState(() => _currentIndex = i),
      itemBuilder: (BuildContext context, int i) {
        return ExtendedImage.network(
          _pages[i].url,
          cache: true,
          fit: BoxFit.contain,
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

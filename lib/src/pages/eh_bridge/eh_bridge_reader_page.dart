/// Native full-screen Apple Photos/Books style manga reader for cached EH-Bridge works
/// (AI-assisted extension for jiangtian616/JHenTai, Apache-2.0).
import 'package:extended_image/extended_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jhentai/src/network/eh_bridge_request.dart';
import 'package:jhentai/src/widget/apple_glass.dart';

class EhBridgeReaderPage extends StatefulWidget {
  final int gid;
  final String title;

  const EhBridgeReaderPage({
    super.key,
    required this.gid,
    required this.title,
  });

  @override
  State<EhBridgeReaderPage> createState() => _EhBridgeReaderPageState();
}

class _EhBridgeReaderPageState extends State<EhBridgeReaderPage> {
  bool _loading = true;
  String? _error;
  List<String> _pageUrls = [];
  String _resolvedTitle = '';

  bool _verticalMode = true;
  bool _showHud = true;
  int _currentIndex = 0;

  final ScrollController _scrollCtrl = ScrollController();
  late final ExtendedPageController _pageCtrl;

  @override
  void initState() {
    super.initState();
    _resolvedTitle = widget.title;
    _pageCtrl = ExtendedPageController(initialPage: 0);
    _loadPages();
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    _pageCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadPages() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final Map<String, dynamic> data = await ehBridgeRequest.fetchGalleryPages(widget.gid);
      final List<dynamic> rawPages = (data['pages'] as List?) ?? [];
      final List<String> urls = rawPages
          .whereType<Map>()
          .map((m) => ehBridgeRequest.resolveUrl((m['url'] ?? '').toString()))
          .where((u) => u.isNotEmpty)
          .toList();
      if (mounted) {
        setState(() {
          _resolvedTitle = (data['title'] ?? widget.title).toString();
          _pageUrls = urls;
          _loading = false;
        });
      }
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
    HapticFeedback.selectionClick();
    setState(() => _showHud = !_showHud);
  }

  void _toggleMode() {
    HapticFeedback.selectionClick();
    setState(() => _verticalMode = !_verticalMode);
    if (!_verticalMode && _pageCtrl.hasClients) {
      _pageCtrl.jumpToPage(_currentIndex);
    }
  }

  void _jumpToPage(int idx) {
    final int clamped = idx.clamp(0, _pageUrls.length - 1);
    setState(() => _currentIndex = clamped);
    if (!_verticalMode && _pageCtrl.hasClients) {
      _pageCtrl.jumpToPage(clamped);
    }
  }

  @override
  Widget build(BuildContext context) {
    final double topPad = MediaQuery.paddingOf(context).top;
    final double bottomPad = MediaQuery.paddingOf(context).bottom;

    return AnnotatedRegion<SystemUiOverlayStyle>(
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
            else if (_pageUrls.isEmpty)
              const Center(child: Text('暂无可阅读的图片', style: TextStyle(color: Colors.white70)))
            else
              GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _toggleHud,
                child: _verticalMode ? _buildVerticalReader() : _buildHorizontalReader(),
              ),

            // Top Floating Liquid Glass HUD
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
                      onTap: () => Navigator.of(context).pop(),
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
                          if (_pageUrls.isNotEmpty)
                            Text(
                              '第 ${_currentIndex + 1} / ${_pageUrls.length} 页',
                              style: TextStyle(color: Colors.white.withValues(alpha: 0.68), fontSize: 11),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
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

            // Bottom Floating Liquid Glass Scrubber (in horizontal page mode or with >1 pages)
            if (_pageUrls.length > 1 && !_verticalMode)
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
                            max: (_pageUrls.length - 1).toDouble(),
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
                        '${_pageUrls.length}',
                        style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildVerticalReader() {
    return NotificationListener<ScrollNotification>(
      onNotification: (ScrollNotification n) {
        if (n is ScrollUpdateNotification && _scrollCtrl.hasClients && _pageUrls.isNotEmpty) {
          final double maxExt = _scrollCtrl.position.maxScrollExtent;
          if (maxExt > 0) {
            final int est = ((_scrollCtrl.offset / maxExt) * (_pageUrls.length - 1)).round().clamp(0, _pageUrls.length - 1);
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
        itemCount: _pageUrls.length,
        itemBuilder: (BuildContext context, int i) {
          return ExtendedImage.network(
            _pageUrls[i],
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
      itemCount: _pageUrls.length,
      onPageChanged: (int i) => setState(() => _currentIndex = i),
      itemBuilder: (BuildContext context, int i) {
        return ExtendedImage.network(
          _pageUrls[i],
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

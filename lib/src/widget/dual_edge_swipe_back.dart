/// Global Dual-Edge (Left & Right) Swipe-Back Gesture with Taptic Haptics & Apple Liquid Glass
/// Bezier Edge Indicator — strictly tracks pushed PageRoutes so root/blank screens & Quick Search
/// can NEVER misfire or pop into a frozen white overlay
/// (AI-assisted UI/UX enhancement for jiangtian616/JHenTai, Apache-2.0).
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/pages/home_page.dart';
import 'package:jhentai/src/routes/routes.dart';
import 'package:jhentai/src/setting/preference_setting.dart';
import 'package:jhentai/src/setting/style_setting.dart';

/// Tracks pushed routes strictly across root and nested navigators so edge swipe-back
/// ONLY activates on real pushed sub-pages (never on Home, Quick Search drawer, BlankPage, or LockPage).
class AppleSwipeBackController {
  AppleSwipeBackController._();

  static final ValueNotifier<bool> canPopNotifier = ValueNotifier<bool>(false);
  static int routeEpoch = 0;
  static int userGestureEpoch = 0;
  static bool activeCupertinoUserGesture = false;
  static bool _popInFlight = false;

  static final List<Route<dynamic>> _rootStack = [];

  static const Set<String> _protectedRootRoutes = {
    Routes.home,
    Routes.mobileLayoutV2,
    Routes.desktopHome,
    Routes.lock,
    Routes.blank,
  };

  static bool _isProtectedRoute(Route<dynamic>? route) {
    if (route == null) return true;
    final String? cleanName = route.settings.name?.split('?').first;
    if (cleanName != null && _protectedRootRoutes.contains(cleanName)) {
      return true;
    }
    return false;
  }

  static void onRoutePushed(Route<dynamic> route) {
    if (!_rootStack.contains(route)) {
      _rootStack.add(route);
    }
    notifyRouteChanged();
  }

  static void onRoutePopped(Route<dynamic> route) {
    _rootStack.remove(route);
    notifyRouteChanged();
  }

  static void onRouteRemoved(Route<dynamic> route) {
    _rootStack.remove(route);
    notifyRouteChanged();
  }

  static void onRouteReplaced({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final int idx = oldRoute != null ? _rootStack.indexOf(oldRoute) : -1;
    if (idx >= 0 && newRoute != null) {
      _rootStack[idx] = newRoute;
    } else {
      if (oldRoute != null) _rootStack.remove(oldRoute);
      if (newRoute != null && !_rootStack.contains(newRoute)) _rootStack.add(newRoute);
    }
    notifyRouteChanged();
  }

  static void notifyRouteChanged() {
    routeEpoch++;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      canPopNotifier.value = canPopAnyRoute();
    });
  }

  static void notifyUserGestureStarted() {
    userGestureEpoch++;
    activeCupertinoUserGesture = true;
  }

  static void notifyUserGestureStopped() {
    activeCupertinoUserGesture = false;
  }

  /// Strict eligibility check:
  /// Only `true` when there is a real non-root `PageRoute` on top (`_rootStack.length >= 2`,
  /// or >= 2 routes in tablet right/left column) AND top route is not Home/Lock/Blank!
  /// Notice: LocalHistoryEntry (like Scaffold drawer / endDrawer Quick Search) does NOT count!
  static bool canPopAnyRoute() {
    // 1. Check root navigator first
    if (_rootStack.isNotEmpty) {
      final Route<dynamic> top = _rootStack.last;
      if ((top.settings.name?.split('?').first) == Routes.lock) {
        return false;
      }
      final int pageCount = _rootStack.whereType<PageRoute<dynamic>>().length;
      if (_rootStack.length >= 2 &&
          pageCount >= 2 &&
          top is PageRoute<dynamic> &&
          !top.isFirst &&
          !_isProtectedRoute(top) &&
          (Get.key.currentState?.canPop() == true)) {
        return true;
      }
    }

    // 2. Tablet / Desktop nested columns (only if >= 2 routes in that column and top != Blank/Home)
    if (!styleSetting.isInMobileLayout) {
      final int rightId = styleSetting.isInV2Layout ? rightV2 : right;
      final int leftId = styleSetting.isInV2Layout ? leftV2 : left;
      final NavigatorState? rightNav = Get.global(rightId).currentState;
      final NavigatorState? leftNav = Get.global(leftId).currentState;

      // Require rightRouting / leftRouting not on protected blank/home base
      final String rCur = rightRouting.current.split('?').first;
      if (rightNav != null &&
          rightNav.canPop() &&
          rCur.isNotEmpty &&
          !_protectedRootRoutes.contains(rCur)) {
        return true;
      }

      final String lCur = leftRouting.current.split('?').first;
      if (leftNav != null &&
          leftNav.canPop() &&
          lCur.isNotEmpty &&
          !_protectedRootRoutes.contains(lCur)) {
        return true;
      }
    }

    return false;
  }

  /// Safely pops only a genuine top sub-page (never pops root Home/Blank/Drawer/Lock).
  static Future<bool> popTopAnyRoute() async {
    if (_popInFlight) return false;
    if (!canPopAnyRoute()) return false;

    _popInFlight = true;
    try {
      if (_rootStack.length >= 2) {
        final Route<dynamic> top = _rootStack.last;
        if (top is PageRoute<dynamic> && !top.isFirst && !_isProtectedRoute(top)) {
          final NavigatorState? nav = Get.key.currentState;
          if (nav != null && nav.canPop() && !nav.userGestureInProgress) {
            return await nav.maybePop();
          }
          return false;
        }
      }

      if (!styleSetting.isInMobileLayout) {
        final int rightId = styleSetting.isInV2Layout ? rightV2 : right;
        final int leftId = styleSetting.isInV2Layout ? leftV2 : left;
        final NavigatorState? rightNav = Get.global(rightId).currentState;
        final String rCur = rightRouting.current.split('?').first;
        if (rightNav != null &&
            rightNav.canPop() &&
            !rightNav.userGestureInProgress &&
            rCur.isNotEmpty &&
            !_protectedRootRoutes.contains(rCur)) {
          return await rightNav.maybePop();
        }

        final NavigatorState? leftNav = Get.global(leftId).currentState;
        final String lCur = leftRouting.current.split('?').first;
        if (leftNav != null &&
            leftNav.canPop() &&
            !leftNav.userGestureInProgress &&
            lCur.isNotEmpty &&
            !_protectedRootRoutes.contains(lCur)) {
          return await leftNav.maybePop();
        }
      }
      return false;
    } finally {
      Future<void>.delayed(const Duration(milliseconds: 280), () {
        _popInFlight = false;
      });
    }
  }
}

class AppleSwipeBackObserver extends NavigatorObserver {
  final bool trackRootStack;

  AppleSwipeBackObserver({this.trackRootStack = true});

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (trackRootStack) {
      AppleSwipeBackController.onRoutePushed(route);
    } else {
      AppleSwipeBackController.notifyRouteChanged();
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (trackRootStack) {
      AppleSwipeBackController.onRoutePopped(route);
    } else {
      AppleSwipeBackController.notifyRouteChanged();
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (trackRootStack) {
      AppleSwipeBackController.onRouteRemoved(route);
    } else {
      AppleSwipeBackController.notifyRouteChanged();
    }
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (trackRootStack) {
      AppleSwipeBackController.onRouteReplaced(newRoute: newRoute, oldRoute: oldRoute);
    } else {
      AppleSwipeBackController.notifyRouteChanged();
    }
  }

  @override
  void didStartUserGesture(Route<dynamic> route, Route<dynamic>? previousRoute) {
    AppleSwipeBackController.notifyUserGestureStarted();
  }

  @override
  void didStopUserGesture() {
    AppleSwipeBackController.notifyUserGestureStopped();
  }
}

/// Wraps the root Navigator host inside [AppManager] to provide:
/// 1. Left-edge swipe-back (enhancing native Cupertino route pop with crisp Taptic haptics & non-Cupertino fallback).
/// 2. Right-edge swipe-back ONLY across real pushed sub-pages with a live Apple Liquid Glass fluid Bezier tab & haptics.
/// 3. 100% pass-through on Home / Blank / Drawer screens so Quick Search endDrawer opens & closes seamlessly.
class DualEdgeSwipeBackOverlay extends StatefulWidget {
  final Widget child;

  const DualEdgeSwipeBackOverlay({super.key, required this.child});

  @override
  State<DualEdgeSwipeBackOverlay> createState() => _DualEdgeSwipeBackOverlayState();
}

class _DualEdgeSwipeBackOverlayState extends State<DualEdgeSwipeBackOverlay> with SingleTickerProviderStateMixin {
  static const double _edgeTriggerZone = 24.0;
  static const double _popThreshold = 52.0;
  static const double _cancelThreshold = 40.0;
  static const double _flickVelocity = 340.0;

  // Passive Left-Edge tracking (never steals arena from Cupertino interactive back)
  int? _leftPointerId;
  Offset? _leftStartPos;
  DateTime? _leftStartTime;
  int _leftStartRouteEpoch = 0;
  int _leftStartGestureEpoch = 0;
  bool _leftHorizontalLocked = false;
  bool _leftVibrated = false;
  bool _leftPopEligible = false;
  double _leftFallbackProgress = 0.0;
  double _leftPointerY = 0.0;

  // Active Right-Edge tracking (strictly disabled on root Home / Blank screens)
  bool _rightDragging = false;
  double _rightDragPx = 0.0;
  double _rightPointerY = 0.0;
  bool _rightVibrated = false;
  bool _canPopRoute = AppleSwipeBackController.canPopAnyRoute();
  Worker? _swipePrefWorker;

  late final AnimationController _retractCtrl;
  Animation<double>? _retractAnim;
  bool _retractIsLeft = false;

  @override
  void initState() {
    super.initState();
    AppleSwipeBackController.canPopNotifier.addListener(_handleCanPopChanged);
    _swipePrefWorker = ever<bool>(preferenceSetting.enableSwipeBackGesture, (_) {
      if (mounted) setState(() {});
    });
    _retractCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 220));
    _retractCtrl.addListener(() {
      if (!mounted || _retractAnim == null) return;
      setState(() {
        if (_retractIsLeft) {
          _leftFallbackProgress = _retractAnim!.value;
        } else {
          _rightDragPx = _retractAnim!.value;
        }
      });
    });
  }

  void _handleCanPopChanged() {
    final bool next = AppleSwipeBackController.canPopNotifier.value;
    if (mounted && next != _canPopRoute) {
      setState(() => _canPopRoute = next);
    }
  }

  @override
  void dispose() {
    AppleSwipeBackController.canPopNotifier.removeListener(_handleCanPopChanged);
    _swipePrefWorker?.dispose();
    _retractCtrl.dispose();
    super.dispose();
  }

  bool get _swipeBackEnabled => preferenceSetting.enableSwipeBackGesture.isTrue;

  void _animateRetract({required bool isLeft, required double from}) {
    _retractCtrl.stop();
    _retractIsLeft = isLeft;
    _retractAnim = Tween<double>(begin: from, end: 0.0).animate(
      CurvedAnimation(parent: _retractCtrl, curve: Curves.easeOutCubic),
    );
    _retractCtrl.forward(from: 0.0);
  }

  // ---------- Passive Left Edge Handlers ----------
  void _onPointerDown(PointerDownEvent e) {
    if (!_swipeBackEnabled) return;
    if (e.position.dx <= _edgeTriggerZone && _leftPointerId == null) {
      if (!AppleSwipeBackController.canPopAnyRoute()) return;

      _leftPointerId = e.pointer;
      _leftStartPos = e.position;
      _leftPointerY = e.position.dy;
      _leftStartTime = DateTime.now();
      _leftStartRouteEpoch = AppleSwipeBackController.routeEpoch;
      _leftStartGestureEpoch = AppleSwipeBackController.userGestureEpoch;
      _leftHorizontalLocked = false;
      _leftVibrated = false;
      _leftPopEligible = true;
    }
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (e.pointer != _leftPointerId || !_leftPopEligible || _leftStartPos == null) return;

    final double dx = e.position.dx - _leftStartPos!.dx;
    final double dy = e.position.dy - _leftStartPos!.dy;
    _leftPointerY = e.position.dy;

    if (!_leftHorizontalLocked) {
      if (dx.abs() < 10 && dy.abs() < 10) return;
      if (dx > 10 && dx > dy.abs() * 1.25) {
        _leftHorizontalLocked = true;
      } else {
        _leftPopEligible = false;
        return;
      }
    }

    if (dx >= _popThreshold && !_leftVibrated) {
      HapticFeedback.mediumImpact();
      _leftVibrated = true;
    } else if (dx < _cancelThreshold && _leftVibrated) {
      HapticFeedback.selectionClick();
      _leftVibrated = false;
    }

    final bool cupertinoActive = AppleSwipeBackController.userGestureEpoch != _leftStartGestureEpoch ||
        AppleSwipeBackController.activeCupertinoUserGesture;
    if (!cupertinoActive) {
      setState(() {
        _leftFallbackProgress = dx.clamp(0.0, 110.0);
      });
    } else if (_leftFallbackProgress != 0.0) {
      setState(() => _leftFallbackProgress = 0.0);
    }
  }

  void _onPointerUpOrCancel(PointerEvent e) {
    if (e.pointer != _leftPointerId) return;

    final Offset? start = _leftStartPos;
    final DateTime? t0 = _leftStartTime;
    final bool locked = _leftHorizontalLocked && _leftPopEligible;
    final bool alreadyVibrated = _leftVibrated;
    final int startRouteEpoch = _leftStartRouteEpoch;
    final int startGestureEpoch = _leftStartGestureEpoch;
    final double currentVisual = _leftFallbackProgress;

    _leftPointerId = null;
    _leftStartPos = null;
    _leftStartTime = null;
    _leftHorizontalLocked = false;
    _leftVibrated = false;
    _leftPopEligible = false;

    if (currentVisual > 0) {
      _animateRetract(isLeft: true, from: currentVisual);
    }

    if (!locked || start == null || t0 == null || e is PointerCancelEvent) return;

    final double dx = e.position.dx - start.dx;
    final double elapsedMs = DateTime.now().difference(t0).inMilliseconds.clamp(1, 10000).toDouble();
    final double velocityPxPerSec = dx * 1000.0 / elapsedMs;
    final bool shouldPop = dx >= _popThreshold || (dx >= 20.0 && velocityPxPerSec >= _flickVelocity);

    if (!shouldPop) return;

    Future<void>.delayed(const Duration(milliseconds: 24), () async {
      final bool routeChanged = AppleSwipeBackController.routeEpoch != startRouteEpoch;
      final bool cupertinoHandled = AppleSwipeBackController.userGestureEpoch != startGestureEpoch;

      if (routeChanged) {
        if (!alreadyVibrated) {
          HapticFeedback.mediumImpact();
        }
        return;
      }

      if (!cupertinoHandled && AppleSwipeBackController.canPopAnyRoute()) {
        if (!alreadyVibrated) {
          HapticFeedback.mediumImpact();
        }
        await AppleSwipeBackController.popTopAnyRoute();
      }
    });
  }

  // ---------- Active Right Edge Handlers ----------
  void _onRightDragStart(DragStartDetails details) {
    if (!AppleSwipeBackController.canPopAnyRoute()) return;
    _retractCtrl.stop();
    setState(() {
      _rightDragging = true;
      _rightDragPx = 0.0;
      _rightPointerY = details.globalPosition.dy;
      _rightVibrated = false;
    });
  }

  void _onRightDragUpdate(DragUpdateDetails details) {
    if (!_rightDragging) return;
    final double next = (_rightDragPx - details.delta.dx).clamp(0.0, 115.0);
    setState(() {
      _rightDragPx = next;
      _rightPointerY = details.globalPosition.dy;
    });

    if (next >= _popThreshold && !_rightVibrated) {
      HapticFeedback.mediumImpact();
      _rightVibrated = true;
    } else if (next < _cancelThreshold && _rightVibrated) {
      HapticFeedback.selectionClick();
      _rightVibrated = false;
    }
  }

  void _onRightDragEnd(DragEndDetails details) {
    if (!_rightDragging) return;
    final double drag = _rightDragPx;
    final bool vibrated = _rightVibrated;
    final double vx = details.velocity.pixelsPerSecond.dx;

    _rightDragging = false;
    _rightVibrated = false;
    _animateRetract(isLeft: false, from: drag);

    final bool shouldPop = drag >= _popThreshold || (vx <= -_flickVelocity && drag >= 18.0);
    if (shouldPop && AppleSwipeBackController.canPopAnyRoute()) {
      if (!vibrated) {
        HapticFeedback.mediumImpact();
      }
      AppleSwipeBackController.popTopAnyRoute();
    }
  }

  void _onRightDragCancel() {
    if (!_rightDragging) return;
    final double drag = _rightDragPx;
    _rightDragging = false;
    _rightVibrated = false;
    _animateRetract(isLeft: false, from: drag);
  }

  @override
  Widget build(BuildContext context) {
    final bool rightEdgeActive = _canPopRoute && _swipeBackEnabled;

    return Stack(
      fit: StackFit.expand,
      children: [
        Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: _onPointerDown,
          onPointerMove: _onPointerMove,
          onPointerUp: _onPointerUpOrCancel,
          onPointerCancel: _onPointerUpOrCancel,
          child: widget.child,
        ),

        // Dynamic right-edge trigger strip:
        // Direct child of Stack, active ONLY when >= 2 real PageRoutes exist (never on Home/Blank/Drawer).
        if (rightEdgeActive)
          Positioned(
            top: 0,
            bottom: 0,
            right: 0,
            width: _edgeTriggerZone,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onHorizontalDragStart: _onRightDragStart,
              onHorizontalDragUpdate: _onRightDragUpdate,
              onHorizontalDragEnd: _onRightDragEnd,
              onHorizontalDragCancel: _onRightDragCancel,
            ),
          ),

        if (_rightDragPx > 1.0)
          Positioned.fill(
            child: IgnorePointer(
              child: _FluidEdgeBackIndicator(
                isLeft: false,
                dragPx: _rightDragPx,
                threshold: _popThreshold,
                centerY: _rightPointerY,
                triggered: _rightVibrated || _rightDragPx >= _popThreshold,
              ),
            ),
          ),

        if (_leftFallbackProgress > 1.0)
          Positioned.fill(
            child: IgnorePointer(
              child: _FluidEdgeBackIndicator(
                isLeft: true,
                dragPx: _leftFallbackProgress,
                threshold: _popThreshold,
                centerY: _leftPointerY,
                triggered: _leftVibrated || _leftFallbackProgress >= _popThreshold,
              ),
            ),
          ),
      ],
    );
  }
}

class _FluidEdgeBackIndicator extends StatelessWidget {
  final bool isLeft;
  final double dragPx;
  final double threshold;
  final double centerY;
  final bool triggered;

  const _FluidEdgeBackIndicator({
    required this.isLeft,
    required this.dragPx,
    required this.threshold,
    required this.centerY,
    required this.triggered,
  });

  @override
  Widget build(BuildContext context) {
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final double ratio = (dragPx / threshold).clamp(0.0, 1.35);
    final double peakWidth = 10.0 + 26.0 * math.min(ratio, 1.15);
    const double curveHeight = 148.0;
    final double clampedY = centerY.clamp(110.0, MediaQuery.sizeOf(context).height - 110.0);

    return CustomPaint(
      painter: _EdgeBezierPainter(
        isLeft: isLeft,
        centerY: clampedY,
        peakWidth: peakWidth,
        curveHeight: curveHeight,
        triggered: triggered,
        dark: dark,
      ),
      child: Stack(
        children: [
          Positioned(
            top: clampedY - 14,
            left: isLeft ? (peakWidth * 0.42 - 12).clamp(2.0, 26.0) : null,
            right: isLeft ? null : (peakWidth * 0.42 - 12).clamp(2.0, 26.0),
            child: AnimatedScale(
              scale: triggered ? 1.15 : (0.72 + 0.28 * math.min(ratio, 1.0)),
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOutBack,
              child: Opacity(
                opacity: (ratio * 1.4).clamp(0.0, 1.0),
                child: SizedBox(
                  width: 24,
                  height: 28,
                  child: Icon(
                    isLeft ? CupertinoIcons.chevron_right : CupertinoIcons.chevron_left,
                    size: 18,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EdgeBezierPainter extends CustomPainter {
  final bool isLeft;
  final double centerY;
  final double peakWidth;
  final double curveHeight;
  final bool triggered;
  final bool dark;

  _EdgeBezierPainter({
    required this.isLeft,
    required this.centerY,
    required this.peakWidth,
    required this.curveHeight,
    required this.triggered,
    required this.dark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final double edgeX = isLeft ? 0.0 : size.width;
    final double dir = isLeft ? 1.0 : -1.0;
    const double halfH = 74.0;
    final double topY = centerY - halfH;
    final double bottomY = centerY + halfH;

    final Path path = Path()
      ..moveTo(edgeX, topY)
      ..cubicTo(
        edgeX,
        topY + halfH * 0.42,
        edgeX + dir * peakWidth,
        centerY - halfH * 0.36,
        edgeX + dir * peakWidth,
        centerY,
      )
      ..cubicTo(
        edgeX + dir * peakWidth,
        centerY + halfH * 0.36,
        edgeX,
        bottomY - halfH * 0.42,
        edgeX,
        bottomY,
      )
      ..close();

    final Color fillColor = triggered
        ? (dark ? const Color(0xFF0A84FF).withValues(alpha: 0.88) : const Color(0xFF007AFF).withValues(alpha: 0.88))
        : (dark ? const Color(0xFF1F2636).withValues(alpha: 0.82) : const Color(0xFF1E293B).withValues(alpha: 0.72));

    final Paint shadowPaint = Paint()
      ..color = Colors.black.withValues(alpha: triggered ? 0.28 : 0.18)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
    canvas.drawPath(path, shadowPaint);

    final Paint fillPaint = Paint()
      ..color = fillColor
      ..style = PaintingStyle.fill;
    canvas.drawPath(path, fillPaint);

    final Paint rimPaint = Paint()
      ..color = Colors.white.withValues(alpha: triggered ? 0.48 : 0.24)
      ..strokeWidth = 0.8
      ..style = PaintingStyle.stroke;
    canvas.drawPath(path, rimPaint);
  }

  @override
  bool shouldRepaint(covariant _EdgeBezierPainter oldDelegate) {
    return oldDelegate.centerY != centerY ||
        oldDelegate.peakWidth != peakWidth ||
        oldDelegate.triggered != triggered ||
        oldDelegate.isLeft != isLeft ||
        oldDelegate.dark != dark;
  }
}

/// Apple Liquid Glass (iOS 26 inspired) visual design system & shared frosted components
/// (AI-assisted UI overhaul for jiangtian616/JHenTai, Apache-2.0).
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Semantic color and optical tokens for both Light (pearlescent frosted glass)
/// and Dark (smoked obsidian liquid glass) modes.
class AppleGlass {
  AppleGlass._();

  static bool isDark(BuildContext context) => Theme.of(context).brightness == Brightness.dark;

  static Color accent(BuildContext context) =>
      isDark(context) ? const Color(0xFF0A84FF) : const Color(0xFF007AFF);

  static Color canvasBase(BuildContext context) =>
      isDark(context) ? const Color(0xFF07090F) : const Color(0xFFEDF1F8);

  static Color surfaceFill(BuildContext context, {double lightAlpha = 0.72, double darkAlpha = 0.66}) =>
      isDark(context)
          ? const Color(0xFF171C28).withValues(alpha: darkAlpha)
          : Colors.white.withValues(alpha: lightAlpha);

  static Color surfaceSecondary(BuildContext context) =>
      isDark(context)
          ? Colors.white.withValues(alpha: 0.08)
          : const Color(0xFF0F172A).withValues(alpha: 0.055);

  static Color borderSpecular(BuildContext context) =>
      isDark(context)
          ? Colors.white.withValues(alpha: 0.14)
          : Colors.white.withValues(alpha: 0.85);

  static Color borderSubtle(BuildContext context) =>
      isDark(context)
          ? Colors.white.withValues(alpha: 0.09)
          : const Color(0xFF0F172A).withValues(alpha: 0.08);

  static Color primaryText(BuildContext context) =>
      isDark(context) ? const Color(0xFFF5F7FA) : const Color(0xFF111827);

  static Color secondaryText(BuildContext context) =>
      isDark(context) ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

  static List<BoxShadow> softShadow(BuildContext context, {bool elevated = false}) {
    final bool dark = isDark(context);
    if (dark) {
      return [
        BoxShadow(
          color: Colors.black.withValues(alpha: elevated ? 0.50 : 0.30),
          blurRadius: elevated ? 32 : 18,
          offset: Offset(0, elevated ? 12 : 6),
        ),
      ];
    }
    return [
      BoxShadow(
        color: const Color(0xFF1E293B).withValues(alpha: elevated ? 0.12 : 0.065),
        blurRadius: elevated ? 28 : 16,
        offset: Offset(0, elevated ? 10 : 4),
      ),
      BoxShadow(
        color: Colors.white.withValues(alpha: 0.65),
        blurRadius: 1,
        offset: const Offset(0, -0.5),
      ),
    ];
  }
}

/// Atmospheric ambient gradient backdrop so translucent frosted surfaces always
/// have subtle depth and light refraction instead of sterile flat white/black.
class AppleGlassBackdrop extends StatelessWidget {
  final Widget child;

  const AppleGlassBackdrop({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final bool dark = AppleGlass.isDark(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [Color(0xFF07090F), Color(0xFF0C101C), Color(0xFF080B13)]
              : const [Color(0xFFE9EFF9), Color(0xFFF3F5FA), Color(0xFFECEFF8)],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            child: Stack(
              fit: StackFit.expand,
              children: [
                Positioned(
                  top: -120,
                  left: -80,
                  child: Container(
                    width: 320,
                    height: 320,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          (dark ? const Color(0xFF2563EB) : const Color(0xFF60A5FA))
                              .withValues(alpha: dark ? 0.16 : 0.22),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  bottom: -140,
                  right: -90,
                  child: Container(
                    width: 340,
                    height: 340,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          (dark ? const Color(0xFF7C3AED) : const Color(0xFFC4B5FD))
                              .withValues(alpha: dark ? 0.14 : 0.22),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          child,
        ],
      ),
    );
  }
}

/// True real-time Gaussian frosted glass surface (`BackdropFilter`) for bars,
/// floating docks, modals, drawers, and hero overlays.
class AppleGlassSurface extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final double blur;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final bool elevated;
  final Color? tintColor;
  final bool showBorder;

  const AppleGlassSurface({
    super.key,
    required this.child,
    this.borderRadius = 22,
    this.blur = 26,
    this.padding,
    this.margin,
    this.elevated = false,
    this.tintColor,
    this.showBorder = true,
  });

  @override
  Widget build(BuildContext context) {
    final bool dark = AppleGlass.isDark(context);
    final BorderRadius radius = BorderRadius.circular(borderRadius);
    final Color topTint = tintColor ??
        (dark ? const Color(0xFF1F2636).withValues(alpha: 0.72) : Colors.white.withValues(alpha: 0.76));
    final Color bottomTint = tintColor?.withValues(alpha: 0.65) ??
        (dark ? const Color(0xFF131824).withValues(alpha: 0.64) : Colors.white.withValues(alpha: 0.54));

    return Container(
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: AppleGlass.softShadow(context, elevated: elevated),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              borderRadius: radius,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [topTint, bottomTint],
              ),
              border: showBorder
                  ? Border.all(
                      color: AppleGlass.borderSpecular(context),
                      width: 0.75,
                    )
                  : null,
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Lightweight translucent glass card designed for 120Hz scrolling inside long
/// grids & lists (avoids stacking dozens of BackdropFilters per frame).
class AppleGlassCard extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Color? tintColor;

  const AppleGlassCard({
    super.key,
    required this.child,
    this.borderRadius = 20,
    this.padding,
    this.margin,
    this.onTap,
    this.onLongPress,
    this.tintColor,
  });

  @override
  Widget build(BuildContext context) {
    final bool dark = AppleGlass.isDark(context);
    final BorderRadius radius = BorderRadius.circular(borderRadius);
    final Widget body = Container(
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: tintColor != null
              ? [tintColor!, tintColor!.withValues(alpha: 0.85)]
              : dark
                  ? [
                      const Color(0xFF1A202E).withValues(alpha: 0.82),
                      const Color(0xFF131722).withValues(alpha: 0.76),
                    ]
                  : [
                      Colors.white.withValues(alpha: 0.86),
                      Colors.white.withValues(alpha: 0.72),
                    ],
        ),
        border: Border.all(
          color: dark ? Colors.white.withValues(alpha: 0.11) : Colors.white.withValues(alpha: 0.92),
          width: 0.75,
        ),
        boxShadow: AppleGlass.softShadow(context),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: padding != null ? Padding(padding: padding!, child: child) : child,
      ),
    );

    if (onTap == null && onLongPress == null) {
      return body;
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLongPress,
      child: body,
    );
  }
}

/// Drop-in `flexibleSpace` for any `AppBar` to render a true iOS translucent
/// frosted bar with a razor-thin bottom hairline.
class AppleGlassBarBackground extends StatelessWidget {
  final double blur;
  final bool showDivider;

  const AppleGlassBarBackground({
    super.key,
    this.blur = 24,
    this.showDivider = true,
  });

  @override
  Widget build(BuildContext context) {
    final bool dark = AppleGlass.isDark(context);
    return SizedBox.expand(
      child: ClipRect(
        clipBehavior: Clip.hardEdge,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            decoration: BoxDecoration(
              color: dark
                  ? const Color(0xFF0D111A).withValues(alpha: 0.78)
                  : const Color(0xFFF6F8FC).withValues(alpha: 0.80),
              border: showDivider
                  ? Border(
                      bottom: BorderSide(
                        color: AppleGlass.borderSubtle(context),
                        width: 0.5,
                      ),
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

/// Circular iOS 26 liquid-glass icon button (34x34) with tactile feedback.
class AppleGlassCircleButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;
  final double size;
  final double iconSize;
  final Color? iconColor;
  final bool darkOverlay;

  const AppleGlassCircleButton({
    super.key,
    required this.icon,
    this.onTap,
    this.tooltip,
    this.size = 36,
    this.iconSize = 18,
    this.iconColor,
    this.darkOverlay = false,
  });

  @override
  Widget build(BuildContext context) {
    final bool dark = darkOverlay || AppleGlass.isDark(context);
    final Widget btn = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap == null
          ? null
          : () {
              HapticFeedback.selectionClick();
              onTap!();
            },
      child: ClipOval(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: darkOverlay
                  ? Colors.black.withValues(alpha: 0.36)
                  : (dark ? Colors.white.withValues(alpha: 0.11) : Colors.white.withValues(alpha: 0.76)),
              border: Border.all(
                color: darkOverlay
                    ? Colors.white.withValues(alpha: 0.22)
                    : (dark ? Colors.white.withValues(alpha: 0.14) : Colors.white.withValues(alpha: 0.9)),
                width: 0.7,
              ),
              boxShadow: darkOverlay
                  ? null
                  : [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: dark ? 0.22 : 0.05),
                        blurRadius: 10,
                        offset: const Offset(0, 3),
                      ),
                    ],
            ),
            child: Icon(
              icon,
              size: iconSize,
              color: iconColor ?? (darkOverlay ? Colors.white : AppleGlass.primaryText(context)),
            ),
          ),
        ),
      ),
    );

    if (tooltip != null && tooltip!.isNotEmpty) {
      return Tooltip(message: tooltip!, child: btn);
    }
    return btn;
  }
}

/// Compact frosted pill badge/chip.
class AppleGlassPill extends StatelessWidget {
  final Widget child;
  final Color? color;
  final Color? borderColor;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;

  const AppleGlassPill({
    super.key,
    required this.child,
    this.color,
    this.borderColor,
    this.padding = const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bool dark = AppleGlass.isDark(context);
    final Widget pill = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? (dark ? Colors.white.withValues(alpha: 0.09) : Colors.white.withValues(alpha: 0.72)),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: borderColor ?? AppleGlass.borderSubtle(context),
          width: 0.7,
        ),
      ),
      child: child,
    );
    if (onTap == null) return pill;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap!();
      },
      child: pill,
    );
  }
}

class AppleDockItem {
  final IconData icon;
  final IconData selectedIcon;
  final String label;

  const AppleDockItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });
}

/// Floating iOS 26 Liquid Glass capsule navigation dock with sliding active pill.
class AppleFloatingGlassTabBar extends StatelessWidget {
  final int selectedIndex;
  final List<AppleDockItem> items;
  final ValueChanged<int> onSelected;

  const AppleFloatingGlassTabBar({
    super.key,
    required this.selectedIndex,
    required this.items,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final bool dark = AppleGlass.isDark(context);
    final double bottomInset = MediaQuery.paddingOf(context).bottom;
    final Color activeColor = AppleGlass.accent(context);
    final Color inactiveColor = dark ? const Color(0xFF9CA3AF) : const Color(0xFF475569);

    return Padding(
      padding: EdgeInsets.fromLTRB(18, 0, 18, bottomInset > 0 ? bottomInset + 6 : 14),
      child: AppleGlassSurface(
        borderRadius: 30,
        blur: 30,
        elevated: true,
        padding: const EdgeInsets.all(5),
        child: SizedBox(
          height: 52,
          child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              final double itemWidth = constraints.maxWidth / items.length;
              return Stack(
                children: [
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeOutCubic,
                    left: itemWidth * selectedIndex,
                    top: 0,
                    bottom: 0,
                    width: itemWidth,
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(25),
                        color: dark
                            ? Colors.white.withValues(alpha: 0.13)
                            : activeColor.withValues(alpha: 0.12),
                        border: Border.all(
                          color: dark
                              ? Colors.white.withValues(alpha: 0.16)
                              : activeColor.withValues(alpha: 0.20),
                          width: 0.7,
                        ),
                      ),
                    ),
                  ),
                  Row(
                    children: List.generate(items.length, (int i) {
                      final AppleDockItem item = items[i];
                      final bool active = i == selectedIndex;
                      return Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            onSelected(i);
                          },
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              AnimatedScale(
                                scale: active ? 1.08 : 1.0,
                                duration: const Duration(milliseconds: 220),
                                curve: Curves.easeOutCubic,
                                child: Icon(
                                  active ? item.selectedIcon : item.icon,
                                  size: 21,
                                  color: active ? activeColor : inactiveColor,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                item.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                                  letterSpacing: -0.1,
                                  color: active ? activeColor : inactiveColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Unified Apple Liquid Glass modal bottom sheet with blur, specular rim & grabber.
Future<T?> showAppleGlassBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.36),
    builder: (BuildContext ctx) {
      final bool dark = AppleGlass.isDark(ctx);
      return ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: dark
                    ? [
                        const Color(0xFF1B2130).withValues(alpha: 0.88),
                        const Color(0xFF111520).withValues(alpha: 0.94),
                      ]
                    : [
                        Colors.white.withValues(alpha: 0.88),
                        const Color(0xFFF4F6FB).withValues(alpha: 0.94),
                      ],
              ),
              border: Border(
                top: BorderSide(color: AppleGlass.borderSpecular(ctx), width: 0.9),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 40,
                  height: 4.5,
                  decoration: BoxDecoration(
                    color: dark ? Colors.white.withValues(alpha: 0.25) : Colors.black.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
                Flexible(child: builder(ctx)),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class AppleGlassSheetAction {
  final IconData icon;
  final String title;
  final String? subtitle;
  final Color? iconColor;
  final bool destructive;
  final VoidCallback onTap;

  const AppleGlassSheetAction({
    required this.icon,
    required this.title,
    this.subtitle,
    this.iconColor,
    this.destructive = false,
    required this.onTap,
  });
}

/// Clean Apple-style frosted action menu sheet (used for top-right `···` menus).
Future<void> showAppleGlassActionSheet({
  required BuildContext context,
  String? title,
  String? subtitle,
  required List<AppleGlassSheetAction> actions,
}) async {
  await showAppleGlassBottomSheet<void>(
    context: context,
    builder: (BuildContext ctx) {
      final bool dark = AppleGlass.isDark(ctx);
      final double bottom = MediaQuery.paddingOf(ctx).bottom;
      return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(18, 12, 18, bottom + 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (title != null) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                    color: AppleGlass.primaryText(ctx),
                  ),
                ),
              ),
              if (subtitle != null && subtitle.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 6, right: 6, top: 2),
                  child: Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: AppleGlass.secondaryText(ctx)),
                  ),
                ),
              const SizedBox(height: 14),
            ],
            Container(
              decoration: BoxDecoration(
                color: dark ? Colors.white.withValues(alpha: 0.06) : Colors.white.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AppleGlass.borderSubtle(ctx), width: 0.6),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: List.generate(actions.length, (int i) {
                  final AppleGlassSheetAction a = actions[i];
                  final Color tint = a.destructive
                      ? CupertinoColors.systemRed
                      : (a.iconColor ?? AppleGlass.accent(ctx));
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (i > 0)
                        Divider(
                          height: 0.5,
                          thickness: 0.5,
                          indent: 52,
                          color: AppleGlass.borderSubtle(ctx),
                        ),
                      InkWell(
                        borderRadius: BorderRadius.vertical(
                          top: i == 0 ? const Radius.circular(18) : Radius.zero,
                          bottom: i == actions.length - 1 ? const Radius.circular(18) : Radius.zero,
                        ),
                        onTap: () {
                          HapticFeedback.selectionClick();
                          Navigator.of(ctx).pop();
                          a.onTap();
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                          child: Row(
                            children: [
                              Container(
                                width: 30,
                                height: 30,
                                decoration: BoxDecoration(
                                  color: tint.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(9),
                                ),
                                child: Icon(a.icon, size: 17, color: tint),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      a.title,
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w500,
                                        color: a.destructive
                                            ? CupertinoColors.systemRed
                                            : AppleGlass.primaryText(ctx),
                                      ),
                                    ),
                                    if (a.subtitle != null && a.subtitle!.isNotEmpty)
                                      Text(
                                        a.subtitle!,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: AppleGlass.secondaryText(ctx),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              Icon(
                                CupertinoIcons.chevron_forward,
                                size: 15,
                                color: AppleGlass.secondaryText(ctx).withValues(alpha: 0.55),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  );
                }),
              ),
            ),
          ],
        ),
      );
    },
  );
}

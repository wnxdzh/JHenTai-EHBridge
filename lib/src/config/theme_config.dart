/// Apple Liquid Glass refined ThemeData (AI-assisted UI overhaul for jiangtian616/JHenTai, Apache-2.0).
import 'package:flutter/material.dart';

class ThemeConfig {
  /// Since Flutter 3.35, Material buttons default to the basic arrow cursor on desktop; restore the hand cursor.
  static const WidgetStatePropertyAll<MouseCursor> clickableMouseCursor = WidgetStatePropertyAll(WidgetStateMouseCursor.clickable);

  static ThemeData theme(Color color, Brightness brightness) {
    final bool isDark = brightness == Brightness.dark;
    final Color effectiveSeed = (color.toARGB32() == 0xFF6750A4 || color.toARGB32() == 0xFFD0BCFF)
        ? (isDark ? const Color(0xFF0A84FF) : const Color(0xFF007AFF))
        : color;

    final ColorScheme baseScheme = ColorScheme.fromSeed(
      seedColor: effectiveSeed,
      brightness: brightness,
    );

    final Color canvasBg = isDark ? const Color(0xFF07090F) : const Color(0xFFEDF1F8);
    final Color elevatedSurface = isDark ? const Color(0xFF151A25) : const Color(0xFFF7F9FD);

    final ColorScheme refinedScheme = baseScheme.copyWith(
      surface: canvasBg,
      surfaceContainerLowest: isDark ? const Color(0xFF0B0E17) : Colors.white.withValues(alpha: 0.90),
      surfaceContainerLow: isDark ? const Color(0xFF121723) : Colors.white.withValues(alpha: 0.80),
      surfaceContainer: elevatedSurface,
      surfaceContainerHigh: isDark ? const Color(0xFF1B2232) : const Color(0xFFE7ECF5),
      surfaceContainerHighest: isDark ? const Color(0xFF232B3E) : const Color(0xFFDDE4F0),
    );

    final ThemeData themeData = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: refinedScheme,
      scaffoldBackgroundColor: canvasBg,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.android: CupertinoPageTransitionsBuilder(),
        },
      ),

      /// default w500 is not supported for chinese characters in some devices
      textTheme: const TextTheme(
        titleLarge: TextStyle(fontWeight: FontWeight.w700, letterSpacing: -0.4),
        titleMedium: TextStyle(fontWeight: FontWeight.w500, letterSpacing: -0.2),
      ),
      appBarTheme: AppBarTheme(
        scrolledUnderElevation: 0,
        elevation: 0,
        centerTitle: true,
        backgroundColor: isDark
            ? const Color(0xFF0D111A).withValues(alpha: 0.78)
            : const Color(0xFFF6F8FC).withValues(alpha: 0.78),
        surfaceTintColor: Colors.transparent,
        titleTextStyle: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.3,
          color: isDark ? const Color(0xFFF5F7FA) : const Color(0xFF111827),
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: isDark
            ? const Color(0xFF171C28).withValues(alpha: 0.80)
            : Colors.white.withValues(alpha: 0.80),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: isDark ? Colors.white.withValues(alpha: 0.10) : Colors.white.withValues(alpha: 0.90),
            width: 0.7,
          ),
        ),
      ),
      dividerTheme: DividerThemeData(
        thickness: 0.5,
        space: 0.5,
        color: isDark ? Colors.white.withValues(alpha: 0.09) : const Color(0xFF0F172A).withValues(alpha: 0.08),
      ),
      navigationBarTheme: const NavigationBarThemeData(
        height: 52,
        surfaceTintColor: Colors.transparent,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
      ),
      popupMenuTheme: PopupMenuThemeData(
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        color: isDark ? const Color(0xFF1A202E) : const Color(0xFFFAFBFD),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: isDark ? Colors.white.withValues(alpha: 0.12) : const Color(0xFF0F172A).withValues(alpha: 0.08),
            width: 0.6,
          ),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: isDark ? const Color(0xFF141925) : const Color(0xFFF8FAFE),
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: isDark ? const Color(0xFF181E2B) : const Color(0xFFFAFBFD),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      textButtonTheme: const TextButtonThemeData(style: ButtonStyle(mouseCursor: clickableMouseCursor)),
      elevatedButtonTheme: const ElevatedButtonThemeData(style: ButtonStyle(mouseCursor: clickableMouseCursor)),
      outlinedButtonTheme: const OutlinedButtonThemeData(style: ButtonStyle(mouseCursor: clickableMouseCursor)),
      iconButtonTheme: const IconButtonThemeData(style: ButtonStyle(mouseCursor: clickableMouseCursor)),
      listTileTheme: const ListTileThemeData(mouseCursor: clickableMouseCursor),
      switchTheme: const SwitchThemeData(mouseCursor: clickableMouseCursor),
      checkboxTheme: const CheckboxThemeData(mouseCursor: clickableMouseCursor),
      radioTheme: const RadioThemeData(mouseCursor: clickableMouseCursor),
      sliderTheme: const SliderThemeData(mouseCursor: clickableMouseCursor),
      tabBarTheme: const TabBarThemeData(mouseCursor: clickableMouseCursor),
    );

    return themeData;
  }
}

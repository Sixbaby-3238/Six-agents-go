import 'package:flutter/material.dart';

/// Semantic design tokens for Six-agents-go (derived from UI/UX Pro Max
/// Minimalism & Swiss Style + Official DSH dark/light contrast standards >= 4.5:1).
@immutable
class SixTokens extends ThemeExtension<SixTokens> {
  const SixTokens({
    required this.canvas,
    required this.sidebar,
    required this.surface,
    required this.surfaceElevated,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.accent,
    required this.accentSoft,
    required this.onAccent,
    required this.cyan,
    required this.success,
    required this.warning,
    required this.danger,
    required this.badgeRed,
    required this.userBubble,
    required this.userBubbleText,
    required this.assistantBubble,
  });

  final Color canvas;
  final Color sidebar;
  final Color surface;
  final Color surfaceElevated;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color accent;
  final Color accentSoft;
  final Color onAccent;
  final Color cyan;
  final Color success;
  final Color warning;
  final Color danger;
  final Color badgeRed;
  final Color userBubble;
  final Color userBubbleText;
  final Color assistantBubble;

  /// Spacing rhythm tokens (4/8dp grid).
  static const double s4 = 4;
  static const double s8 = 8;
  static const double s12 = 12;
  static const double s16 = 16;
  static const double s20 = 20;
  static const double s24 = 24;

  /// Consistent vector icon sizes.
  static const double iconSm = 18;
  static const double iconMd = 20;
  static const double iconLg = 24;

  static const light = SixTokens(
    canvas: Color(0xFFF6F7FB),
    sidebar: Color(0xFFFFFFFF),
    surface: Color(0xFFFFFFFF),
    surfaceElevated: Color(0xFFEEF1F7),
    border: Color(0xFFE2E6F0),
    textPrimary: Color(0xFF0F172A),
    textSecondary: Color(0xFF334155),
    textMuted: Color(0xFF475569),
    accent: Color(0xFF6D28D9),
    accentSoft: Color(0xFFEDE9FE),
    onAccent: Color(0xFFFFFFFF),
    cyan: Color(0xFF0891B2),
    success: Color(0xFF15803D),
    warning: Color(0xFFB45309),
    danger: Color(0xFFDC2626),
    badgeRed: Color(0xFFE11D48),
    userBubble: Color(0xFF6D28D9),
    userBubbleText: Color(0xFFFFFFFF),
    assistantBubble: Color(0xFFFFFFFF),
  );

  static const dark = SixTokens(
    canvas: Color(0xFF0E1117),
    sidebar: Color(0xFF131720),
    surface: Color(0xFF171C26),
    surfaceElevated: Color(0xFF1F2634),
    border: Color(0xFF283142),
    textPrimary: Color(0xFFF1F5F9),
    textSecondary: Color(0xFFCBD5E1),
    textMuted: Color(0xFF94A3B8),
    accent: Color(0xFF8B5CF6),
    accentSoft: Color(0xFF261D45),
    onAccent: Color(0xFFFFFFFF),
    cyan: Color(0xFF22D3EE),
    success: Color(0xFF22C55E),
    warning: Color(0xFFF59E0B),
    danger: Color(0xFFEF4444),
    badgeRed: Color(0xFFF43F5E),
    userBubble: Color(0xFF6D28D9),
    userBubbleText: Color(0xFFFFFFFF),
    assistantBubble: Color(0xFF1A202C),
  );

  static SixTokens of(BuildContext context) {
    final ext = Theme.of(context).extension<SixTokens>();
    if (ext != null) return ext;
    return Theme.of(context).brightness == Brightness.dark ? dark : light;
  }

  @override
  SixTokens copyWith({
    Color? canvas,
    Color? sidebar,
    Color? surface,
    Color? surfaceElevated,
    Color? border,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? accent,
    Color? accentSoft,
    Color? onAccent,
    Color? cyan,
    Color? success,
    Color? warning,
    Color? danger,
    Color? badgeRed,
    Color? userBubble,
    Color? userBubbleText,
    Color? assistantBubble,
  }) => SixTokens(
    canvas: canvas ?? this.canvas,
    sidebar: sidebar ?? this.sidebar,
    surface: surface ?? this.surface,
    surfaceElevated: surfaceElevated ?? this.surfaceElevated,
    border: border ?? this.border,
    textPrimary: textPrimary ?? this.textPrimary,
    textSecondary: textSecondary ?? this.textSecondary,
    textMuted: textMuted ?? this.textMuted,
    accent: accent ?? this.accent,
    accentSoft: accentSoft ?? this.accentSoft,
    onAccent: onAccent ?? this.onAccent,
    cyan: cyan ?? this.cyan,
    success: success ?? this.success,
    warning: warning ?? this.warning,
    danger: danger ?? this.danger,
    badgeRed: badgeRed ?? this.badgeRed,
    userBubble: userBubble ?? this.userBubble,
    userBubbleText: userBubbleText ?? this.userBubbleText,
    assistantBubble: assistantBubble ?? this.assistantBubble,
  );

  @override
  SixTokens lerp(SixTokens? other, double t) {
    if (other == null) return this;
    return SixTokens(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      sidebar: Color.lerp(sidebar, other.sidebar, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      border: Color.lerp(border, other.border, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      cyan: Color.lerp(cyan, other.cyan, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      badgeRed: Color.lerp(badgeRed, other.badgeRed, t)!,
      userBubble: Color.lerp(userBubble, other.userBubble, t)!,
      userBubbleText: Color.lerp(userBubbleText, other.userBubbleText, t)!,
      assistantBubble: Color.lerp(assistantBubble, other.assistantBubble, t)!,
    );
  }
}

ThemeData buildSixTheme(Brightness brightness) {
  final tokens = brightness == Brightness.dark ? SixTokens.dark : SixTokens.light;
  final scheme = ColorScheme.fromSeed(
    seedColor: tokens.accent,
    brightness: brightness,
    surface: tokens.surface,
    primary: tokens.accent,
    onPrimary: tokens.onAccent,
    secondary: tokens.cyan,
    error: tokens.danger,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: tokens.canvas,
    dividerColor: tokens.border,
    extensions: [tokens],
    appBarTheme: AppBarTheme(
      backgroundColor: tokens.sidebar,
      foregroundColor: tokens.textPrimary,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: TextStyle(color: tokens.textPrimary, fontSize: 16, fontWeight: FontWeight.w600),
    ),
    cardTheme: CardThemeData(
      color: tokens.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: tokens.border),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: tokens.surfaceElevated,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: tokens.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: tokens.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: tokens.accent, width: 1.5),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: tokens.sidebar,
      indicatorColor: tokens.accentSoft,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
    ),
  );
}

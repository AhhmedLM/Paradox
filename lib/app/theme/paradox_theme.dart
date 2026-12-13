import 'package:material_ui/material_ui.dart';

/// Dark OLED-optimized design system for Paradox Android Tablet Studio.
///
/// Uses zero letter-spacing on Arabic styles to keep cursive shaping intact,
/// generous touch/stylus target sizes, and high-contrast muted surfaces.
class ParadoxColors {
  const ParadoxColors._();

  static const Color bgDeep = Color(0xFF0A0D13);
  static const Color bgSurface = Color(0xFF121621);
  static const Color bgElevated = Color(0xFF191F2E);
  static const Color bgInteractive = Color(0xFF222A3D);
  static const Color bgHover = Color(0xFF2B354C);

  static const Color borderSubtle = Color(0xFF242D42);
  static const Color borderActive = Color(0xFF3E4E70);

  static const Color accentBlue = Color(0xFF4F8BFF);
  static const Color accentCyan = Color(0xFF22D3EE);
  static const Color accentPurple = Color(0xFFA78BFA);
  static const Color accentEmerald = Color(0xFF10B981);
  static const Color accentAmber = Color(0xFFF59E0B);
  static const Color accentRose = Color(0xFFF43F5E);

  static const Color textPrimary = Color(0xFFF1F5F9);
  static const Color textSecondary = Color(0xFF94A3B8);
  static const Color textMuted = Color(0xFF64748B);
}

class ParadoxTheme {
  const ParadoxTheme._();

  static ThemeData buildDarkTheme() {
    const scheme = ColorScheme.dark(
      primary: ParadoxColors.accentBlue,
      secondary: ParadoxColors.accentCyan,
      tertiary: ParadoxColors.accentPurple,
      surface: ParadoxColors.bgSurface,
      error: ParadoxColors.accentRose,
      onPrimary: Colors.white,
      onSecondary: Color(0xFF06131A),
      onSurface: ParadoxColors.textPrimary,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: ParadoxColors.bgDeep,
      canvasColor: ParadoxColors.bgSurface,
      cardColor: ParadoxColors.bgElevated,
      dividerColor: ParadoxColors.borderSubtle,
      splashColor: ParadoxColors.accentBlue.withValues(alpha: 0.14),
      highlightColor: ParadoxColors.accentBlue.withValues(alpha: 0.08),
      textTheme: const TextTheme(
        titleMedium: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: ParadoxColors.textPrimary,
          letterSpacing: 0,
        ),
        titleSmall: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: ParadoxColors.textPrimary,
          letterSpacing: 0,
        ),
        bodyMedium: TextStyle(
          fontSize: 12.5,
          color: ParadoxColors.textPrimary,
          letterSpacing: 0,
        ),
        bodySmall: TextStyle(
          fontSize: 11.5,
          color: ParadoxColors.textSecondary,
          letterSpacing: 0,
        ),
        labelSmall: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w500,
          color: ParadoxColors.textSecondary,
          letterSpacing: 0,
        ),
      ),
      iconTheme: const IconThemeData(
        color: ParadoxColors.textSecondary,
        size: 18,
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: ParadoxColors.accentBlue,
        inactiveTrackColor: ParadoxColors.bgInteractive,
        thumbColor: ParadoxColors.textPrimary,
        overlayColor: ParadoxColors.accentBlue.withValues(alpha: 0.2),
        trackHeight: 3,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? Colors.white
              : ParadoxColors.textSecondary,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? ParadoxColors.accentBlue
              : ParadoxColors.bgInteractive,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: ParadoxColors.bgDeep,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: ParadoxColors.borderSubtle),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: ParadoxColors.borderSubtle),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: ParadoxColors.accentBlue),
        ),
        hintStyle: const TextStyle(
          fontSize: 12,
          color: ParadoxColors.textMuted,
          letterSpacing: 0,
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: ParadoxColors.bgElevated,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: ParadoxColors.borderActive),
        ),
        textStyle: const TextStyle(
          fontSize: 11.5,
          color: ParadoxColors.textPrimary,
          letterSpacing: 0,
        ),
      ),
    );
  }
}

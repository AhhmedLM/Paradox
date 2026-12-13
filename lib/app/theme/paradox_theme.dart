import 'package:material_ui/material_ui.dart';

/// Monochrome OLED Grayscale design system inspired by Samsung Notes &
/// Samsung Studio on Galaxy Tab.
///
/// Zero neon glow, zero gradients, restrained neutral grays, crisp hairlines,
/// and pure white/silver active highlights for distraction-free 2.5D work.
class ParadoxColors {
  const ParadoxColors._();

  // Pure OLED & Neutral Grayscale surfaces (Samsung One UI Dark)
  static const Color bgBlack = Color(0xFF000000);
  static const Color bgDeep = Color(0xFF0A0A0A);
  static const Color bgSurface = Color(0xFF121212);
  static const Color bgElevated = Color(0xFF1B1B1B);
  static const Color bgInteractive = Color(0xFF252525);
  static const Color bgHover = Color(0xFF303030);

  // Subtle flat hairlines (never neon or glowing)
  static const Color borderSubtle = Color(0xFF242424);
  static const Color borderActive = Color(0xFF3D3D3D);
  static const Color borderStrong = Color(0xFF5A5A5A);

  // Restrained monochrome & muted functional accents (minimal color discipline)
  static const Color accentPrimary = Color(0xFFEAEAEA); // Clean Samsung white-silver
  static const Color accentBlue = Color(0xFFD8D8D8); // Neutral highlight alias
  static const Color accentCyan = Color(0xFFA6B4C4); // Muted cool slate (audio/curves)
  static const Color accentPurple = Color(0xFFB8B8C4); // Muted neutral lavender-gray (AI/stylus)
  static const Color accentEmerald = Color(0xFF8FB8A2); // Muted sage (active status)
  static const Color accentAmber = Color(0xFFD2B882); // Muted warm sand (keyframes/camera)
  static const Color accentRose = Color(0xFFC97B7B); // Muted terracotta (destructive/rec)

  // Typography hierarchy
  static const Color textPrimary = Color(0xFFF2F2F2);
  static const Color textSecondary = Color(0xFF9C9C9C);
  static const Color textMuted = Color(0xFF666666);
}

class ParadoxTheme {
  const ParadoxTheme._();

  static ThemeData buildDarkTheme() {
    const scheme = ColorScheme.dark(
      primary: ParadoxColors.accentPrimary,
      secondary: ParadoxColors.accentCyan,
      tertiary: ParadoxColors.accentPurple,
      surface: ParadoxColors.bgSurface,
      error: ParadoxColors.accentRose,
      onPrimary: ParadoxColors.bgBlack,
      onSecondary: ParadoxColors.bgBlack,
      onSurface: ParadoxColors.textPrimary,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: ParadoxColors.bgBlack,
      canvasColor: ParadoxColors.bgSurface,
      cardColor: ParadoxColors.bgElevated,
      dividerColor: ParadoxColors.borderSubtle,
      splashColor: Colors.white.withValues(alpha: 0.06),
      highlightColor: Colors.white.withValues(alpha: 0.04),
      textTheme: const TextTheme(
        titleLarge: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          color: ParadoxColors.textPrimary,
          letterSpacing: 0,
        ),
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
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: ParadoxColors.accentPrimary,
          foregroundColor: ParadoxColors.bgBlack,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: ParadoxColors.textPrimary,
          side: const BorderSide(color: ParadoxColors.borderActive),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: ParadoxColors.accentPrimary,
        inactiveTrackColor: ParadoxColors.bgInteractive,
        thumbColor: ParadoxColors.textPrimary,
        overlayColor: Colors.white.withValues(alpha: 0.08),
        trackHeight: 2.5,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5.5),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? ParadoxColors.bgBlack
              : ParadoxColors.textSecondary,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? ParadoxColors.accentPrimary
              : ParadoxColors.bgInteractive,
        ),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: ParadoxColors.bgElevated,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: ParadoxColors.borderSubtle),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: ParadoxColors.borderSubtle),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: ParadoxColors.borderStrong),
        ),
        hintStyle: const TextStyle(
          fontSize: 12,
          color: ParadoxColors.textMuted,
          letterSpacing: 0,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: ParadoxColors.bgElevated,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: ParadoxColors.borderSubtle),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: ParadoxColors.bgElevated,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: ParadoxColors.borderSubtle),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: ParadoxColors.bgInteractive,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: ParadoxColors.borderActive),
        ),
        textStyle: const TextStyle(
          fontSize: 11,
          color: ParadoxColors.textPrimary,
          letterSpacing: 0,
        ),
      ),
    );
  }
}

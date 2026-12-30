import 'package:flutter/material.dart';

import '../core/platform.dart';

/// Кольори застосунку. Акцент динамічний (береться з обкладинки).
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.bg,
    required this.sidebar,
    required this.surface,
    required this.surface2,
    required this.hover,
    required this.border,
    required this.text,
    required this.text2,
    required this.text3,
    required this.accent,
    required this.onAccent,
    required this.danger,
  });

  final Color bg, sidebar, surface, surface2, hover, border;
  final Color text, text2, text3;
  final Color accent, onAccent, danger;

  static AppColors dark(Color accent) => AppColors(
    bg: const Color(0xFF0C0C0F),
    sidebar: const Color(0xFF111115),
    surface: const Color(0xFF17171C),
    surface2: const Color(0xFF202027),
    hover: const Color(0x0FFFFFFF),
    border: const Color(0x14FFFFFF),
    text: const Color(0xFFF2F2F5),
    text2: const Color(0xFFA0A0AB),
    text3: const Color(0xFF62626D),
    accent: accent,
    onAccent: _on(accent),
    danger: const Color(0xFFFF5C6C),
  );

  static AppColors light(Color accent) => AppColors(
    bg: const Color(0xFFFAFAFB),
    sidebar: const Color(0xFFF2F2F4),
    surface: const Color(0xFFFFFFFF),
    surface2: const Color(0xFFEDEDF0),
    hover: const Color(0x0A000000),
    border: const Color(0x14000000),
    text: const Color(0xFF15151A),
    text2: const Color(0xFF5E5E68),
    text3: const Color(0xFF9A9AA4),
    accent: _darken(accent),
    onAccent: _on(_darken(accent)),
    danger: const Color(0xFFD9364A),
  );

  static Color _on(Color c) => c.computeLuminance() > 0.45 ? const Color(0xFF111111) : Colors.white;

  static Color _darken(Color c) {
    final h = HSLColor.fromColor(c);
    return h.withLightness((h.lightness * 0.8).clamp(0.3, 0.5)).toColor();
  }

  @override
  AppColors copyWith({Color? accent}) => AppColors(
    bg: bg,
    sidebar: sidebar,
    surface: surface,
    surface2: surface2,
    hover: hover,
    border: border,
    text: text,
    text2: text2,
    text3: text3,
    accent: accent ?? this.accent,
    onAccent: accent == null ? onAccent : _on(accent),
    danger: danger,
  );

  @override
  AppColors lerp(AppColors? other, double t) {
    if (other == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppColors(
      bg: l(bg, other.bg),
      sidebar: l(sidebar, other.sidebar),
      surface: l(surface, other.surface),
      surface2: l(surface2, other.surface2),
      hover: l(hover, other.hover),
      border: l(border, other.border),
      text: l(text, other.text),
      text2: l(text2, other.text2),
      text3: l(text3, other.text3),
      accent: l(accent, other.accent),
      onAccent: l(onAccent, other.onAccent),
      danger: l(danger, other.danger),
    );
  }
}

extension AppColorsX on BuildContext {
  AppColors get c => Theme.of(this).extension<AppColors>()!;
}

const defaultAccent = Color(0xFF9B8AFF);

/// На телефоні спливне повідомлення займає ширину екрана, на комп'ютері — фіксовану.
ThemeData buildTheme(Brightness b, Color accent) {
  final colors = b == Brightness.dark ? AppColors.dark(accent) : AppColors.light(accent);
  final base = ThemeData(
    brightness: b,
    useMaterial3: true,
    fontFamily: 'Segoe UI Variable Text',
    fontFamilyFallback: const ['Segoe UI', 'Segoe UI Emoji'],
    colorScheme: ColorScheme.fromSeed(
      seedColor: colors.accent,
      brightness: b,
      primary: colors.accent,
      onPrimary: colors.onAccent,
      surface: colors.surface,
    ),
    scaffoldBackgroundColor: colors.bg,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    hoverColor: colors.hover,
    visualDensity: VisualDensity.compact,
    extensions: [colors],
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: colors.text, displayColor: colors.text),
    dividerTheme: DividerThemeData(color: colors.border, thickness: 1, space: 1),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 500),
      decoration: BoxDecoration(
        color: colors.surface2,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: colors.border),
      ),
      textStyle: TextStyle(color: colors.text, fontSize: 12),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: colors.surface2,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: colors.border),
      ),
      textStyle: TextStyle(color: colors.text, fontSize: 13),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colors.border),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: colors.surface2,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      hintStyle: TextStyle(color: colors.text3, fontSize: 13),
      labelStyle: TextStyle(color: colors.text2, fontSize: 13),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: colors.accent.withValues(alpha: 0.6)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: colors.surface2,
      contentTextStyle: TextStyle(color: colors.text, fontSize: 13),
      behavior: SnackBarBehavior.floating,
      width: isAndroid ? null : 420,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: colors.border),
      ),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thickness: WidgetStateProperty.all(6),
      radius: const Radius.circular(3),
      thumbColor: WidgetStateProperty.all(colors.text3.withValues(alpha: 0.5)),
    ),
    sliderTheme: SliderThemeData(
      trackHeight: 3,
      activeTrackColor: colors.text,
      inactiveTrackColor: colors.text3.withValues(alpha: 0.35),
      thumbColor: colors.text,
      overlayShape: SliderComponentShape.noOverlay,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
      trackShape: const RectangularSliderTrackShape(),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: colors.accent,
      selectionColor: colors.accent.withValues(alpha: 0.3),
    ),
  );
}

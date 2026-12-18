import 'package:material_ui/material_ui.dart';

/// Palette 60-30-10 : 60 % fond, 30 % nuance du fond, 10 % couleur de marque.
/// La couleur de marque (mandarine) n'est utilisée que pour l'action principale
/// et l'état actif — jamais pour décorer.
class Brand {
  static const accent = Color(0xFFFF7A45);
  static const onAccent = Color(0xFF1A0E08);

  // Sombre
  static const darkBg = Color(0xFF0F1115);
  static const darkSurface = Color(0xFF181B21);
  static const darkSurfaceHigh = Color(0xFF22262E);
  static const darkText = Color(0xFFF2F2F0);
  static const darkMuted = Color(0xFF9AA0AA);

  // Clair
  static const lightBg = Color(0xFFF8F7F4);
  static const lightSurface = Color(0xFFEDECE7);
  static const lightSurfaceHigh = Color(0xFFE2E1DB);
  static const lightText = Color(0xFF15171B);
  static const lightMuted = Color(0xFF5E636C);

  static const success = Color(0xFF3CC48D);
  static const danger = Color(0xFFE5484D);
}

ThemeData buildTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final bg = dark ? Brand.darkBg : Brand.lightBg;
  final surface = dark ? Brand.darkSurface : Brand.lightSurface;
  final high = dark ? Brand.darkSurfaceHigh : Brand.lightSurfaceHigh;
  final text = dark ? Brand.darkText : Brand.lightText;
  final muted = dark ? Brand.darkMuted : Brand.lightMuted;

  final scheme = ColorScheme(
    brightness: b,
    primary: Brand.accent,
    onPrimary: Brand.onAccent,
    secondary: text,
    onSecondary: bg,
    error: Brand.danger,
    onError: Colors.white,
    surface: bg,
    onSurface: text,
    onSurfaceVariant: muted,
    surfaceContainerLowest: bg,
    surfaceContainerLow: surface,
    surfaceContainer: surface,
    surfaceContainerHigh: high,
    surfaceContainerHighest: high,
    outline: muted.withValues(alpha: 0.5),
    outlineVariant: high,
  );

  final radius = BorderRadius.circular(18);
  final base = ThemeData(useMaterial3: true, colorScheme: scheme, brightness: b);
  final textTheme = base.textTheme.apply(bodyColor: text, displayColor: text).copyWith(
        displaySmall: base.textTheme.displaySmall?.copyWith(
            fontWeight: FontWeight.w800, letterSpacing: -1.2, color: text),
        headlineSmall: base.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700, letterSpacing: -0.5, color: text),
        titleLarge: base.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700, letterSpacing: -0.3, color: text),
        titleMedium: base.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600, color: text),
        bodyMedium: base.textTheme.bodyMedium?.copyWith(color: text, height: 1.4),
        bodySmall: base.textTheme.bodySmall?.copyWith(color: muted, height: 1.35),
        labelLarge: base.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
      );

  return base.copyWith(
    scaffoldBackgroundColor: bg,
    textTheme: textTheme,
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: textTheme.titleLarge,
      foregroundColor: text,
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: radius),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Brand.accent,
        foregroundColor: Brand.onAccent,
        disabledBackgroundColor: high,
        disabledForegroundColor: muted,
        minimumSize: const Size.fromHeight(56),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: text,
        minimumSize: const Size.fromHeight(52),
        side: BorderSide(color: high, width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: text),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: Brand.accent, width: 1.6)),
      errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: Brand.danger, width: 1.2)),
      hintStyle: TextStyle(color: muted),
      labelStyle: TextStyle(color: muted),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: Brand.accent.withValues(alpha: 0.18),
      height: 68,
      labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
            fontSize: 12,
            fontWeight: s.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500,
            color: s.contains(WidgetState.selected) ? text : muted,
          )),
      iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(
            color: s.contains(WidgetState.selected) ? Brand.accent : muted,
          )),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? high : surface),
        foregroundColor: WidgetStateProperty.all(text),
        side: WidgetStateProperty.all(BorderSide(color: high)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark ? Brand.lightBg : Brand.darkSurfaceHigh,
      contentTextStyle: TextStyle(color: dark ? Brand.lightText : Brand.darkText),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: Brand.accent,
      linearTrackColor: high,
      circularTrackColor: high,
    ),
    dividerTheme: DividerThemeData(color: high, space: 1, thickness: 1),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? Brand.onAccent : muted),
      trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? Brand.accent : high),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
    }),
  );
}

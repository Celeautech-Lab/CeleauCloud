import 'package:material_ui/material_ui.dart';

import '../constants.dart';

/// Strict monochrome design system built from two colors: [ink] on [paper]
/// (light) or [paper] on [ink] (dark). Surfaces, borders and secondary text are
/// mixes of the two. No accent color: states are carried by shape, weight and
/// icons.
abstract final class AppTheme {
  /// The lightest color of the app, used instead of pure white.
  static const paper = Color(0xFFFAFAFA);

  /// The darkest one, used instead of pure black.
  static const ink = Color(0xFF222222);

  static ThemeData light() => _build(Brightness.light);
  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final fg = dark ? paper : ink;
    final bg = dark ? ink : paper;
    // [amount] of the text color mixed into the background.
    Color mix(double amount) => Color.lerp(bg, fg, amount)!;
    // Text stays above 4.5:1 on every surface up to this one.
    final container = mix(0.10);
    final secondaryText = mix(0.70);

    final scheme = ColorScheme(
      brightness: brightness,
      primary: fg,
      onPrimary: bg,
      primaryContainer: container,
      onPrimaryContainer: fg,
      secondary: fg,
      onSecondary: bg,
      secondaryContainer: container,
      onSecondaryContainer: fg,
      tertiary: fg,
      onTertiary: bg,
      error: fg,
      onError: bg,
      errorContainer: container,
      onErrorContainer: fg,
      surface: bg,
      onSurface: fg,
      onSurfaceVariant: secondaryText,
      surfaceDim: dark ? bg : mix(0.05),
      surfaceBright: dark ? container : bg,
      surfaceContainerLowest: bg,
      surfaceContainerLow: mix(0.02),
      surfaceContainer: mix(0.04),
      surfaceContainerHigh: mix(0.07),
      surfaceContainerHighest: container,
      outline: mix(0.52),
      outlineVariant: mix(0.15),
      inverseSurface: fg,
      onInverseSurface: bg,
      inversePrimary: bg,
      shadow: ink,
      scrim: ink,
      surfaceTint: Colors.transparent,
    );

    final radius = BorderRadius.circular(12);
    final border = BorderSide(color: scheme.outlineVariant);
    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      canvasColor: bg,
      visualDensity: VisualDensity.standard,
    );

    WidgetStateProperty<Color?> selected(Color on, Color off) =>
        WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? on : off,
        );

    return base.copyWith(
      textTheme: base.textTheme.apply(bodyColor: fg, displayColor: fg),
      appBarTheme: AppBarTheme(
        backgroundColor: bg,
        foregroundColor: fg,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: base.textTheme.titleLarge?.copyWith(
          color: fg,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.2,
        ),
        shape: Border(bottom: border),
      ),
      cardTheme: CardThemeData(
        color: bg,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: border,
        ),
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
      listTileTheme: ListTileThemeData(
        iconColor: fg,
        textColor: fg,
        shape: RoundedRectangleBorder(borderRadius: radius),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: bg,
        surfaceTintColor: Colors.transparent,
        indicatorColor: fg,
        elevation: 0,
        height: 68,
        iconTheme: WidgetStateProperty.resolveWith(
          (s) => IconThemeData(
            color: s.contains(WidgetState.selected) ? bg : scheme.onSurfaceVariant,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (s) => TextStyle(
            fontSize: 12,
            fontWeight: s.contains(WidgetState.selected)
                ? FontWeight.w700
                : FontWeight.w500,
            color: s.contains(WidgetState.selected) ? fg : scheme.onSurfaceVariant,
          ),
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: bg,
        indicatorColor: fg,
        selectedIconTheme: IconThemeData(color: bg),
        unselectedIconTheme: IconThemeData(color: scheme.onSurfaceVariant),
        selectedLabelTextStyle: TextStyle(color: fg, fontWeight: FontWeight.w700),
        unselectedLabelTextStyle: TextStyle(color: scheme.onSurfaceVariant),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: false,
        isDense: true,
        border: OutlineInputBorder(borderRadius: radius),
        enabledBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: scheme.outline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: fg, width: 1.6),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: fg, width: 1.6),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: fg, width: 2.2),
        ),
        errorStyle: TextStyle(color: fg, fontWeight: FontWeight.w600),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: fg,
          foregroundColor: bg,
          minimumSize: const Size(64, 44),
          shape: RoundedRectangleBorder(borderRadius: radius),
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: fg,
          minimumSize: const Size(64, 44),
          side: BorderSide(color: scheme.outline),
          shape: RoundedRectangleBorder(borderRadius: radius),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: fg,
          shape: RoundedRectangleBorder(borderRadius: radius),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(foregroundColor: fg),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: fg,
        foregroundColor: bg,
        elevation: 0,
        focusElevation: 0,
        hoverElevation: 0,
        highlightElevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: selected(bg, scheme.outline),
        trackColor: selected(fg, bg),
        trackOutlineColor: selected(fg, scheme.outline),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: selected(fg, Colors.transparent),
        checkColor: WidgetStatePropertyAll(bg),
        side: BorderSide(color: scheme.outline, width: 1.5),
      ),
      radioTheme: RadioThemeData(fillColor: WidgetStatePropertyAll(fg)),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: selected(fg, Colors.transparent),
          foregroundColor: selected(bg, fg),
          side: WidgetStatePropertyAll(BorderSide(color: scheme.outline)),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: bg,
        selectedColor: fg,
        side: BorderSide(color: scheme.outline),
        labelStyle: TextStyle(color: fg),
        secondaryLabelStyle: TextStyle(color: bg),
        checkmarkColor: bg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: fg,
        linearTrackColor: scheme.outlineVariant,
        circularTrackColor: Colors.transparent,
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: fg,
        inactiveTrackColor: scheme.outlineVariant,
        thumbColor: fg,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: fg,
        contentTextStyle: TextStyle(color: bg, fontWeight: FontWeight.w500),
        actionTextColor: bg,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: radius),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: bg,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: border,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: bg,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: bg,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          side: border,
        ),
        showDragHandle: true,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: bg,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: radius, side: border),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(color: fg, borderRadius: BorderRadius.circular(8)),
        textStyle: TextStyle(color: bg, fontSize: 12),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: fg,
        unselectedLabelColor: scheme.onSurfaceVariant,
        indicatorColor: fg,
        dividerColor: scheme.outlineVariant,
        labelStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: fg,
        selectionColor: fg.withValues(alpha: 0.25),
        selectionHandleColor: fg,
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStatePropertyAll(scheme.outline.withValues(alpha: 0.6)),
      ),
    );
  }

  /// Monospace style for terminals, logs and command output.
  static TextStyle mono(BuildContext context, {double size = 13}) => TextStyle(
    fontFamily: monoFontFamily,
    fontFamilyFallback: monoFontFallback,
    fontSize: size,
    height: 1.35,
    color: Theme.of(context).colorScheme.onSurface,
  );
}

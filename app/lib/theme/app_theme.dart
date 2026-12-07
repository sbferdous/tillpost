import 'package:flutter/material.dart';

const _tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);
const _tabularTall = TextStyle(height: 1.25, fontFeatures: [FontFeature.tabularFigures()]);

/// The app's colours, one set per mode: this is the brand config. To re-brand a shop, change these values
/// (and the files in assets/logo/). Neutral zinc greys with a rose accent; red is an accent only.
/// Screens never pick colours themselves: Theme.of(context) or Zinc.* (which follows this).
class Palette {
  final Brightness brightness;
  final Color canvas, card, raised, border, muted, accent, ok, text, onAccent, error, warn, info;

  /// A soft accent fill: selected chips, the total panel.
  final Color soft;
  const Palette._(this.brightness, {required this.canvas, required this.card, required this.raised, required this.border,
      required this.muted, required this.accent, required this.ok, required this.text, required this.onAccent, required this.error, required this.warn, required this.info,
      required this.soft});

  static const dark = Palette._(Brightness.dark,
      canvas: Color(0xFF09090B), card: Color(0xFF141417), raised: Color(0xFF1F1F23), border: Color(0xFF27272A),
      muted: Color(0xFFA1A1AA), // 7.7:1 on canvas
      accent: Color(0xFFE11D48), // rose (white text on it 4.7:1)
      ok: Color(0xFF4FBF8F), text: Color(0xFFFAFAFA),
      onAccent: Colors.white, error: Color(0xFFF26B6B), warn: Color(0xFFE6B05A), info: Color(0xFF86B8DA),
      soft: Color(0xFF3B1219));

  static const light = Palette._(Brightness.light,
      canvas: Color(0xFFFAFAFA),
      card: Color(0xFFFFFFFF), raised: Color(0xFFF4F4F5), border: Color(0xFFE4E4E7),
      muted: Color(0xFF52525B), // 7.4:1 on canvas
      accent: Color(0xFFE11D48),
      ok: Color(0xFF047857), text: Color(0xFF18181B),
      onAccent: Colors.white, error: Color(0xFFB91C1C),
      warn: Color(0xFFB45309), info: Color(0xFF0369A1),
      soft: Color(0xFFFFE4E6));

  bool get isDark => brightness == Brightness.dark;
}

/// The whole app's look for one palette. Screens inherit it, so buttons, inputs, tabs, chips, dialogs and menus
/// match everywhere; avoid hard-coding over it.
ThemeData tillpostTheme([Palette p = Palette.dark]) {
  const r10 = BorderRadius.all(Radius.circular(12)); // one radius scale: 12 controls, 16 cards, 24 sheets
  final side = BorderSide(color: p.border);
  return ThemeData(
    fontFamily: 'Jost', // brand: English + numbers
    fontFamilyFallback: const ['AnekBangla', 'NotoSansBengali', 'sans-serif'], // Bangla and ৳
    brightness: p.brightness,
    useMaterial3: true,
    scaffoldBackgroundColor: p.canvas,
    cardColor: p.raised,
    canvasColor: p.canvas,
    colorScheme: ColorScheme(
      brightness: p.brightness,
      primary: p.accent,
      onPrimary: p.onAccent,
      secondary: p.accent,
      onSecondary: p.onAccent,
      surface: p.card,
      onSurface: p.text,
      onSurfaceVariant: p.muted,
      surfaceContainerHighest: p.raised,
      outline: p.border,
      outlineVariant: p.border,
      error: p.error,
      onError: Colors.white,
    ),
    // ElevatedButton text defaults to primary red; buttons that only set a red background
    // (Reports > Data Health and ~50 others) rendered as blank red rectangles.
    elevatedButtonTheme: ElevatedButtonThemeData(
      // Neutral unless a screen asks for a colour (screens set rose on their primary action).
      style: ElevatedButton.styleFrom(
        foregroundColor: p.text,
        backgroundColor: p.raised,
        side: side,
        elevation: 0,
        shape: const RoundedRectangleBorder(borderRadius: r10),
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: p.accent,
        foregroundColor: p.onAccent,
        shape: const RoundedRectangleBorder(borderRadius: r10),
        minimumSize: const Size(0, 44),
        textStyle: const TextStyle(fontFamily: 'Jost', fontWeight: FontWeight.w600, fontSize: 15, letterSpacing: .2),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: p.text,
        side: side,
        shape: const RoundedRectangleBorder(borderRadius: r10),
        minimumSize: const Size(0, 44),
        textStyle: const TextStyle(fontFamily: 'Jost', fontWeight: FontWeight.w500, fontSize: 15),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: p.accent, shape: const RoundedRectangleBorder(borderRadius: r10)),
    ),
    iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(foregroundColor: p.muted)),
    floatingActionButtonTheme: FloatingActionButtonThemeData(backgroundColor: p.accent, foregroundColor: p.onAccent),
    cardTheme: CardThemeData(
      color: p.card,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: const BorderRadius.all(Radius.circular(16)), side: side),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.card,
      hintStyle: TextStyle(fontFamily: 'Jost', color: p.muted),
      labelStyle: TextStyle(fontFamily: 'Jost', color: p.muted),
      prefixIconColor: p.muted,
      suffixIconColor: p.muted,
      border: OutlineInputBorder(borderRadius: r10, borderSide: side),
      enabledBorder: OutlineInputBorder(borderRadius: r10, borderSide: side),
      focusedBorder: OutlineInputBorder(borderRadius: r10, borderSide: BorderSide(color: p.accent)),
    ),
    tabBarTheme: TabBarThemeData(
      indicatorColor: p.accent,
      labelColor: p.text,
      unselectedLabelColor: p.muted,
      dividerColor: p.border,
      indicatorSize: TabBarIndicatorSize.label,
      labelStyle: const TextStyle(fontFamily: 'Jost', fontWeight: FontWeight.w600),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: p.card,
      selectedColor: p.text, // selected = an ink (or paper) pill: calm, the red stays for actions
      secondarySelectedColor: p.text,
      labelStyle: TextStyle(fontFamily: 'Jost', color: p.text, fontWeight: FontWeight.w500, fontSize: 14),
      secondaryLabelStyle: TextStyle(fontFamily: 'Jost', color: p.canvas, fontWeight: FontWeight.w600, fontSize: 14),
      side: side,
      shape: StadiumBorder(side: side),
      showCheckmark: false,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      iconTheme: IconThemeData(color: p.muted, size: 18),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.raised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: const BorderRadius.all(Radius.circular(24)), side: side),
      titleTextStyle: TextStyle(fontFamily: 'Jost', color: p.text, fontSize: 20, fontWeight: FontWeight.w600),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.card,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: p.border,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: p.raised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: r10, side: side),
    ),
    menuTheme: MenuThemeData(style: MenuStyle(backgroundColor: WidgetStatePropertyAll(p.raised))),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: p.raised,
      contentTextStyle: TextStyle(fontFamily: 'Jost', color: p.text),
      shape: RoundedRectangleBorder(borderRadius: r10, side: side),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(color: p.raised, borderRadius: const BorderRadius.all(Radius.circular(8)), border: Border.fromBorderSide(side)),
      textStyle: TextStyle(fontFamily: 'Jost', color: p.text, fontSize: 12),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: p.canvas,
      foregroundColor: p.text,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(fontFamily: 'Jost', color: p.text, fontSize: 22, fontWeight: FontWeight.w600, letterSpacing: -.2),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: p.card,
      indicatorColor: p.accent.withValues(alpha: 0.18),
      surfaceTintColor: Colors.transparent,
    ),
    drawerTheme: DrawerThemeData(backgroundColor: p.card),
    listTileTheme: ListTileThemeData(iconColor: p.muted, textColor: p.text),
    dividerColor: p.border,
    dividerTheme: DividerThemeData(color: p.border, thickness: 1, space: 1),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.accent : Colors.transparent),
      side: BorderSide(color: p.muted),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.onAccent : p.muted),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.accent : p.raised),
      trackOutlineColor: WidgetStatePropertyAll(p.border),
    ),
    radioTheme: RadioThemeData(fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.accent : p.muted)),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: p.accent, linearTrackColor: p.raised),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        backgroundColor: p.card,
        foregroundColor: p.muted,
        selectedBackgroundColor: p.text,
        selectedForegroundColor: p.canvas,
        side: side,
      ),
    ),
    dataTableTheme: DataTableThemeData(
      headingTextStyle: TextStyle(fontFamily: 'Jost', color: p.muted, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.1),
      dividerThickness: 1,
    ),
    scrollbarTheme: ScrollbarThemeData(thumbColor: WidgetStatePropertyAll(p.muted.withValues(alpha: 0.35)), radius: const Radius.circular(8)),
    // Smooth page changes (the phone's own "remove animations" accessibility switch still turns them off)
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
      TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
    }),
    // Tabular figures everywhere so prices, quantities and totals line up in columns.
    textTheme: const TextTheme(
      displayLarge: _tabular, displayMedium: _tabular, displaySmall: _tabular,
      headlineLarge: _tabular, headlineMedium: _tabular, headlineSmall: _tabular,
      titleLarge: _tabular, titleMedium: _tabularTall, titleSmall: _tabular,
      bodyLarge: _tabularTall, bodyMedium: _tabularTall, bodySmall: _tabular,
      labelLarge: _tabular, labelMedium: _tabular, labelSmall: _tabular,
    ),
  );
}


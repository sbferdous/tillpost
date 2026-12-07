import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';
import '../../utils/bd_amount_format.dart' as bd;

/// Colour names the phone screens use; they follow the active palette (light or dark, see app_theme.dart).
/// [palette] is set by the app root before each build of the tree (main.dart), so a mode change repaints everything.
abstract final class Zinc {
  static Palette palette = Palette.dark;

  static Color get canvas => palette.canvas;
  static Color get card => palette.card;
  static Color get raised => palette.raised;
  static Color get border => palette.border;
  static Color get muted => palette.muted;
  static Color get accent => palette.accent;
  static Color get ok => palette.ok;

  /// Main text/icon colour on canvas and cards (white in dark mode, brand ink in light mode).
  static Color get text => palette.text;

  /// Text/icons on an accent (red) background: always white.
  static Color get onAccent => palette.onAccent;
  static Color get error => palette.error;
  static Color get warn => palette.warn; // amber: owed, low stock, waiting
  static Color get info => palette.info; // blue: bank, notes, links
  static Color get soft => palette.soft; // blush: soft accent fill

  static const tabular = [FontFeature.tabularFigures()];

  /// A card: on paper a soft lift (no outline), on ink a hairline edge (shadows don't read on dark).
  static BoxDecoration cardBox({Color? color, double radius = 16}) => BoxDecoration(
        color: color ?? card,
        borderRadius: BorderRadius.circular(radius),
        border: palette.isDark ? Border.all(color: border) : null,
        boxShadow: palette.isDark ? null : lift,
      );

  /// The one shadow of the light theme: a close contact shadow plus a wide soft one.
  static const lift = [
    BoxShadow(color: Color(0x0F1D1617), blurRadius: 2, offset: Offset(0, 1)),
    BoxShadow(color: Color(0x141D1617), blurRadius: 18, offset: Offset(0, 6)),
  ];

  /// Motion: one curve and three durations for the whole phone app.
  static const ease = Curves.easeOutCubic;
  static const fast = Duration(milliseconds: 120), mid = Duration(milliseconds: 220), slow = Duration(milliseconds: 360);

  static String taka(double v) => bd.taka(v);
}

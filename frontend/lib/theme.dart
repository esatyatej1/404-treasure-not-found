import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Treasure map palette: aged paper, brown ink and red sealing wax.
///
/// This is a LIGHT theme. [parchment] is the main text colour (dark ink) and
/// [night] is the page background (paper); the names are older than the look.
class HuntColors {
  // Paper, from the page up to the lightest card.
  static const night = Color(0xFFE9DCBC);
  static const deep = Color(0xFFE2D2AC);
  static const panel = Color(0xFFF3E8CC);
  static const panelHi = Color(0xFFFAF2DD);
  static const line = Color(0xFFC4AA78);

  /// Red sealing wax: primary buttons, badges, big accents.
  static const seal = Color(0xFF8B2E1A);
  static const sealHi = Color(0xFFA63C24);
  static const sealDark = Color(0xFF6A2011);

  /// Text and icons placed on [seal] or any other solid accent colour.
  static const cream = Color(0xFFF6EAD0);

  /// Bronze ink: highlights, scores, selected things.
  static const gold = Color(0xFF80500C);
  static const goldLight = Color(0xFF5E3A08);
  static const goldDark = Color(0xFF5E3A08);

  /// Success, solved, finished.
  static const forest = Color(0xFF3D6428);

  static const teal = Color(0xFF1D5C60);
  static const cyan = Color(0xFF27507F);
  static const violet = Color(0xFF5E3B78);
  static const magenta = Color(0xFF96294E);
  static const amber = Color(0xFF8F5200);

  /// Main text: dark brown ink.
  static const parchment = Color(0xFF3A2814);
  static const muted = Color(0xFF735329);
  static const danger = Color(0xFFB3261E);

  static const goldGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [sealHi, seal, sealDark],
  );
  static const arcaneGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [teal, cyan],
  );
}

/// Shared surface styles so every screen feels like one product.
class HuntStyle {
  static const double r = 3;

  /// A slip of lighter paper with an ink border. [gold] or [accent] tints it.
  static BoxDecoration card({bool gold = false, Color? accent, double radius = r}) {
    final edge = accent ?? (gold ? HuntColors.gold : null);
    return BoxDecoration(
      borderRadius: BorderRadius.circular(radius > 6 ? r : radius),
      color: edge == null ? HuntColors.panel : Color.lerp(HuntColors.panel, edge, 0.07),
      border: Border.all(color: edge ?? HuntColors.line, width: edge == null ? 1 : 1.4),
      boxShadow: [
        BoxShadow(color: const Color(0xFF3C230A).withValues(alpha: 0.14), blurRadius: 14, offset: const Offset(0, 5)),
      ],
    );
  }

  /// Small ink-stamped status tag.
  static BoxDecoration pill(Color c) => BoxDecoration(
        color: c.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(2),
        border: Border.all(color: c.withValues(alpha: 0.65)),
      );
}

/// One place for the app's type.
///  * display: Cinzel, carved Roman capitals (titles, headings, buttons)
///  * body:    EB Garamond (paragraphs, labels, numbers)
///  * code:    Courier Prime (only where characters must line up or be told
///             apart: ciphers, passwords, team codes)
///
/// Garamond is small for its point size, so [bodyScale] is applied to all text
/// app-wide (see main.dart) and [display] and [code] cancel it.
class HuntFonts {
  static const bodyScale = 1.14;

  static TextStyle display({
    double? fontSize,
    FontWeight? fontWeight,
    Color? color,
    double? letterSpacing,
    double? height,
    List<Shadow>? shadows,
  }) =>
      GoogleFonts.cinzel(
        fontSize: fontSize == null ? null : fontSize * 0.92 / bodyScale,
        fontWeight: fontWeight ?? FontWeight.w700,
        color: color,
        letterSpacing: letterSpacing == null ? 0.4 : letterSpacing.clamp(-0.5, 2.0),
        height: height,
        shadows: shadows,
      );

  static TextStyle body({
    double? fontSize,
    FontWeight? fontWeight,
    FontStyle? fontStyle,
    Color? color,
    double? letterSpacing,
    double? height,
  }) =>
      GoogleFonts.ebGaramond(
        fontSize: fontSize,
        fontWeight: fontWeight ?? FontWeight.w500,
        fontStyle: fontStyle,
        color: color,
        letterSpacing: letterSpacing?.clamp(0, 1.0),
        height: height,
        fontFeatures: const [FontFeature.liningFigures()],
      );

  static TextStyle code({
    double? fontSize,
    FontWeight? fontWeight,
    Color? color,
    double? letterSpacing,
    double? height,
  }) =>
      GoogleFonts.courierPrime(
        fontSize: fontSize == null ? null : fontSize / bodyScale,
        fontWeight: fontWeight ?? FontWeight.w700,
        color: color,
        letterSpacing: letterSpacing,
        height: height,
      );

  static TextTheme bodyTheme(TextTheme base) => GoogleFonts.ebGaramondTextTheme(base);
}

/// I, II, III ... for round numbers.
String roman(int n) {
  const map = [(10, 'X'), (9, 'IX'), (5, 'V'), (4, 'IV'), (1, 'I')];
  final b = StringBuffer();
  for (final (v, s) in map) {
    while (n >= v) {
      b.write(s);
      n -= v;
    }
  }
  return b.toString();
}

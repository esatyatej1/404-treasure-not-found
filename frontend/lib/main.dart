import 'package:flutter/material.dart';

import 'entrance_screen.dart';
import 'keys_phone_screen.dart';
import 'pause_layer.dart';
import 'rival_layer.dart';
import 'sabotage_layer.dart';
import 'termination_layer.dart';
import 'theme.dart';
import 'widgets.dart';
import 'winner_reveal.dart';

void main() => runApp(const CipherHuntApp());

final String? _seatKey = () {
  final k = Uri.base.queryParameters['seat']?.trim().toUpperCase() ?? '';
  return RegExp(r'^[A-Z0-9]{6,12}$').hasMatch(k) ? k : null;
}();

class CipherHuntApp extends StatelessWidget {
  const CipherHuntApp({super.key});

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(2);
    OutlineInputBorder border(Color c, [double w = 1]) =>
        OutlineInputBorder(borderRadius: radius, borderSide: BorderSide(color: c, width: w));

    final base = ThemeData(
      brightness: Brightness.light,
      scaffoldBackgroundColor: HuntColors.night,
      colorScheme: const ColorScheme.light(
        primary: HuntColors.seal,
        onPrimary: HuntColors.cream,
        onSurface: HuntColors.parchment,
        secondary: HuntColors.teal,
        tertiary: HuntColors.violet,
        surface: HuntColors.panel,
        error: HuntColors.danger,
      ),
      useMaterial3: true,
    );
    final text = HuntFonts.bodyTheme(base.textTheme).apply(bodyColor: HuntColors.parchment, displayColor: HuntColors.parchment);

    return MaterialApp(
      navigatorKey: TerminationLayer.navigator,
      title: '4̶0̶4̶ : TREASURE NOT FOUND · EST Treasure Hunt 2026',
      debugShowCheckedModeBanner: false,
      theme: base.copyWith(
        textTheme: text,
        pageTransitionsTheme: const PageTransitionsTheme(builders: {
          TargetPlatform.android: HuntPageTransitions(),
          TargetPlatform.iOS: HuntPageTransitions(),
          TargetPlatform.windows: HuntPageTransitions(),
          TargetPlatform.macOS: HuntPageTransitions(),
          TargetPlatform.linux: HuntPageTransitions(),
          TargetPlatform.fuchsia: HuntPageTransitions(),
        }),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: HuntColors.panelHi,
          labelStyle: const TextStyle(color: HuntColors.muted),
          floatingLabelStyle: const TextStyle(color: HuntColors.gold, fontWeight: FontWeight.w600),
          hintStyle: TextStyle(color: HuntColors.muted.withValues(alpha: 0.7)),
          prefixIconColor: HuntColors.muted,
          border: border(HuntColors.line),
          enabledBorder: border(HuntColors.line),
          focusedBorder: border(HuntColors.gold, 1.6),
          errorBorder: border(HuntColors.danger.withValues(alpha: 0.7)),
          focusedErrorBorder: border(HuntColors.danger, 1.6),
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        ),
        textSelectionTheme: TextSelectionThemeData(
          cursorColor: HuntColors.gold,
          selectionColor: HuntColors.gold.withValues(alpha: 0.3),
          selectionHandleColor: HuntColors.gold,
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: HuntColors.gold,
            side: BorderSide(color: HuntColors.gold.withValues(alpha: 0.55)),
            shape: RoundedRectangleBorder(borderRadius: radius),
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: 18),
            textStyle: HuntFonts.display(fontSize: 14, letterSpacing: 0.6),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            foregroundColor: HuntColors.gold,
            shape: RoundedRectangleBorder(borderRadius: radius),
            textStyle: HuntFonts.display(fontSize: 14, letterSpacing: 0.6),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: HuntColors.seal,
            foregroundColor: HuntColors.cream,
            shape: RoundedRectangleBorder(borderRadius: radius),
            textStyle: HuntFonts.display(fontSize: 14, letterSpacing: 0.6),
          ),
        ),
        snackBarTheme: SnackBarThemeData(
          behavior: SnackBarBehavior.floating,
          backgroundColor: HuntColors.panelHi,
          contentTextStyle: const TextStyle(color: HuntColors.parchment, fontSize: 14),
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: BorderSide(color: HuntColors.gold.withValues(alpha: 0.35)),
          ),
          elevation: 12,
        ),
        dialogTheme: DialogThemeData(
          backgroundColor: HuntColors.panel,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(3),
            side: BorderSide(color: HuntColors.gold.withValues(alpha: 0.35)),
          ),
        ),
        progressIndicatorTheme: const ProgressIndicatorThemeData(
          color: HuntColors.gold,
          linearTrackColor: HuntColors.line,
        ),
        tooltipTheme: TooltipThemeData(
          decoration: BoxDecoration(
            color: HuntColors.panelHi,
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: HuntColors.line),
          ),
          textStyle: const TextStyle(color: HuntColors.parchment, fontSize: 12),
        ),
        scrollbarTheme: ScrollbarThemeData(
          thumbColor: WidgetStatePropertyAll(HuntColors.gold.withValues(alpha: 0.35)),
          radius: const Radius.circular(8),
          thickness: const WidgetStatePropertyAll(6),
        ),
        dividerTheme: DividerThemeData(color: HuntColors.line),
        chipTheme: base.chipTheme.copyWith(
          backgroundColor: HuntColors.panelHi,
          selectedColor: HuntColors.seal,
          checkmarkColor: HuntColors.cream,
          labelStyle: HuntFonts.body(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: WidgetStateColor.resolveWith(
                (st) => st.contains(WidgetState.selected) ? HuntColors.cream : HuntColors.parchment),
          ),
          side: BorderSide(color: HuntColors.line),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
        ),
      ),
      // Round 7 sabotage lands on every screen of a logged-in team. A pause or an
      // announcement from the organisers covers all of that, and a terminated
      // team sees nothing but that it is out.
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(HuntFonts.bodyScale)),
        child: TerminationLayer(
          child: PauseLayer(
            seatPhone: _seatKey != null,
            child: WinnerLayer(child: RivalLayer(child: SabotageLayer(child: child ?? const SizedBox.shrink()))),
          ),
        ),
      ),
      // Round 9 phones open /?seat=CODE from the QR on their team's laptop: no login, just their card.
      home: _seatKey == null ? const EntranceScreen() : KeysPhoneScreen(seatKey: _seatKey!),
    );
  }
}

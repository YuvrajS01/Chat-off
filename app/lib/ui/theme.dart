import 'package:material_ui/material_ui.dart';

/// Ink on paper, and one accent. The accent is only ever a fill behind ink,
/// never text, so it stays readable in both modes and keeps its meaning:
/// something here is waiting for you.
@immutable
class Tone extends ThemeExtension<Tone> {
  const Tone({required this.paper, required this.ink, required this.quiet, required this.line, required this.surface, required this.danger});
  final Color paper, ink, quiet, line, surface, danger;
  static const accent = Color(0xFFFFB800);
  static const onAccent = Color(0xFF171614);

  static const light = Tone(
    paper: Color(0xFFFBFBF9), ink: Color(0xFF171614), quiet: Color(0xFF6B6963), //
    line: Color(0xFFE7E6E1), surface: Color(0xFFF0EFEB), danger: Color(0xFFB3261E),
  );
  static const dark = Tone(
    paper: Color(0xFF121211), ink: Color(0xFFF1F0EC), quiet: Color(0xFF9C9A93), //
    line: Color(0xFF2B2A28), surface: Color(0xFF1F1F1D), danger: Color(0xFFFF9B8F),
  );

  static Tone of(BuildContext c) => Theme.of(c).extension<Tone>()!;

  @override
  Tone copyWith() => this;
  @override
  Tone lerp(Tone? o, double t) => o == null
      ? this
      : Tone(
          paper: Color.lerp(paper, o.paper, t)!, ink: Color.lerp(ink, o.ink, t)!, quiet: Color.lerp(quiet, o.quiet, t)!, //
          line: Color.lerp(line, o.line, t)!, surface: Color.lerp(surface, o.surface, t)!, danger: Color.lerp(danger, o.danger, t)!,
        );
}

ThemeData buildTheme(Brightness b) {
  final t = b == Brightness.light ? Tone.light : Tone.dark;
  final scheme = ColorScheme(
    brightness: b, primary: t.ink, onPrimary: t.paper, secondary: Tone.accent, onSecondary: Tone.onAccent, //
    error: t.danger, onError: t.paper, surface: t.paper, onSurface: t.ink, onSurfaceVariant: t.quiet,
    outline: t.line, outlineVariant: t.line, surfaceContainerHighest: t.surface, surfaceContainerHigh: t.surface,
    surfaceContainer: t.surface, surfaceContainerLow: t.paper, surfaceTint: Colors.transparent,
  );
  TextStyle s(double size, FontWeight w, {double h = 1.4, double ls = 0, Color? c}) =>
      TextStyle(fontFamily: 'Instrument Sans', fontSize: size, fontWeight: w, height: h, letterSpacing: ls, color: c ?? t.ink);
  final text = TextTheme(
    displaySmall: s(34, FontWeight.w600, h: 1.12, ls: -0.9),
    headlineSmall: s(26, FontWeight.w600, h: 1.2, ls: -0.6),
    titleLarge: s(19, FontWeight.w600, h: 1.25, ls: -0.3),
    titleMedium: s(16, FontWeight.w600, h: 1.3, ls: -0.1),
    bodyLarge: s(16, FontWeight.w400),
    bodyMedium: s(15, FontWeight.w400),
    bodySmall: s(13, FontWeight.w400, c: t.quiet),
    labelLarge: s(15, FontWeight.w600, h: 1.2),
    labelMedium: s(13, FontWeight.w500, h: 1.2),
    labelSmall: s(12, FontWeight.w500, h: 1.2, c: t.quiet),
  );
  final round = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));
  return ThemeData(
    useMaterial3: true, brightness: b, colorScheme: scheme, scaffoldBackgroundColor: t.paper, //
    fontFamily: 'Instrument Sans', textTheme: text, extensions: [t], splashFactory: NoSplash.splashFactory,
    highlightColor: t.surface, hoverColor: t.surface.withValues(alpha: .6),
    dividerTheme: DividerThemeData(color: t.line, thickness: 1, space: 1),
    appBarTheme: AppBarTheme(
      backgroundColor: t.paper, foregroundColor: t.ink, elevation: 0, scrolledUnderElevation: 0, centerTitle: false, titleTextStyle: text.titleLarge, //
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: t.ink, foregroundColor: t.paper, disabledBackgroundColor: t.surface, disabledForegroundColor: t.quiet, //
        minimumSize: const Size(64, 52), shape: round, textStyle: text.labelLarge,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(foregroundColor: t.ink, minimumSize: const Size(64, 52), shape: round, side: BorderSide(color: t.line), textStyle: text.labelLarge),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: t.ink, minimumSize: const Size(48, 48), textStyle: text.labelLarge)),
    inputDecorationTheme: InputDecorationTheme(
      filled: true, fillColor: t.surface, contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15), //
      hintStyle: TextStyle(color: t.quiet),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: t.ink, width: 1.5)),
    ),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: t.paper, showDragHandle: true, dragHandleColor: t.line),
    dialogTheme: DialogThemeData(backgroundColor: t.paper, titleTextStyle: text.titleLarge, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
    popupMenuTheme: PopupMenuThemeData(color: t.paper, elevation: 3, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: t.line))),
    snackBarTheme: SnackBarThemeData(backgroundColor: t.ink, contentTextStyle: text.bodyMedium!.copyWith(color: t.paper), behavior: SnackBarBehavior.floating, shape: round),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? t.paper : t.quiet),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? t.ink : t.surface),
      trackOutlineColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? t.ink : t.line),
    ),
    textSelectionTheme: TextSelectionThemeData(cursorColor: t.ink, selectionColor: Tone.accent.withValues(alpha: .4), selectionHandleColor: t.ink),
    listTileTheme: ListTileThemeData(contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2), titleTextStyle: text.bodyLarge, subtitleTextStyle: text.bodySmall, iconColor: t.ink),
  );
}

import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// Neutral greys. The one blue means "new to you" or "where you are": unread
/// messages, read ticks and keyboard focus. Nothing else is coloured.
@immutable
class Tone extends ThemeExtension<Tone> {
  const Tone({
    required this.paper, required this.side, required this.raised, required this.fill, required this.line, //
    required this.ink, required this.quiet, required this.signal, required this.danger, required this.mine, required this.onMine, required this.dark,
  });

  /// The page, the sidebar beside it, things lifted off it, and soft fills.
  final Color paper, side, raised, fill, line, ink, quiet, signal, danger;

  /// Messages we sent.
  final Color mine, onMine;
  final bool dark;
  static const _stop = Color(0xFFD02F41);
  Color get stop => _stop;

  static const light = Tone(
    paper: Color(0xFFFFFFFF), side: Color(0xFFFAFAFB), raised: Color(0xFFFFFFFF), fill: Color(0xFFF0F0F2), line: Color(0xFFE5E5E9), //
    ink: Color(0xFF18191B), quiet: Color(0xFF696B74), signal: Color(0xFF2563EB), danger: Color(0xFFC42B3C), mine: Color(0xFF18191B), onMine: Color(0xFFFFFFFF), dark: false,
  );
  static const night = Tone(
    paper: Color(0xFF111214), side: Color(0xFF0C0D0E), raised: Color(0xFF191A1D), fill: Color(0xFF222327), line: Color(0xFF292A2F), //
    ink: Color(0xFFEDEEF0), quiet: Color(0xFF9294A0), signal: Color(0xFF6E9BFF), danger: Color(0xFFFF7482), mine: Color(0xFF3C4049), onMine: Color(0xFFF4F5F7), dark: true,
  );

  static Tone of(BuildContext c) => Theme.of(c).extension<Tone>()!;

  /// A quiet tint that stays the same for one person or group, so two people
  /// with the same name still look different.
  ({Color back, Color front}) tint(String id) {
    // Sixteen steps around the wheel.
    final h = (id.codeUnits.fold(7, (a, c) => (a * 33 + c) & 0xffffff) % 251 % 16) * 22.5;
    return dark
        ? (back: HSLColor.fromAHSL(1, h, .20, .25).toColor(), front: HSLColor.fromAHSL(1, h, .50, .84).toColor())
        : (back: HSLColor.fromAHSL(1, h, .40, .91).toColor(), front: HSLColor.fromAHSL(1, h, .42, .30).toColor());
  }

  /// Only for things that float over the page.
  List<BoxShadow> get shadow => [
    BoxShadow(color: Color(dark ? 0x99000000 : 0x1F16181D), blurRadius: 32, offset: const Offset(0, 12)),
    BoxShadow(color: Color(dark ? 0x66000000 : 0x0F16181D), blurRadius: 4, offset: const Offset(0, 1)),
  ];

  @override
  Tone copyWith() => this;
  @override
  Tone lerp(Tone? o, double t) {
    if (o == null) return this;
    Color m(Color a, Color b) => Color.lerp(a, b, t)!;
    return Tone(
      paper: m(paper, o.paper), side: m(side, o.side), raised: m(raised, o.raised), fill: m(fill, o.fill), line: m(line, o.line), //
      ink: m(ink, o.ink), quiet: m(quiet, o.quiet), signal: m(signal, o.signal), danger: m(danger, o.danger), mine: m(mine, o.mine), onMine: m(onMine, o.onMine), dark: t < .5 ? dark : o.dark,
    );
  }
}

class _Fade extends PageTransitionsBuilder {
  const _Fade();
  @override
  Duration get transitionDuration => const Duration(milliseconds: 140);
  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext c, Animation<double> a, Animation<double> b, Widget child) => FadeTransition(opacity: a, child: child);
}

ThemeData buildTheme(Brightness b) {
  final t = b == Brightness.light ? Tone.light : Tone.night;
  final scheme = ColorScheme(
    brightness: b, primary: t.ink, onPrimary: t.paper, secondary: t.signal, onSecondary: Colors.white, //
    error: t.danger, onError: t.paper, surface: t.paper, onSurface: t.ink, onSurfaceVariant: t.quiet,
    outline: t.line, outlineVariant: t.line, surfaceContainerHighest: t.fill, surfaceContainerHigh: t.fill,
    surfaceContainer: t.raised, surfaceContainerLow: t.raised, surfaceTint: Colors.transparent,
  );
  TextStyle s(double size, FontWeight w, {double h = 1.45, double ls = 0, Color? c}) =>
      TextStyle(fontFamily: 'Geist', fontSize: size, fontWeight: w, height: h, letterSpacing: ls, color: c ?? t.ink);
  final text = TextTheme(
    displaySmall: s(40, FontWeight.w600, h: 1.08, ls: -1.5),
    headlineSmall: s(24, FontWeight.w600, h: 1.2, ls: -.6),
    titleLarge: s(18, FontWeight.w600, h: 1.3, ls: -.3),
    titleMedium: s(15, FontWeight.w600, h: 1.3, ls: -.15),
    bodyLarge: s(15, FontWeight.w400, ls: -.05),
    bodyMedium: s(14, FontWeight.w400),
    bodySmall: s(13, FontWeight.w400, c: t.quiet),
    labelLarge: s(14, FontWeight.w500, h: 1.2, ls: -.05),
    labelMedium: s(13, FontWeight.w500, h: 1.2),
    labelSmall: s(12, FontWeight.w400, h: 1.2, c: t.quiet),
  );
  RoundedRectangleBorder box(double r, {bool line = false}) => RoundedRectangleBorder(borderRadius: BorderRadius.circular(r), side: line ? BorderSide(color: t.line) : BorderSide.none);
  OutlineInputBorder field(Color c, [double w = 1]) => OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: c, width: w));
  const pad = EdgeInsets.symmetric(horizontal: 16);
  return ThemeData(
    visualDensity: VisualDensity.standard,
    useMaterial3: true, brightness: b, colorScheme: scheme, scaffoldBackgroundColor: t.paper, //
    fontFamily: 'Geist', textTheme: text, extensions: [t], splashFactory: NoSplash.splashFactory,
    highlightColor: t.fill, hoverColor: t.ink.withValues(alpha: .045), focusColor: t.signal.withValues(alpha: .16),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: PredictiveBackPageTransitionsBuilder(), //
      TargetPlatform.linux: _Fade(), TargetPlatform.macOS: _Fade(), TargetPlatform.windows: _Fade(),
    }),
    actionIconTheme: ActionIconThemeData(backButtonIconBuilder: (_) => const Icon(LucideIcons.arrowLeft, size: 19)),
    dividerTheme: DividerThemeData(color: t.line, thickness: 1, space: 1),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 450),
      decoration: BoxDecoration(color: t.ink, borderRadius: BorderRadius.circular(6)), textStyle: text.labelSmall!.copyWith(color: t.paper), //
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: t.paper, foregroundColor: t.ink, elevation: 0, scrolledUnderElevation: 0, centerTitle: false, titleTextStyle: text.titleMedium, toolbarHeight: 56, //
      systemOverlayStyle: (t.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(statusBarColor: Colors.transparent, systemNavigationBarColor: t.paper),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: t.ink, foregroundColor: t.paper, disabledBackgroundColor: t.fill, disabledForegroundColor: t.quiet, //
        minimumSize: const Size(64, 44), padding: pad, shape: box(10), textStyle: text.labelLarge,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(backgroundColor: t.raised, foregroundColor: t.ink, minimumSize: const Size(64, 44), padding: pad, shape: box(10), side: BorderSide(color: t.line), textStyle: text.labelLarge),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: t.ink, minimumSize: const Size(48, 44), shape: box(10), textStyle: text.labelLarge)),
    inputDecorationTheme: InputDecorationTheme(
      filled: true, fillColor: t.raised, contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12), isDense: true, //
      hintStyle: TextStyle(color: t.quiet),
      border: field(t.line), enabledBorder: field(t.line), focusedBorder: field(t.signal, 1.5),
    ),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: t.raised, showDragHandle: true, dragHandleColor: t.line, constraints: const BoxConstraints(maxWidth: 480), shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18)))),
    dialogTheme: DialogThemeData(
      backgroundColor: t.raised, barrierColor: Color(t.dark ? 0x99000000 : 0x5218191B), titleTextStyle: text.titleLarge, contentTextStyle: text.bodyMedium!.copyWith(color: t.quiet), constraints: const BoxConstraints(minWidth: 280, maxWidth: 440), shape: box(16, line: true), //
      actionsPadding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
    ),
    popupMenuTheme: PopupMenuThemeData(color: t.raised, elevation: 8, shape: box(12, line: true), textStyle: text.bodyMedium),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? t.paper : t.quiet),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? t.ink : t.fill),
      trackOutlineColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? t.ink : t.line),
    ),
    checkboxTheme: CheckboxThemeData(shape: box(5), side: BorderSide(color: t.quiet, width: 1.4)),
    textSelectionTheme: TextSelectionThemeData(cursorColor: t.signal, selectionColor: t.signal.withValues(alpha: .28), selectionHandleColor: t.signal),
    listTileTheme: ListTileThemeData(contentPadding: const EdgeInsets.symmetric(horizontal: 16), minVerticalPadding: 11, titleTextStyle: text.bodyLarge!.copyWith(fontWeight: FontWeight.w500), subtitleTextStyle: text.bodySmall, iconColor: t.quiet, horizontalTitleGap: 14),
  );
}

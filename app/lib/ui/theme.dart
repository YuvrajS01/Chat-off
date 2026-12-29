import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

export 'tokens.dart';

/// The colour people pick for their own messages and for buttons. White is
/// readable on every [fill], and each signal on its page, at 4.5:1 or better.
enum Accent {
  blue('Blue', Color(0xFF2563EB), Color(0xFF2563EB), Color(0xFF60A5FA)),
  violet('Violet', Color(0xFF7C3AED), Color(0xFF7C3AED), Color(0xFFA78BFA)),
  rose('Rose', Color(0xFFE11D48), Color(0xFFE11D48), Color(0xFFFB7185)),
  orange('Orange', Color(0xFFC2410C), Color(0xFFC2410C), Color(0xFFFB923C)),
  green('Green', Color(0xFF15803D), Color(0xFF15803D), Color(0xFF4ADE80)),
  teal('Teal', Color(0xFF0F766E), Color(0xFF0F766E), Color(0xFF2DD4BF)),
  neutral('Neutral', Color(0xFF171717), Color(0xFF2563EB), Color(0xFF60A5FA));

  const Accent(this.label, this.fill, this.light, this.night);
  final String label;
  final Color fill, light, night;
}

/// The colours follow shadcn/ui's neutral theme: plain greys, one accent.
@immutable
class Tone extends ThemeExtension<Tone> {
  const Tone({
    required this.paper, required this.side, required this.raised, required this.fill, required this.line, //
    required this.ink, required this.quiet, required this.signal, required this.danger, required this.mine, required this.onMine, required this.main, required this.onMain, required this.dark,
  });

  /// The page, the sidebar beside it, things lifted off it, and soft fills.
  final Color paper, side, raised, fill, line, ink, quiet, signal, danger;

  /// Messages we sent.
  final Color mine, onMine;

  /// The main button on a page.
  final Color main, onMain;
  final bool dark;
  static const _stop = Color(0xFFD02F41);
  Color get stop => _stop;

  static const light = Tone(
    paper: Color(0xFFFFFFFF), side: Color(0xFFFAFAFA), raised: Color(0xFFFFFFFF), fill: Color(0xFFF5F5F5), line: Color(0xFFE5E5E5), //
    ink: Color(0xFF0A0A0A), quiet: Color(0xFF6B6B6B), signal: Color(0xFF2563EB), danger: Color(0xFFC81E1E),
    mine: Color(0xFF171717), onMine: Color(0xFFFAFAFA), main: Color(0xFF171717), onMain: Color(0xFFFAFAFA), dark: false,
  );
  static const night = Tone(
    paper: Color(0xFF0A0A0A), side: Color(0xFF121212), raised: Color(0xFF171717), fill: Color(0xFF262626), line: Color(0xFF2A2A2A), //
    ink: Color(0xFFFAFAFA), quiet: Color(0xFFA1A1A1), signal: Color(0xFF60A5FA), danger: Color(0xFFFF6467),
    mine: Color(0xFF404040), onMine: Color(0xFFFAFAFA), main: Color(0xFFE5E5E5), onMain: Color(0xFF171717), dark: true,
  );

  Tone tinted(Accent a) => a == Accent.neutral
      ? this
      : Tone(
          paper: paper, side: side, raised: raised, fill: fill, line: line, ink: ink, quiet: quiet, signal: dark ? a.night : a.light, danger: danger, //
          mine: a.fill, onMine: Colors.white, main: a.fill, onMain: Colors.white, dark: dark,
        );

  /// For people who need text and lines to stand out more.
  Tone get strong => Tone(
    paper: dark ? Colors.black : paper, side: dark ? Colors.black : side, raised: raised, fill: dark ? const Color(0xFF333333) : const Color(0xFFE8E8E8), line: Color(dark ? 0xFF8C8C8C : 0xFF757575), //
    ink: dark ? Colors.white : Colors.black, quiet: Color(dark ? 0xFFDADADA : 0xFF3D3D3D), signal: signal, danger: danger, mine: mine, onMine: onMine, main: main, onMain: onMain, dark: dark,
  );

  /// For text that stands on a photo: darker small print, and lines as they were.
  Tone get clear => Tone(
    paper: paper, side: side, raised: raised, fill: fill, line: line, ink: strong.ink, quiet: strong.quiet, //
    signal: signal, danger: danger, mine: mine, onMine: onMine, main: main, onMain: onMain, dark: dark,
  );

  static Tone of(BuildContext c) => Theme.of(c).extension<Tone>()!;

  /// A quiet tint that stays the same for one person or group, so two people
  /// with the same name still look different.
  ({Color back, Color front}) tint(String id) {
    return hue(hueOf(id));
  }

  /// The same colours where there is no page to take them from.
  static ({Color back, Color front}) forCalls(String id) => _soft(hueOf(id));

  static double hueOf(String id) => _hues[id.codeUnits.fold(7, (a, c) => (a * 33 + c) & 0xffffff) % 251 % _hues.length];

  /// Far enough apart to tell people by, without the muddy ones in between.
  static const _hues = [212.0, 234.0, 258.0, 284.0, 318.0, 344.0, 8.0, 26.0, 43.0, 140.0, 166.0, 190.0];

  /// Two shades of one colour, for a small picture on a soft patch. Readable at
  /// 4.5:1 or better all the way round.
  ({Color back, Color front}) hue(double h) => dark
      ? (back: HSLColor.fromAHSL(1, h, .36, .28).toColor(), front: HSLColor.fromAHSL(1, h, .75, .86).toColor())
      : _soft(h);
  static ({Color back, Color front}) _soft(double h) => (back: HSLColor.fromAHSL(1, h, .78, .87).toColor(), front: HSLColor.fromAHSL(1, h, .62, .28).toColor());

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
      ink: m(ink, o.ink), quiet: m(quiet, o.quiet), signal: m(signal, o.signal), danger: m(danger, o.danger), mine: m(mine, o.mine), onMine: m(onMine, o.onMine), main: m(main, o.main), onMain: m(onMain, o.onMain), dark: t < .5 ? dark : o.dark,
    );
  }
}

/// Android's own way from page to page, in little more than half the time.
class _Quick extends PredictiveBackPageTransitionsBuilder {
  const _Quick();
  @override
  Duration get transitionDuration => const Duration(milliseconds: 250);
}

class _Fade extends PageTransitionsBuilder {
  const _Fade();
  @override
  Duration get transitionDuration => const Duration(milliseconds: 140);
  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext c, Animation<double> a, Animation<double> b, Widget child) => FadeTransition(opacity: a, child: child);
}

/// A field's outline, with a soft ring around it while it has focus.
class _Ring extends OutlineInputBorder {
  const _Ring({super.borderSide, super.borderRadius, required this.ring});
  final Color ring;

  @override
  void paint(Canvas canvas, Rect rect, {double? gapStart, double gapExtent = 0, double gapPercentage = 0, TextDirection? textDirection}) {
    canvas.drawRRect(
      borderRadius.toRRect(rect).inflate(1.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = ring,
    );
    super.paint(canvas, rect, gapStart: gapStart, gapExtent: gapExtent, gapPercentage: gapPercentage, textDirection: textDirection);
  }

  @override
  _Ring copyWith({BorderSide? borderSide, BorderRadius? borderRadius, double? gapPadding}) => _Ring(borderSide: borderSide ?? this.borderSide, borderRadius: borderRadius ?? this.borderRadius, ring: ring);
  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) => a is OutlineInputBorder && a is! _Ring
      ? _Ring(borderSide: BorderSide.lerp(a.borderSide, borderSide, t), borderRadius: borderRadius, ring: ring.withValues(alpha: ring.a * t))
      : super.lerpFrom(a, t);
}

final _made = <Object, ThemeData>{};

/// Kept once made, so a window being resized does not build the page again.
ThemeData buildTheme(Brightness b, Accent accent, {bool strong = false, bool clear = false, bool dense = false}) => _made[(b, accent, strong, clear, dense)] ??= _theme(b, accent, strong, clear, dense);

ThemeData _theme(Brightness b, Accent accent, bool strong, bool clear, bool dense) {
  final base = (b == Brightness.light ? Tone.light : Tone.night).tinted(accent), t = strong ? base.strong : clear ? base.clear : base;
  final scheme = ColorScheme(
    brightness: b, primary: t.main, onPrimary: t.onMain, secondary: t.signal, onSecondary: Colors.white, //
    error: t.danger, onError: t.paper, surface: t.paper, onSurface: t.ink, onSurfaceVariant: t.quiet,
    outline: t.line, outlineVariant: t.line, surfaceContainerHighest: t.fill, surfaceContainerHigh: t.fill,
    surfaceContainer: t.raised, surfaceContainerLow: t.raised, surfaceTint: Colors.transparent,
  );
  // Apple's text styles, with line heights that keep to the grid of four.
  TextStyle s(double size, double line, FontWeight w, {double ls = 0, Color? c}) =>
      TextStyle(fontFamily: 'Geist', fontSize: size, fontWeight: w, height: line / size, letterSpacing: ls, color: c ?? t.ink);
  final text = TextTheme(
    displayMedium: s(48, 56, FontWeight.w600, ls: -1.8),
    displaySmall: s(34, 40, FontWeight.w600, ls: -1),
    headlineSmall: dense ? s(20, 24, FontWeight.w600, ls: -.4) : s(28, 36, FontWeight.w600, ls: -.7),
    titleLarge: s(20, 24, FontWeight.w600, ls: -.4),
    titleMedium: dense ? s(15, 20, FontWeight.w600, ls: -.15) : s(17, 24, FontWeight.w600, ls: -.25),
    bodyLarge: dense ? s(15, 20, FontWeight.w400) : s(17, 24, FontWeight.w400, ls: -.15),
    bodyMedium: s(15, 20, FontWeight.w400),
    bodySmall: s(13, 20, FontWeight.w400, c: t.quiet),
    labelLarge: s(15, 20, FontWeight.w500),
    labelMedium: s(13, 16, FontWeight.w500),
    // Figures of one width, so times line up and do not jump as they change.
    labelSmall: s(12, 16, FontWeight.w400, c: t.quiet).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
  );
  RoundedRectangleBorder box(double r, {bool line = false}) => RoundedRectangleBorder(borderRadius: BorderRadius.circular(r), side: line ? BorderSide(color: t.line) : BorderSide.none);
  OutlineInputBorder field(Color c) => OutlineInputBorder(borderRadius: BorderRadius.circular(r12), borderSide: BorderSide(color: c));
  const pad = EdgeInsets.symmetric(horizontal: s16);
  final least = dense ? 36.0 : reach;
  return ThemeData(
    visualDensity: VisualDensity.standard,
    useMaterial3: true, brightness: b, colorScheme: scheme, scaffoldBackgroundColor: t.paper, //
    fontFamily: 'Geist', textTheme: text, extensions: [t], splashFactory: NoSplash.splashFactory,
    highlightColor: t.fill, hoverColor: t.ink.withValues(alpha: .045), focusColor: t.signal.withValues(alpha: .16),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: _Quick(), //
      TargetPlatform.linux: _Fade(), TargetPlatform.macOS: _Fade(), TargetPlatform.windows: _Fade(),
    }),
    actionIconTheme: ActionIconThemeData(backButtonIconBuilder: (_) => const Icon(LucideIcons.arrowLeft, size: i20)),
    dividerTheme: DividerThemeData(color: t.line, thickness: 1, space: 1),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 450),
      decoration: BoxDecoration(color: t.ink, borderRadius: BorderRadius.circular(r8)), textStyle: text.labelSmall!.copyWith(color: t.paper), //
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(backgroundColor: t.main, foregroundColor: t.onMain, elevation: 3, focusElevation: 3, hoverElevation: 4, highlightElevation: 1, shape: const CircleBorder()),
    appBarTheme: AppBarTheme(
      backgroundColor: t.paper, foregroundColor: t.ink, elevation: 0, scrolledUnderElevation: 0, centerTitle: false, titleTextStyle: text.titleMedium, toolbarHeight: 60, //
      systemOverlayStyle: (t.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(statusBarColor: Colors.transparent, systemNavigationBarColor: t.paper),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: t.main, foregroundColor: t.onMain, disabledBackgroundColor: t.fill, disabledForegroundColor: t.quiet, //
        minimumSize: Size(s64, least), padding: pad, shape: const StadiumBorder(), textStyle: text.labelLarge,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(backgroundColor: t.raised, foregroundColor: t.ink, minimumSize: Size(s64, least), padding: pad, shape: const StadiumBorder(), side: BorderSide(color: t.line), textStyle: text.labelLarge),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: t.ink, minimumSize: Size(s48, least), shape: const StadiumBorder(), textStyle: text.labelLarge)),
    inputDecorationTheme: InputDecorationTheme(
      filled: true, fillColor: t.raised, contentPadding: EdgeInsets.symmetric(horizontal: s16, vertical: dense ? s8 : s12), isDense: true, //
      hintStyle: text.bodyLarge!.copyWith(color: t.quiet),
      border: field(t.line), enabledBorder: field(t.line), focusedBorder: _Ring(borderRadius: BorderRadius.circular(r12), borderSide: BorderSide(color: t.signal), ring: t.signal.withValues(alpha: .25)),
    ),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: t.raised, showDragHandle: true, dragHandleColor: t.line, constraints: const BoxConstraints(maxWidth: 480), shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(r24)))),
    dialogTheme: DialogThemeData(
      backgroundColor: t.raised, barrierColor: const Color(0x80000000), titleTextStyle: text.titleLarge, contentTextStyle: text.bodyMedium!.copyWith(color: t.quiet), constraints: const BoxConstraints(minWidth: 280, maxWidth: 440), shape: box(r24, line: true), //
      actionsPadding: const EdgeInsets.fromLTRB(s16, s4, s16, s16),
    ),
    popupMenuTheme: PopupMenuThemeData(color: t.raised, elevation: 6, shape: box(r16, line: true), textStyle: text.bodyMedium),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? t.onMain : (t.dark ? t.quiet : Colors.white)),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? t.main : (t.dark ? const Color(0xFF333333) : const Color(0xFF8F8F8F))),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      thumbIcon: const WidgetStatePropertyAll(Icon(null)), // Keeps the knob one size.
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: t.main, inactiveTrackColor: t.line, thumbColor: t.main, overlayColor: t.main.withValues(alpha: .12), trackHeight: s4, //
      activeTickMarkColor: t.onMain.withValues(alpha: .5), inactiveTickMarkColor: t.quiet.withValues(alpha: .6),
    ),
    checkboxTheme: CheckboxThemeData(shape: box(r4), side: BorderSide(color: t.quiet, width: 1.4)),
    datePickerTheme: DatePickerThemeData(
      backgroundColor: t.raised, surfaceTintColor: Colors.transparent, elevation: 0, //
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(r12), side: BorderSide(color: t.line)),
      headerForegroundColor: t.ink, headerHeadlineStyle: text.titleLarge, headerHelpStyle: text.bodySmall,
      weekdayStyle: text.labelSmall, dayStyle: text.bodyMedium, dividerColor: t.line, //
      dayShape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(r8))),
    ),
    textSelectionTheme: TextSelectionThemeData(cursorColor: t.signal, selectionColor: t.signal.withValues(alpha: .28), selectionHandleColor: t.signal),
    listTileTheme: ListTileThemeData(contentPadding: const EdgeInsets.symmetric(horizontal: s16), minVerticalPadding: 11, titleTextStyle: text.bodyLarge!.copyWith(fontWeight: FontWeight.w500), subtitleTextStyle: text.bodySmall, iconColor: t.quiet, horizontalTitleGap: 14),
  );
}

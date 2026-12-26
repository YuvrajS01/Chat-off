import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// White or night green, one evergreen for actions, and coral only where
/// something is waiting for you. All other colour belongs to people: see [Hue].
@immutable
class Tone extends ThemeExtension<Tone> {
  const Tone({
    required this.paper, required this.surface, required this.line, required this.ink, required this.quiet, //
    required this.brand, required this.onBrand, required this.mine, required this.onMine, required this.danger, required this.dark,
  });
  final Color paper, surface, line, ink, quiet, brand, onBrand, mine, onMine, danger;
  final bool dark;
  static const accent = Color(0xFFFF9A76), onAccent = Color(0xFF3A1406);
  static const evergreen = Color(0xFF14503F), mint = Color(0xFFBFEBD8);

  static const light = Tone(
    paper: Color(0xFFFFFFFF), surface: Color(0xFFF0F5F3), line: Color(0xFFDFE8E4), ink: Color(0xFF10231E), quiet: Color(0xFF56695F), //
    brand: evergreen, onBrand: Color(0xFFFFFFFF), mine: evergreen, onMine: Color(0xFFFFFFFF), danger: Color(0xFFB4233A), dark: false,
  );
  static const night = Tone(
    paper: Color(0xFF0F1B18), surface: Color(0xFF1A2A26), line: Color(0xFF293C36), ink: Color(0xFFECF4F1), quiet: Color(0xFF9BB0A8), //
    brand: Color(0xFFA9E5CF), onBrand: Color(0xFF0A2A20), mine: Color(0xFF226A55), onMine: Color(0xFFFFFFFF), danger: Color(0xFFFF9DA6), dark: true,
  );

  static Tone of(BuildContext c) => Theme.of(c).extension<Tone>()!;

  @override
  Tone copyWith() => this;
  @override
  Tone lerp(Tone? o, double t) {
    if (o == null) return this;
    Color m(Color a, Color b) => Color.lerp(a, b, t)!;
    return Tone(
      paper: m(paper, o.paper), surface: m(surface, o.surface), line: m(line, o.line), ink: m(ink, o.ink), quiet: m(quiet, o.quiet), //
      brand: m(brand, o.brand), onBrand: m(onBrand, o.onBrand), mine: m(mine, o.mine), onMine: m(onMine, o.onMine), danger: m(danger, o.danger), dark: t < .5 ? dark : o.dark,
    );
  }
}

/// A person's colour. It comes from their key, so it is the same on every device.
@immutable
class Hue {
  const Hue(this.pale, this.deep, this.mid);
  final Color pale, deep, mid;

  static const _all = [
    Hue(Color(0xFFCFE6FF), Color(0xFF0F4272), Color(0xFF1F4A73)), // sky
    Hue(Color(0xFFFFD9C4), Color(0xFF75310F), Color(0xFF6B3A22)), // apricot
    Hue(Color(0xFFE3D9FF), Color(0xFF47307F), Color(0xFF4B3B80)), // lilac
    Hue(Color(0xFFFFE7A3), Color(0xFF594200), Color(0xFF5C4A12)), // butter
    Hue(Color(0xFFFFD3DF), Color(0xFF7E1D42), Color(0xFF722D4A)), // rose
    Hue(Color(0xFFBDEFF1), Color(0xFF0B4B53), Color(0xFF175A62)), // lagoon
    Hue(Color(0xFFDCEBB4), Color(0xFF394C0E), Color(0xFF45591E)), // moss
  ];

  static int _index(String id) => id.codeUnits.fold(7, (h, c) => (h * 31 + c) & 0xffffff) % _all.length;
  static Hue of(String id) => _all[_index(id)];

  /// Colours for people talking together. Anyone whose own colour is taken gets
  /// the next free one, so up to seven people never look alike.
  static Map<String, Hue> among(Iterable<String> ids) {
    final used = <int>{}, out = <String, Hue>{};
    for (final id in ids.toList()..sort()) {
      var i = _index(id);
      for (var n = 0; n < _all.length && used.contains(i); n++) {
        i = (i + 1) % _all.length;
      }
      used.add(i);
      out[id] = _all[i];
    }
    return out;
  }

  Color fill(Tone t) => t.dark ? mid : pale;
  Color on(Tone t) => t.dark ? pale : deep;
}

enum Corner { topLeft, topRight, bottomLeft, bottomRight }

/// The shape the whole app is made of: a circle with a square corner, like a
/// small speech bubble. One corner is a person, two are a group.
BorderRadius leaf(double size, {Set<Corner> square = const {Corner.bottomLeft}, double tip = 4}) {
  Radius r(Corner c) => Radius.circular(square.contains(c) ? tip : size / 2);
  return BorderRadius.only(topLeft: r(Corner.topLeft), topRight: r(Corner.topRight), bottomLeft: r(Corner.bottomLeft), bottomRight: r(Corner.bottomRight));
}

ThemeData buildTheme(Brightness b) {
  final t = b == Brightness.light ? Tone.light : Tone.night;
  final scheme = ColorScheme(
    brightness: b, primary: t.brand, onPrimary: t.onBrand, secondary: Tone.accent, onSecondary: Tone.onAccent, //
    error: t.danger, onError: t.paper, surface: t.paper, onSurface: t.ink, onSurfaceVariant: t.quiet,
    outline: t.line, outlineVariant: t.line, surfaceContainerHighest: t.surface, surfaceContainerHigh: t.surface,
    surfaceContainer: t.surface, surfaceContainerLow: t.surface, surfaceTint: Colors.transparent,
  );
  TextStyle s(double size, FontWeight w, {double h = 1.4, double ls = 0, Color? c}) =>
      TextStyle(fontFamily: 'Instrument Sans', fontSize: size, fontWeight: w, height: h, letterSpacing: ls, color: c ?? t.ink);
  TextStyle g(double size, FontWeight w, {double h = 1.15, double ls = 0}) => s(size, w, h: h, ls: ls).copyWith(fontFamily: 'Gabarito');
  final text = TextTheme(
    displayMedium: g(46, FontWeight.w600, h: 1.0, ls: -1.2),
    displaySmall: g(34, FontWeight.w600, h: 1.05, ls: -.6),
    headlineSmall: g(27, FontWeight.w600, ls: -.4),
    titleLarge: g(21, FontWeight.w600, h: 1.2, ls: -.2),
    titleMedium: g(17.5, FontWeight.w500, h: 1.2),
    bodyLarge: s(16, FontWeight.w400),
    bodyMedium: s(15, FontWeight.w400),
    bodySmall: s(13, FontWeight.w400, c: t.quiet),
    labelLarge: s(15, FontWeight.w600, h: 1.2),
    labelMedium: s(13, FontWeight.w500, h: 1.2),
    labelSmall: s(12, FontWeight.w500, h: 1.2, c: t.quiet),
  );
  const pill = StadiumBorder();
  return ThemeData(
    visualDensity: VisualDensity.standard,
    useMaterial3: true, brightness: b, colorScheme: scheme, scaffoldBackgroundColor: t.paper, //
    fontFamily: 'Instrument Sans', textTheme: text, extensions: [t], splashFactory: NoSplash.splashFactory,
    highlightColor: t.surface, hoverColor: t.surface.withValues(alpha: .6),
    dividerTheme: DividerThemeData(color: t.line, thickness: 1, space: 1),
    appBarTheme: AppBarTheme(
      backgroundColor: t.paper, foregroundColor: t.ink, elevation: 0, scrolledUnderElevation: 0, centerTitle: false, titleTextStyle: text.titleLarge, //
      systemOverlayStyle: (t.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(statusBarColor: Colors.transparent, systemNavigationBarColor: t.paper),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: t.brand, foregroundColor: t.onBrand, disabledBackgroundColor: t.surface, disabledForegroundColor: t.quiet, //
        minimumSize: const Size(64, 54), padding: const EdgeInsets.symmetric(horizontal: 24), shape: pill, textStyle: text.labelLarge,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(foregroundColor: t.ink, minimumSize: const Size(64, 54), padding: const EdgeInsets.symmetric(horizontal: 24), shape: pill, side: BorderSide(color: t.line, width: 1.5), textStyle: text.labelLarge),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: t.brand, minimumSize: const Size(48, 48), textStyle: text.labelLarge)),
    inputDecorationTheme: InputDecorationTheme(
      filled: true, fillColor: t.surface, contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16), //
      hintStyle: TextStyle(color: t.quiet),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide(color: t.brand, width: 2)),
    ),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: t.paper, showDragHandle: true, dragHandleColor: t.line, shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32)))),
    dialogTheme: DialogThemeData(backgroundColor: t.paper, titleTextStyle: text.titleLarge, contentTextStyle: text.bodyMedium!.copyWith(color: t.quiet), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(32))),
    popupMenuTheme: PopupMenuThemeData(color: t.paper, elevation: 3, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: t.line))),
    snackBarTheme: SnackBarThemeData(backgroundColor: t.ink, contentTextStyle: text.bodyMedium!.copyWith(color: t.paper), behavior: SnackBarBehavior.floating, elevation: 0, width: 360, shape: pill),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? t.onBrand : t.quiet),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? t.brand : t.surface),
      trackOutlineColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? t.brand : t.line),
    ),
    textSelectionTheme: TextSelectionThemeData(cursorColor: t.brand, selectionColor: Tone.accent.withValues(alpha: .4), selectionHandleColor: t.brand),
    listTileTheme: ListTileThemeData(contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2), titleTextStyle: text.bodyLarge, subtitleTextStyle: text.bodySmall, iconColor: t.ink),
  );
}

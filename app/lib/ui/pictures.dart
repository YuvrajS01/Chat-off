import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/models.dart';
import '../core/photo.dart';
import 'play.dart' show Spring;
import 'theme.dart';
import 'widgets.dart';

/// Decrypted photos kept in memory while they are likely to be on screen.
final _cache = <String, Future<Uint8List>>{};
Future<Uint8List> _open(Msg m) async {
  final d = await App.i.engine.fetchFile(m);
  // A tiny file can unpack into a picture that fills the memory of a phone, so
  // one that does not say its size is not opened at all.
  final n = m.isImage ? photoPixels(d) : 1;
  if (n == 0) throw const FormatException('This kind of picture cannot be shown here.');
  if (n > 64000000) throw const FormatException('This picture is too large to show.');
  return d;
}

Future<Uint8List> _load(Msg m) {
  final f = _cache.remove(m.id) ?? _open(m);
  _cache[m.id] = f;
  if (_cache.length > 24) _cache.remove(_cache.keys.first);
  f.catchError((_) {
    _cache.remove(m.id);
    return Uint8List(0);
  });
  return f;
}

enum PhotoShape {
  /// On its own in a chat, in its own proportions.
  alone,

  /// A square in the list of all photos.
  tile,

  /// Whole, on nothing but the page.
  sticker,

  /// As large as the space it is given, inside an album.
  fill,
}

class Photo extends StatefulWidget {
  const Photo(this.m, {super.key, this.shape = PhotoShape.alone});
  final Msg m;
  final PhotoShape shape;
  @override
  State<Photo> createState() => _PhotoState();
}

class _PhotoState extends State<Photo> {
  late Future<Uint8List> _f = _load(widget.m);
  // It may still be on its way from a phone nearby.
  late final _sub = App.i.engine.arrived.where((id) => id == widget.m.id).listen((_) => mounted ? setState(() => _f = _load(widget.m)) : null);

  @override
  void initState() {
    super.initState();
    if (widget.m.body['near'] == 1) _sub;
  }

  @override
  void dispose() {
    if (widget.m.body['near'] == 1) _sub.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.m.body, t = Tone.of(context), alone = widget.shape == PhotoShape.alone, sticker = widget.shape == PhotoShape.sticker;
    final picture = FutureBuilder(
      future: _f,
      builder: (c, s) {
        if (s.hasError) {
          return InkWell(
            onTap: () => setState(() => _f = _load(widget.m)),
            child: ColoredBox(color: t.line, child: Center(child: Padding(padding: const EdgeInsets.all(s12), child: Text(alone ? explain(s.error!) : 'Not available', textAlign: TextAlign.center, style: Theme.of(c).textTheme.bodySmall)))),
          );
        }
        if (!s.hasData) return sticker ? const SizedBox.shrink() : ColoredBox(color: t.line);
        if (sticker) return Image.memory(s.data!, fit: BoxFit.contain, cacheWidth: 500, gaplessPlayback: true, semanticLabel: 'Sticker', errorBuilder: (_, _, _) => const SizedBox.shrink());
        return GestureDetector(
          onTap: () => _show(c, widget.m),
          child: Image.memory(s.data!, fit: BoxFit.cover, width: double.infinity, height: double.infinity, cacheWidth: alone ? 1000 : 500, gaplessPlayback: true, semanticLabel: 'Photo', errorBuilder: (_, _, _) => ColoredBox(color: t.line, child: const Icon(LucideIcons.imageOff))),
        );
      },
    );
    if (widget.shape == PhotoShape.fill || sticker) return picture;
    final w = (b['w'] as int? ?? 4).toDouble(), h = (b['h'] as int? ?? 3).toDouble(), round = BorderRadius.circular(alone ? r20 : r4);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(borderRadius: round),
      foregroundDecoration: BoxDecoration(borderRadius: round, border: Border.all(color: t.ink.withValues(alpha: .1))),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 320, maxWidth: 380),
        child: AspectRatio(aspectRatio: alone ? (w / h).clamp(.5, 2.4) : 1, child: picture),
      ),
    );
  }
}

/// A sticker from someone's keyboard. It wobbles when poked, like our own.
class PictureSticker extends StatefulWidget {
  const PictureSticker(this.m, {super.key, required this.fresh});
  final Msg m;
  final bool fresh;
  @override
  State<PictureSticker> createState() => _PictureStickerState();
}

class _PictureStickerState extends State<PictureSticker> {
  int _n = 0;
  @override
  Widget build(BuildContext context) => GestureDetector(
    excludeFromSemantics: true,
    onTap: () {
      feel();
      setState(() => _n++);
    },
    child: Spring(on: _n, first: widget.fresh, from: .8, child: SizedBox.square(dimension: 144, child: Photo(widget.m, shape: PhotoShape.sticker))),
  );
}

/// Photos sent together, as one block. The oldest comes first.
class Album extends StatelessWidget {
  const Album(this.photos, {super.key, required this.width, required this.onMenu});
  final List<Msg> photos;
  final double width;

  /// The menu of one photo.
  final void Function(Msg) onMenu;

  static const _gap = 3.0;

  /// How many go in each row. After six, the last one says how many more.
  static List<int> _rows(int n) => switch (n) { 1 => const [1], 2 => const [2], 3 => const [1, 2], 4 => const [2, 2], 5 => const [2, 3], _ => const [3, 3] };

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), more = photos.length - 6, round = BorderRadius.circular(r20);
    var next = 0;
    Widget one() {
      final i = next++, m = photos[i];
      return GestureDetector(
        key: ValueKey(m.id), excludeFromSemantics: true, onLongPress: () => onMenu(m), onSecondaryTap: () => onMenu(m), //
        child: Stack(fit: StackFit.expand, children: [
          Photo(m, shape: PhotoShape.fill),
          if (i == 5 && more > 0)
            IgnorePointer(
              child: Container(
                color: const Color(0x8C000000), alignment: Alignment.center, //
                child: Text('+$more', semanticsLabel: '$more more', style: Theme.of(context).textTheme.headlineSmall!.copyWith(color: Colors.white)),
              ),
            ),
        ]),
      );
    }

    return Container(
      width: width, clipBehavior: Clip.antiAlias, //
      decoration: BoxDecoration(borderRadius: round),
      foregroundDecoration: BoxDecoration(borderRadius: round, border: Border.all(color: t.ink.withValues(alpha: .1))),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        for (final (r, n) in _rows(photos.length).indexed) ...[
          if (r > 0) const SizedBox(height: _gap),
          SizedBox(
            height: n == 1 ? width * .62 : (width - _gap * (n - 1)) / n,
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var i = 0; i < n; i++) ...[if (i > 0) const SizedBox(width: _gap), Expanded(child: one())],
            ]),
          ),
        ],
      ]),
    );
  }
}

Future<void> _show(BuildContext c, Msg m) async {
  // Oldest first, as they stand in the chat.
  final all = [for (final p in (await App.i.engine.media(m.chat)).reversed) if (p.isImage && !p.isSticker) p];
  if (!c.mounted) return;
  final at = all.indexWhere((p) => p.id == m.id);
  await go(c, _Viewer(at < 0 ? [m] : all, at < 0 ? 0 : at), full: true);
}

/// One photo at a time, over the whole screen, with the chat's others beside it.
class _Viewer extends StatefulWidget {
  const _Viewer(this.all, this.first);
  final List<Msg> all;
  final int first;
  @override
  State<_Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<_Viewer> {
  late final _pages = PageController(initialPage: widget.first);
  late int _i = widget.first;

  /// While zoomed in, dragging moves the photo instead of going to the next.
  bool _zoomed = false;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _turn(int by) {
    final to = _i + by;
    if (to < 0 || to >= widget.all.length) return;
    MediaQuery.disableAnimationsOf(context) ? _pages.jumpToPage(to) : _pages.animateToPage(to, duration: const Duration(milliseconds: 200), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.all[_i], n = widget.all.length, x = Theme.of(context).textTheme, wide = isWide(context);
    Widget turn(String tip, IconData icon, int by) => Positioned(
      left: by < 0 ? 16 : null, right: by > 0 ? 16 : null, top: 0, bottom: 0, //
      child: Center(child: IconButton(tooltip: tip, onPressed: () => _turn(by), icon: Icon(icon, size: i20, color: Colors.white), style: IconButton.styleFrom(backgroundColor: const Color(0x99262626), fixedSize: const Size.square(reach)))),
    );
    return Theme(
      data: buildTheme(Brightness.dark, App.i.accent.value),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _turn(-1), const SingleActivator(LogicalKeyboardKey.arrowRight): () => _turn(1), //
          const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.maybePop(context),
        },
        child: Focus(autofocus: true, child: Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black, foregroundColor: Colors.white, titleSpacing: 4, //
            title: Live(
              id: m.sender,
              query: () async => m.sender == App.i.engine.uid ? 'You' : ((await App.i.engine.peer(m.sender))?.label ?? ''),
              builder: (_, who) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(who, overflow: TextOverflow.ellipsis, style: x.titleMedium!.copyWith(color: Colors.white)),
                Text('${dayLabel(m.ts)}, ${clock(m.ts)}', style: x.labelSmall!.copyWith(color: Tone.night.quiet)),
              ]),
            ),
            actions: [
              if (n > 1) Padding(padding: const EdgeInsets.only(right: s8), child: Center(child: Text('${_i + 1} of $n', style: x.labelMedium!.copyWith(color: Tone.night.quiet)))),
              Tool('Save to device', LucideIcons.download, () => attempt(context, () async => FilePicker.saveFile(fileName: m.fileName, bytes: await _load(m))), color: Colors.white),
              const SizedBox(width: s8),
            ],
          ),
          body: Column(children: [
            Expanded(
              child: Stack(children: [
                PageView.builder(
                  controller: _pages, itemCount: n, //
                  physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
                  onPageChanged: (i) => setState(() {
                    _i = i;
                    _zoomed = false;
                  }),
                  itemBuilder: (_, i) => _Zoom(widget.all[i], key: ValueKey(widget.all[i].id), onZoom: (z) => z == _zoomed ? null : setState(() => _zoomed = z)),
                ),
                if (wide && _i > 0) turn('Previous', LucideIcons.chevronLeft, -1),
                if (wide && _i < n - 1) turn('Next', LucideIcons.chevronRight, 1),
              ]),
            ),
            if (m.text.isNotEmpty) SafeArea(top: false, child: Padding(padding: const EdgeInsets.all(s16), child: Text(m.text, textAlign: TextAlign.center, maxLines: 6, overflow: TextOverflow.ellipsis, style: x.bodyLarge!.copyWith(color: Colors.white)))),
          ]),
        )),
      ),
    );
  }
}

class _Zoom extends StatefulWidget {
  const _Zoom(this.m, {super.key, required this.onZoom});
  final Msg m;
  final void Function(bool) onZoom;
  @override
  State<_Zoom> createState() => _ZoomState();
}

class _ZoomState extends State<_Zoom> {
  final _at = TransformationController();
  late final _f = _load(widget.m);
  Offset _tap = Offset.zero;
  bool _in = false;

  @override
  void initState() {
    super.initState();
    _at.addListener(() {
      final z = _at.value.getMaxScaleOnAxis() > 1.05;
      if (z == _in) return;
      setState(() => _in = z);
      widget.onZoom(z);
    });
  }

  @override
  void dispose() {
    _at.dispose();
    super.dispose();
  }

  void _zoom() => _at.value = _in
      ? Matrix4.identity()
      : (Matrix4.identity()
          ..translateByDouble(-_tap.dx * 1.5, -_tap.dy * 1.5, 0, 1)
          ..scaleByDouble(2.5, 2.5, 1, 1));

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _f,
    builder: (c, s) {
      if (s.hasError) return Center(child: Padding(padding: const EdgeInsets.all(s32), child: Text(explain(s.error!), textAlign: TextAlign.center, style: Theme.of(c).textTheme.bodyMedium!.copyWith(color: Colors.white))));
      if (!s.hasData) return const Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)));
      return GestureDetector(
        onDoubleTapDown: (d) => _tap = d.localPosition,
        onDoubleTap: _zoom,
        child: InteractiveViewer(transformationController: _at, maxScale: 6, panEnabled: _in, child: SizedBox.expand(child: Image.memory(s.data!, fit: BoxFit.contain, semanticLabel: 'Photo', errorBuilder: (_, _, _) => const Icon(LucideIcons.imageOff, color: Colors.white)))),
      );
    },
  );
}

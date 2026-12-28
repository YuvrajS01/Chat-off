import 'dart:async';
import 'dart:typed_data';

import 'package:just_audio/just_audio.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:record/record.dart';

import '../app.dart';
import '../core/room.dart';
import '../platform/platform.dart';
import 'glass.dart';
import 'onboarding.dart' show QrCard;
import 'theme.dart';
import 'widgets.dart';

/// Plays voices one after another, as they come in.
class _Aloud {
  final _p = AudioPlayer();
  Future<void> _line = Future.value();
  bool _gone = false;

  final _followed = <RoomLine>{};

  void play(RoomLine l) => _line = _line.then((_) async {
    if (_gone) return;
    // Still talking: along with them. Otherwise from the start.
    if (l.talking && _followed.add(l)) return playLive(l.live!);
    if (l.sound == null) return;
    final f = await playable(l.sound!, l.mime);
    try {
      await _p.setAudioSource(AudioSource.uri(f.uri));
      await _p.play();
      await _p.stop();
    } finally {
      await f.done();
    }
  }).catchError((_) {});

  /// So that others are not heard in what we say.
  void hush() {
    unawaited(stopLive());
    unawaited(_p.stop().catchError((_) {}));
  }

  Future<void> close() async {
    _gone = true;
    unawaited(stopLive());
    await _p.dispose();
  }
}

/// A room for whoever is near. It is gone once everyone has left.
class RoomPage extends StatefulWidget {
  const RoomPage(this.room, {super.key});
  final Room room;
  @override
  State<RoomPage> createState() => _RoomPageState();
}

class _RoomPageState extends State<RoomPage> {
  final _text = TextEditingController(), _rec = AudioRecorder(), _aloud = _Aloud();
  late final StreamSubscription _voices;
  bool _loud = true, _held = false;
  DateTime? _since;
  Timer? _tick;
  String _mime = 'audio/mp4';

  /// Whether others hear us while we talk, or once we let go.
  bool _live = false;
  Speaking? _speaking;
  Completer<void>? _lastWord;

  /// Longer than this does not fit through Bluetooth in a sensible time.
  static const _most = 20;

  @override
  void initState() {
    super.initState();
    App.i.engine.db.get('talk_live').then((v) => mounted ? setState(() => _live = v != null) : null).ignore();
    _voices = widget.room.voices.listen((l) => _loud && _since == null ? _aloud.play(l) : null);
  }

  @override
  void dispose() {
    _tick?.cancel();
    _voices.cancel();
    unawaited(_speaking?.end());
    unawaited(_rec.dispose());
    unawaited(_aloud.close());
    _text.dispose();
    super.dispose();
  }

  Future<void> _press() async {
    if (_held) return;
    _held = true;
    feel();
    _aloud.hush();
    await attempt(context, () async {
      if (!await _rec.hasPermission()) throw const FormatException('Allow the microphone to talk here.');
      final aac = await _rec.isEncoderSupported(AudioEncoder.aacLc);
      _mime = aac ? 'audio/mp4' : 'audio/webm';
      if (!_held) return; // Let go while Android was asking.
      final how = RecordConfig(encoder: aac ? AudioEncoder.aacLc : AudioEncoder.opus, bitRate: 16000, sampleRate: 16000, numChannels: 1);
      if (_live && aac) {
        final sound = await _rec.startStream(how), end = _lastWord = Completer<void>();
        if (!mounted || !_held) return _rec.cancel();
        final s = _speaking = widget.room.startSpeaking();
        sound.listen((Uint8List b) => s.add(b), onError: (_) {}, onDone: () => end.isCompleted ? null : end.complete());
      } else {
        await _rec.start(how, path: await recordingPath());
        if (!mounted || !_held) return _rec.cancel();
      }
      setState(() => _since = DateTime.now());
      _tick = Timer.periodic(const Duration(milliseconds: 200), (_) => DateTime.now().difference(_since!).inSeconds >= _most ? _release() : setState(() {}));
    });
  }

  Future<void> _release() async {
    _held = false;
    final from = _since;
    _tick?.cancel();
    if (from == null) return;
    setState(() => _since = null);
    if (_speaking case final s?) {
      _speaking = null;
      await attempt(context, () async {
        await _rec.stop();
        await _lastWord!.future.timeout(const Duration(seconds: 1), onTimeout: () {});
        await (DateTime.now().difference(from).inMilliseconds < 500 ? s.cancel() : s.end());
      });
      return;
    }
    if (DateTime.now().difference(from).inMilliseconds < 500) return _rec.cancel();
    await attempt(context, () async {
      final path = await _rec.stop();
      if (path == null) return;
      if (!await widget.room.speak(await takeRecording(path), _mime)) throw const FormatException('That was too long to send. Try a shorter one.');
    });
  }

  void _say() {
    final s = _text.text;
    if (s.trim().isEmpty) return;
    _text.clear();
    setState(() {});
    unawaited(widget.room.say(s));
  }

  Future<void> _setLive(bool on) async {
    if (_since != null) return;
    setState(() => _live = on);
    await App.i.engine.db.set('talk_live', on ? '1' : null);
  }

  Future<void> _note() async {
    final s = await askText(context, title: 'Put up a notice', note: 'Everyone in this room sees it, also those who come later. It is gone once the room is empty.', hint: 'Water at gate 3', action: 'Next', max: 280, lines: 4);
    if (s == null || s.isEmpty || !mounted) return;
    final h = await pickOne<int>(context, const [
      Pick(LucideIcons.clock1, 'Show it for an hour', 1), Pick(LucideIcons.clock6, 'Show it for 6 hours', 6), Pick(LucideIcons.sun, 'Show it for a day', 24), //
    ]);
    if (h != null && mounted) await attempt(context, () => widget.room.addNote(s, Duration(hours: h)));
  }

  Widget _notes(List<RoomNote> all) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .26),
      child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 6), children: [
        for (final n in all)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Material(
              color: t.raised,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: t.line)),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
                child: Row(children: [
                  const Patch(LucideIcons.pin, 43),
                  const SizedBox(width: 12),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(n.text, style: x.bodyLarge),
                    const SizedBox(height: 2),
                    Text('${n.who == widget.room.me.uid ? 'You' : n.name}, until ${clock(n.until)}', style: x.bodySmall),
                  ])),
                  if (n.who == widget.room.me.uid) Tool('Take this notice off', LucideIcons.x, () => attempt(context, () => widget.room.dropNote(n)), size: 36) else const SizedBox(width: 6),
                ]),
              ),
            ),
          ),
      ]),
    );
  }

  Future<void> _leave() async {
    if (!await confirm(context, title: 'Leave this room?', body: 'What was said here disappears from your phone.', action: 'Leave') || !mounted) return;
    App.i.engine.leaveRoom();
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.room, t = Tone.of(context), x = Theme.of(context).textTheme;
    return Scaffold(
      appBar: panelBar(context, r.invite.name, actions: [
        Tool(_loud ? 'Stop playing voices aloud' : 'Play voices aloud', _loud ? LucideIcons.volume2 : LucideIcons.volumeX, () => setState(() => _loud = !_loud), size: 38, color: t.ink),
        Tool('Put up a notice', LucideIcons.pin, _note, size: 38, color: t.ink),
        Tool('Invite', LucideIcons.userPlus, () => go(context, _Invite(r)), size: 38, color: t.ink),
        Tool('Leave', LucideIcons.logOut, _leave, size: 38, color: t.ink),
      ]),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Live(
              query: () async => (App.i.engine.room == r, [...r.lines], r.others, r.notes),
              builder: (c, d) {
                final (open, lines, others, notes) = d;
                return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                    child: Text(!open ? 'This room has closed.' : others.isEmpty ? 'Nobody else is here yet' : 'With ${others.map((o) => o.name).join(', ')}', textAlign: TextAlign.center, style: x.bodySmall),
                  ),
                  if (notes.isNotEmpty) _notes(notes),
                  Expanded(
                    child: lines.isEmpty
                        ? Center(child: Padding(padding: const EdgeInsets.all(32), child: Text('Write something, or hold the button to talk. Nothing said here is kept.', textAlign: TextAlign.center, style: x.bodyMedium!.copyWith(color: t.quiet))))
                        : ListView.builder(reverse: true, padding: const EdgeInsets.fromLTRB(16, 8, 16, 8), itemCount: lines.length, itemBuilder: (c, i) => _line(lines[lines.length - 1 - i], i + 1 < lines.length ? lines[lines.length - 2 - i] : null)),
                  ),
                  if (open) _composer(t, x),
                ]);
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _line(RoomLine l, RoomLine? before) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, mine = l.who == widget.room.me.uid, first = before?.who != l.who, fg = mine ? t.onMine : t.ink;
    return Padding(
      padding: EdgeInsets.only(top: first ? 12 : 3),
      child: Column(crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start, children: [
        if (first && !mine) Padding(padding: const EdgeInsets.fromLTRB(12, 0, 0, 4), child: Text(l.name, style: x.labelSmall!.copyWith(color: t.hue((l.who.hashCode % 360).toDouble()).front, fontWeight: FontWeight.w600))),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Material(
            color: mine ? t.mine : t.fill,
            borderRadius: BorderRadius.circular(18),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: l.sound == null || l.talking ? null : () => _aloud.play(l),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
                child: l.mime.isEmpty
                    ? Text(l.text, style: x.bodyLarge!.copyWith(color: fg))
                    : l.sound == null || l.talking || mine && _speaking?.line == l
                    ? Row(mainAxisSize: MainAxisSize.min, children: [Icon(LucideIcons.radio, size: 18, color: fg), const SizedBox(width: 9), Text('Talking now', style: x.labelLarge!.copyWith(color: fg))])
                    : Row(mainAxisSize: MainAxisSize.min, children: [Icon(LucideIcons.audioLines, size: 18, color: fg), const SizedBox(width: 9), Text('Play again', style: x.labelLarge!.copyWith(color: fg))]),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _composer(Tone t, TextTheme x) {
    final talking = _since != null, left = talking ? _most - DateTime.now().difference(_since!).inSeconds : _most;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 14),
      child: Column(children: [
        Semantics(
          button: true, label: talking ? (_speaking != null ? 'Stop talking' : 'Stop talking and send') : 'Talk', excludeSemantics: true, onTap: () => talking ? _release() : _press(), //
          child: Listener(
            onPointerDown: (_) => _press(),
            onPointerUp: (_) => _release(),
            onPointerCancel: (_) => _release(),
            child: AnimatedContainer(
              duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 160),
              curve: Curves.easeOutBack,
              width: talking ? 96 : 84, height: talking ? 96 : 84,
              decoration: BoxDecoration(shape: BoxShape.circle, color: talking ? t.stop : t.ink),
              child: Icon(LucideIcons.mic, size: 32, color: talking ? Colors.white : Theme.of(context).colorScheme.surface),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(!talking ? 'Hold to talk' : _speaking != null ? 'You are live, $left s left' : 'Let go to send, $left s left', style: x.bodySmall),
        const SizedBox(height: 10),
        Wrap(spacing: 6, runSpacing: 6, alignment: WrapAlignment.center, children: [
          Pill('Send when I let go', on: !_live, small: true, onTap: () => _setLive(false)),
          Pill('Live while I talk', on: _live, small: true, onTap: () => _setLive(true)),
        ]),
        const SizedBox(height: 12),
        Glass(
          radius: 24,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Row(children: [
              const SizedBox(width: 12),
              Expanded(child: TextField(controller: _text, maxLength: 2000, onChanged: (_) => setState(() {}), onSubmitted: (_) => _say(), textInputAction: TextInputAction.send, decoration: const InputDecoration(hintText: 'Message', counterText: '', filled: false, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none))),
              Tool('Send', LucideIcons.arrowUp, _say, solid: _text.text.trim().isNotEmpty),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _Invite extends StatefulWidget {
  const _Invite(this.room);
  final Room room;
  @override
  State<_Invite> createState() => _InviteState();
}

class _InviteState extends State<_Invite> {
  final _asked = <String>{};
  @override
  Widget build(BuildContext context) => Panel(title: 'Invite to ${widget.room.invite.name}', children: [
    QrCard(widget.room.invite.code),
    Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Text('Let them scan this under “Join a room” on their Nearby page. They do not have to be a contact.', textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: Tone.of(context).quiet)),
    ),
    Live(
      query: () async => (await App.i.engine.peers('contact'), App.i.engine.closeBy),
      builder: (c, d) {
        final (people, near) = d;
        return people.isEmpty
            ? const SizedBox.shrink()
            : Group(title: 'Or ask a contact', children: [
                for (final p in [...people.where((p) => near.contains(p.uid)), ...people.where((p) => !near.contains(p.uid))])
                  ListTile(
                    leading: Avatar(p.label, id: p.uid, size: 34), title: Text(p.label), subtitle: near.contains(p.uid) ? const Text('Near you') : null, //
                    trailing: _asked.contains(p.uid)
                        ? const Text('Asked')
                        : OutlinedButton(onPressed: () => attempt(context, () async {
                            await App.i.engine.inviteToRoom([p.uid]);
                            if (mounted) setState(() => _asked.add(p.uid));
                          }), child: const Text('Ask')),
                  ),
              ]);
      },
    ),
  ]);
}

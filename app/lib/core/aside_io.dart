import 'dart:async';
import 'dart:isolate';

const hasThreads = true;

/// For many small pieces of work, one after the other, on a thread that stays.
Future<R> aside<A, R>(FutureOr<R> Function(A) f, A arg) async {
  final to = await (_to ??= _start()), id = _next++, done = _waiting[id] = Completer<Object?>();
  to.send((id, _bound(f, arg)));
  return await done.future as R;
}

/// For one large piece of work, which must not keep the small ones waiting.
Future<R> apart<A, R>(FutureOr<R> Function(A) f, A arg) => Isolate.run(_bound(f, arg));

/// Made here, so that it takes nothing along but these two.
FutureOr<R> Function() _bound<A, R>(FutureOr<R> Function(A) f, A arg) => () => f(arg);

Future<SendPort>? _to;
int _next = 0;
final _waiting = <int, Completer<Object?>>{};

Future<SendPort> _start() {
  final ready = Completer<SendPort>();
  final from = RawReceivePort((Object? m) {
    switch (m) {
      case final SendPort p:
        ready.complete(p);
      case (final int id, final Object? v, null):
        _waiting.remove(id)!.complete(v);
      case (final int id, _, (final Object e, final String at)):
        _waiting.remove(id)!.completeError(e, StackTrace.fromString(at));
      default: // It ended, which only a lack of memory can do.
        _to = null;
        for (final w in [..._waiting.values]) {
          w.completeError(StateError('background work stopped'));
        }
        _waiting.clear();
    }
  }, 'aside')..keepIsolateAlive = false;
  Isolate.spawn(_work, from.sendPort, debugName: 'aside', onExit: from.sendPort).catchError((Object e, StackTrace st) {
    _to = null;
    ready.completeError(e, st);
    return Isolate.current;
  });
  return ready.future;
}

void _work(SendPort out) {
  final jobs = RawReceivePort((Object? m) async {
    final (id, f) = m! as (int, FutureOr<Object?> Function());
    try {
      out.send((id, await f(), null));
    } catch (e, st) {
      try {
        out.send((id, null, (e, '$st')));
      } catch (_) {
        out.send((id, null, ('$e', '$st')));
      }
    }
  });
  out.send(jobs.sendPort);
}

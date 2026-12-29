import 'dart:async';

const hasThreads = false;

Future<R> aside<A, R>(FutureOr<R> Function(A) f, A arg) async => f(arg);
Future<R> apart<A, R>(FutureOr<R> Function(A) f, A arg) async => f(arg);

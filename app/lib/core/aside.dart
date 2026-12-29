/// Work that takes long enough to hold up drawing goes to a thread of its own,
/// where there are any. Browsers have none for this and do it in place.
///
/// The functions given have to stand on their own: static, with everything they
/// need in the one argument. Nothing leaves the memory of the app this way.
library;

export 'aside_web.dart' if (dart.library.io) 'aside_io.dart';

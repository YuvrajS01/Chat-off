import 'dart:convert';

import 'package:drift/drift.dart';

/// Local storage. Plain SQL over drift's executor: the schema is small and this
/// keeps code generation out of the build.
class Db extends GeneratedDatabase {
  Db(super.e);

  @override
  Iterable<TableInfo<Table, dynamic>> get allTables => const [];

  @override
  int get schemaVersion => 12;

  /// Keeps counting unread messages quick however long the history gets.
  static const _unread = 'CREATE INDEX msgs_unread ON msgs(chat, sender) WHERE status=0';

  static const _seenAt = 'CREATE INDEX seen_ts ON seen(ts)';

  /// Finding files that still have to be uploaded, without reading every message.
  static const _up = "CREATE INDEX msgs_up ON msgs(ts) WHERE kind='file' AND json_extract(body,'\$.up')=1";

  /// Profile and group photos, by person or group. Empty once taken away.
  static const _photos = 'CREATE TABLE photos(id TEXT PRIMARY KEY, data BLOB NOT NULL, ts INTEGER NOT NULL) WITHOUT ROWID';

  static const _calls = "CREATE INDEX msgs_call ON msgs(ts) WHERE kind='call'";

  /// Time capsules, few among many, to notice when one can be opened.
  static const _capsules = "CREATE INDEX msgs_capsule ON msgs(ts) WHERE kind='text' AND json_extract(body,'\$.opens') IS NOT NULL";

  static const _stars = 'CREATE INDEX msgs_star ON msgs(ts) WHERE star=1';

  /// Who chose what in a poll, as numbers with commas between them.
  static const _votes = 'CREATE TABLE votes(msg TEXT NOT NULL, uid TEXT NOT NULL, picks TEXT NOT NULL, PRIMARY KEY(msg,uid)) WITHOUT ROWID';

  /// Plans and lists, to find those that are still to come or not done.
  static const _todo = "CREATE INDEX msgs_todo ON msgs(ts) WHERE kind IN ('plan','list')";

  /// What became of each thing on a shared list. state: 0 open, 1 done, 2 taken
  /// off. The highest rev holds. text is empty for what the list began with.
  static const _items = 'CREATE TABLE items(msg TEXT NOT NULL, item TEXT NOT NULL, uid TEXT NOT NULL, rev INTEGER NOT NULL, state INTEGER NOT NULL, at INTEGER NOT NULL, text TEXT NOT NULL, PRIMARY KEY(msg,item)) WITHOUT ROWID';

  /// Messages we want to be reminded of.
  static const _reminders = "CREATE INDEX msgs_remind ON msgs(ts) WHERE json_extract(body,'\$.remind') IS NOT NULL";

  /// Notes that call. Looked for each time something changes.
  static const _rings = "CREATE INDEX msgs_ring ON msgs(json_extract(body,'\$.ring')) WHERE json_extract(body,'\$.ring') IS NOT NULL";

  /// What people said to a question that is answered before it is read. hash is
  /// known first, text only once we have answered too.
  static const _answers = 'CREATE TABLE answers(msg TEXT NOT NULL, uid TEXT NOT NULL, hash TEXT NOT NULL, salt TEXT, text TEXT, PRIMARY KEY(msg,uid)) WITHOUT ROWID';

  /// Sealed messages offered to phones nearby, kept so that the same one can be
  /// offered again. at: when that was last, 0 while the internet gets a chance.
  static const _air = """CREATE TABLE air(i TEXT NOT NULL, device TEXT NOT NULL, uid TEXT NOT NULL, msg TEXT, pid TEXT,
       body TEXT NOT NULL, hands INTEGER NOT NULL DEFAULT 0, at INTEGER NOT NULL DEFAULT 0, ts INTEGER NOT NULL, PRIMARY KEY(i,device)) WITHOUT ROWID""";

  /// Sealed messages of others that this phone carries, see mesh.dart. up: 1
  /// while the relay should still get it.
  static const _carried = 'CREATE TABLE carried(id TEXT PRIMARY KEY, packet BLOB NOT NULL, nb TEXT NOT NULL, up INTEGER NOT NULL) WITHOUT ROWID';

  static const _schema = [
    'CREATE TABLE kv(k TEXT PRIMARY KEY, v TEXT NOT NULL) WITHOUT ROWID',
    // state: contact, out (we asked), in (they asked), known (group only), blocked
    '''CREATE TABLE peers(uid TEXT PRIMARY KEY, name TEXT NOT NULL DEFAULT '', state TEXT NOT NULL,
       list TEXT NOT NULL DEFAULT '', ver INTEGER NOT NULL DEFAULT 0, verified INTEGER NOT NULL DEFAULT 0,
       nick TEXT NOT NULL DEFAULT '', about TEXT NOT NULL DEFAULT '', about_until INTEGER NOT NULL DEFAULT 0, about_at INTEGER NOT NULL DEFAULT 0) WITHOUT ROWID''',
    'CREATE TABLE sessions(device TEXT NOT NULL, sid TEXT NOT NULL, pickle TEXT NOT NULL, used INTEGER NOT NULL, PRIMARY KEY(device,sid)) WITHOUT ROWID',
    // muted: 1 for good, or the time it ends. later: marked as unread by hand.
    '''CREATE TABLE chats(id TEXT PRIMARY KEY, kind TEXT NOT NULL, state TEXT NOT NULL DEFAULT '{}',
       timer INTEGER NOT NULL DEFAULT 0, last INTEGER NOT NULL DEFAULT 0, muted INTEGER NOT NULL DEFAULT 0,
       pinned INTEGER NOT NULL DEFAULT 0, archived INTEGER NOT NULL DEFAULT 0, top TEXT, later INTEGER NOT NULL DEFAULT 0) WITHOUT ROWID''',
    // via: 1 when it came or arrived through phones nearby. passed: how many took it.
    // status: 0 queued, 1 sent, 2 delivered, 3 read (outgoing); 0 unread, 3 read (incoming)
    '''CREATE TABLE msgs(id TEXT PRIMARY KEY, chat TEXT NOT NULL, sender TEXT NOT NULL, ts INTEGER NOT NULL,
       kind TEXT NOT NULL, body TEXT NOT NULL, reply TEXT, status INTEGER NOT NULL DEFAULT 0,
       ttl INTEGER NOT NULL DEFAULT 0, expires INTEGER, edited INTEGER NOT NULL DEFAULT 0, star INTEGER NOT NULL DEFAULT 0,
       via INTEGER NOT NULL DEFAULT 0, passed INTEGER NOT NULL DEFAULT 0)''',
    'CREATE INDEX msgs_chat ON msgs(chat, ts)',
    _unread,
    _up,
    _stars,
    _calls,
    _capsules,
    _reminders,
    _rings,
    _photos,
    _votes,
    _answers,
    _items,
    _todo,
    _air,
    _carried,
    'CREATE INDEX msgs_expires ON msgs(expires) WHERE expires IS NOT NULL',
    'CREATE TABLE receipts(msg TEXT NOT NULL, uid TEXT NOT NULL, state INTEGER NOT NULL, PRIMARY KEY(msg,uid)) WITHOUT ROWID',
    'CREATE TABLE reacts(msg TEXT NOT NULL, uid TEXT NOT NULL, emoji TEXT NOT NULL, PRIMARY KEY(msg,uid)) WITHOUT ROWID',
    // Work waiting to be encrypted and sent. device is empty for "all devices of uid".
    '''CREATE TABLE jobs(id INTEGER PRIMARY KEY AUTOINCREMENT, uid TEXT NOT NULL, device TEXT NOT NULL DEFAULT '',
       m TEXT NOT NULL, msg TEXT, wake TEXT NOT NULL DEFAULT '', expires INTEGER, meshed INTEGER NOT NULL DEFAULT 0)''',
    'CREATE INDEX jobs_msg ON jobs(msg)',
    'CREATE TABLE seen(id TEXT PRIMARY KEY, ts INTEGER NOT NULL) WITHOUT ROWID',
    _seenAt,
    'CREATE TABLE stash(id INTEGER PRIMARY KEY, body TEXT NOT NULL, ts INTEGER NOT NULL)',
    'CREATE TABLE files(id TEXT PRIMARY KEY, data BLOB NOT NULL) WITHOUT ROWID',
  ];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      for (final s in _schema) {
        await customStatement(s);
      }
    },
    onUpgrade: (_, from, _) async {
      if (from < 2) await customStatement("ALTER TABLE peers ADD COLUMN nick TEXT NOT NULL DEFAULT ''");
      if (from < 3) {
        await customStatement(_unread);
        await customStatement(_seenAt);
        // Repair what a hostile message could have left behind before it was checked.
        await customStatement("UPDATE msgs SET ttl=0, expires=NULL WHERE typeof(expires)='real' OR ttl<0 OR ttl>31536000");
        await customStatement("UPDATE msgs SET body='{}' WHERE NOT json_valid(body)");
      }
      if (from < 4) {
        await customStatement('ALTER TABLE chats ADD COLUMN pinned INTEGER NOT NULL DEFAULT 0');
        await customStatement('ALTER TABLE chats ADD COLUMN archived INTEGER NOT NULL DEFAULT 0');
        await customStatement(_up);
        await customStatement(_photos);
      }
      if (from < 5) {
        // The message kept at the top of a chat.
        await customStatement('ALTER TABLE chats ADD COLUMN top TEXT');
        await customStatement(_votes);
      }
      if (from < 6) {
        await customStatement('ALTER TABLE msgs ADD COLUMN star INTEGER NOT NULL DEFAULT 0');
        await customStatement(_stars);
      }
      if (from < 7) await customStatement('ALTER TABLE chats ADD COLUMN later INTEGER NOT NULL DEFAULT 0');
      if (from < 8) {
        await customStatement("ALTER TABLE peers ADD COLUMN about TEXT NOT NULL DEFAULT ''");
        await customStatement('ALTER TABLE peers ADD COLUMN about_until INTEGER NOT NULL DEFAULT 0');
        await customStatement('ALTER TABLE peers ADD COLUMN about_at INTEGER NOT NULL DEFAULT 0');
        await customStatement(_calls);
      }
      if (from < 9) await customStatement(_capsules);
      if (from < 10) {
        await customStatement(_answers);
        await customStatement(_items);
        await customStatement(_todo);
        await customStatement(_reminders);
        await customStatement(_air);
        await customStatement('ALTER TABLE msgs ADD COLUMN via INTEGER NOT NULL DEFAULT 0');
        await customStatement('ALTER TABLE msgs ADD COLUMN passed INTEGER NOT NULL DEFAULT 0');
      }
      if (from < 11) await customStatement(_carried);
      if (from < 12) await customStatement(_rings);
    },
  );

  Future<List<Map<String, dynamic>>> all(String sql, [List<Object?> a = const []]) async =>
      [for (final r in await customSelect(sql, variables: [for (final v in a) Variable(v)]).get()) r.data];

  Future<Map<String, dynamic>?> one(String sql, [List<Object?> a = const []]) async {
    final r = await all(sql, a);
    return r.isEmpty ? null : r.first;
  }

  Future<void> run(String sql, [List<Object?> a = const []]) => customStatement(sql, a);

  /// Runs [f], which writes many small things, without waiting for the disk after
  /// each of them. All of it is safely on the disk before this returns, so do
  /// what others rely on only afterwards: a power cut that brought back a used
  /// key, or lost what the server was told we have, must stay impossible. Not
  /// within a transaction.
  Future<T> swiftly<T>(Future<T> Function() f) async {
    await run('PRAGMA synchronous=NORMAL');
    try {
      return await f();
    } finally {
      await run('PRAGMA synchronous=FULL');
      // Saving anything in full also saves all that came before it.
      await set('saved', '${DateTime.now().microsecondsSinceEpoch}');
    }
  }

  Future<String?> get(String k) async => (await one('SELECT v FROM kv WHERE k=?', [k]))?['v'] as String?;

  /// Everything written down under names that begin with one of [starts], at once.
  Future<Map<String, String>> under(List<String> starts) async => {
    for (final r in await all("SELECT k,v FROM kv WHERE ${[for (final _ in starts) "k>=? AND k<?||'\u{10ffff}'"].join(' OR ')}", [for (final s in starts) ...[s, s]])) r['k'] as String: r['v'] as String,
  };

  Future<void> set(String k, String? v) => v == null
      ? run('DELETE FROM kv WHERE k=?', [k])
      : run('INSERT INTO kv VALUES(?,?) ON CONFLICT(k) DO UPDATE SET v=excluded.v', [k, v]);

  Future<Map<String, dynamic>> getJson(String k) async {
    final v = await get(k);
    return v == null ? {} : jsonDecode(v) as Map<String, dynamic>;
  }

  static const _wipe = ['kv', 'peers', 'sessions', 'chats', 'msgs', 'receipts', 'reacts', 'jobs', 'air', 'carried', 'seen', 'stash', 'files', 'photos', 'votes', 'answers', 'items'];

  Future<void> wipe() async {
    await transaction(() async {
      for (final t in _wipe) {
        await run('DELETE FROM $t');
      }
    });
    await run('VACUUM');
  }
}

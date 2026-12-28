import 'dart:convert';

import 'db.dart';
import 'engine.dart';
import 'models.dart';

/// Answers to pick from right in a notification.
const maxReplies = 3;
const firstReplies = ['👍', 'On my way', 'Can’t talk now'];

Future<List<String>> quickReplies(Db db) async {
  try {
    return [...(jsonDecode((await db.get('replies'))!) as List).cast<String>().take(maxReplies)];
  } catch (_) {
    return firstReplies;
  }
}

Future<void> setQuickReplies(Db db, List<String> all) => db.set('replies', jsonEncode(all.take(maxReplies).toList()));

/// How acting on a notification went. [waits] is safely kept, and goes out
/// once we are back online.
enum Acted { done, waits, failed }

/// Whether a chat may be answered from outside the app. Not while the app or
/// the chat is locked, and never to someone we have not let in.
Future<bool> mayAnswer(Engine e, String chat) async {
  if (e.phase != Phase.ready || await e.db.get('lock') != null || await e.db.get('shut:$chat') != null) return false;
  final c = await e.chat(chat);
  return c != null && (c.isGroup ? c.group!.has(e.uid) : c.peer?.isContact ?? false);
}

/// Marks as read what the notification showed: nothing sent after [until].
Future<Acted> readFromNotice(Engine e, String chat, {int? until}) async {
  if (!await mayAnswer(e, chat)) return Acted.failed;
  await e.markRead(chat, until: until);
  return Acted.done;
}

/// Sends an answer written in a notification, and marks what it answers as
/// read. Text that cannot go stays in the chat as a draft.
Future<Acted> replyFromNotice(Engine e, String chat, String text, {int? until, Duration patience = const Duration(seconds: 20)}) async {
  if (text.trim().isEmpty) return Acted.failed;
  final String id;
  try {
    if (!await mayAnswer(e, chat)) throw StateError('locked');
    id = await e.sendText(chat, text);
  } catch (_) {
    if (e.draft(chat).isEmpty && e.phase == Phase.ready) e.setDraft(chat, text.trim());
    return Acted.failed;
  }
  // From here on it is stored, so nothing that goes wrong may say otherwise.
  try {
    await e.markRead(chat, until: until);
    for (final since = Stopwatch()..start(); ; await Future<void>.delayed(const Duration(milliseconds: 150))) {
      final m = await e.message(id);
      if (m == null || m.status > 0) return Acted.done;
      if (since.elapsed >= patience) return Acted.waits;
    }
  } catch (_) {
    return Acted.waits; // Another copy of the app took over, and will send it.
  }
}

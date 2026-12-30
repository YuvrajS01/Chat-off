import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import 'theme.dart';
import 'widgets.dart';

/// Answers in plain words. Keep them in step with README.md.
class Help extends StatefulWidget {
  const Help({super.key});
  @override
  State<Help> createState() => _HelpState();
}

class _HelpState extends State<Help> {
  final _find = TextEditingController();

  @override
  void dispose() {
    _find.dispose();
    super.dispose();
  }

  static const _all = <(String, List<(IconData, String, String)>)>[
    ('Getting started', [
      (LucideIcons.userPlus, 'How do I add someone?', 'Tap the pencil at the top of your chats, then “Add someone”.\n\nIf you are together, one of you shows their code and the other scans it. If not, copy your link and send it to them any way you like. There is no search or phone book, so nobody can find you unless you share your link or code.'),
      (LucideIcons.keyRound, 'What is a join code?', 'A password for creating an account on this server. It keeps strangers out. You need it once, when you sign up, and it comes from whoever invited you.\n\nIt is not your personal password, and it does not protect your messages.'),
      (LucideIcons.monitorSmartphone, 'Can I use it on my computer?', 'Yes. Open the web address of your server in a browser and choose “Link with your phone”. Then, on your phone, go to Settings, “Linked devices”, and scan the code.\n\nBoth show the same chats. A browser can only tell you about new messages while its tab is open.'),
    ]),
    ('Your account', [
      (LucideIcons.lifeBuoy, 'What is the recovery phrase?', 'Twelve ordinary words that are your account. Tacitly has no password and no “forgot password” email, so these words are the only way back in if you lose your phone.\n\nWrite them on paper and never share them. You can find them in Settings.'),
      (LucideIcons.smartphone, 'What if I lose my phone?', 'Install Tacitly on the new one, choose “I have a recovery phrase” and enter your twelve words. Your lost phone is signed out.\n\nThe words bring back your account, not your old messages. For those, save a backup now and then in Settings.'),
      (LucideIcons.users, 'What if two people have the same name?', 'That is fine. They stay separate people, and Tacitly points it out. You can give either one a nickname that only you see: open the chat, tap their name, then “Nickname”.'),
    ]),
    ('Privacy', [
      (LucideIcons.lock, 'Who can read my messages?', 'Only you and the people in the chat. Messages are locked on your device and unlocked on theirs. Whoever runs the server cannot read them or listen to calls.'),
      (LucideIcons.server, 'What does the server do?', 'It passes locked messages along, like a post office handling sealed envelopes. If someone is offline it holds theirs for up to 14 days, then deletes them. Once delivered, they are deleted straight away. Locked photos and files stay for the 14 days.\n\nThe person running it could see when you are connected and which connections exchange messages, but not what is said.'),
      (LucideIcons.shieldCheck, 'What is a safety code?', 'A way to check that a contact really is who you think. Names can be copied, but this code cannot.\n\nBoth of you open the chat, tap the name, then “Safety code”. If the numbers match, all is well. It is worth doing once for people you share private things with.'),
      (LucideIcons.timer, 'What are disappearing messages?', 'Messages that erase themselves after being read. Open a chat, tap its name, and pick how long. They cannot stop someone taking a screenshot.'),
      (LucideIcons.camera, 'Who sees my photo?', 'People you have added. In a group, members you have not added see your initials instead. A photo you set for a group is seen by everyone in it.'),
      (LucideIcons.smile, 'Who sees my about line?', 'People you have added, beside your name and at the top of your chat. It is locked on its way to them, so the server cannot read it. It can clear itself after a while.'),
      (LucideIcons.phone, 'Who knows about my calls?', 'Your list of calls is kept only on your device. You can clear it under “Calls”.'),
      (LucideIcons.messageCircleMore, 'Can people see when I am typing?', 'Yes, unless you turn off “Typing indicator” in Settings, under “Privacy”. Then you will not see it for others either.'),
    ]),
    ('Handy to know', [
      (LucideIcons.contactRound, 'Can I introduce two people?', 'Yes. Tap the plus next to the message field, then “Contact”, and pick someone. Whoever gets it can ask to be added, and the other person decides. Your nickname for them is not passed on.'),
      (LucideIcons.messageSquareQuote, 'Can I save things I write often?', 'Yes, in Settings under “Quick phrases”. Then type / at the start of a message and pick one. They stay on this device.'),
      (LucideIcons.atSign, 'How do I get someone’s attention in a group?', 'Write @ and pick their name. They are notified even if they muted the group, and an @ appears beside the chat in their list.'),
      (LucideIcons.messagesSquare, 'What is a question to answer first?', 'Tap the plus next to the message field, then “Question”. Nobody can read an answer before giving their own. Your phone keeps yours back and sends it only to people who have answered, and an answer cannot be changed afterwards.'),
      (LucideIcons.chartBarBig, 'How do polls work?', 'Tap the plus next to the message field, then “Poll”. Tap an answer to vote, and tap it again to take your vote back. Everyone in the chat can see who voted for what.'),
      (LucideIcons.pin, 'How do I keep a message at the top?', 'Hold a message, or right-click it, and choose “Pin”. Everyone in the chat sees it at the top, and anyone in the chat can unpin it.'),
      (LucideIcons.calendar, 'How do I get back to a certain day?', 'Scroll up a little in a chat. The day appears at the top. Tap it and pick another.'),
      (LucideIcons.star, 'How do I find a message again later?', 'Hold it, or right-click it, and choose “Star”. Starred messages are listed in Settings, and in the details of each chat. Only you see your stars. A starred message still goes if it is deleted or set to disappear.'),
      (LucideIcons.circleCheck, 'Can I handle several messages at once?', 'Yes. Hold a message, or right-click it, choose “Select”, then tap the others. You can copy, star, forward or delete them together.'),
      (LucideIcons.aLargeSmall, 'Can I make the text larger?', 'Yes, in Settings under “Appearance”. High contrast and less motion are there too. You can also change the colours, the chat background, and whether people without a photo get a face or their letters.'),
      (LucideIcons.phone, 'Can I read my chats during a call?', 'Yes. Tap the arrows in the corner of the call, or go back on your phone. A green bar stays at the top. Tap it to return.'),
      (LucideIcons.bold, 'Can I make text bold?', 'Yes. Write *bold*, _italic_, ~struck out~ or `code`, and it shows that way once sent. Or select the words and pick a style from the menu.'),
      (LucideIcons.eyeOff, 'Can I hide a surprise in a message?', 'Yes. Write ||like this|| and that part stays covered until someone taps it, also in notifications. People with an older version of Tacitly see it uncovered.'),
      (LucideIcons.hourglass, 'What is a time capsule?', 'A message that stays shut until a day you choose. Write it, hold the send button, or right-click it, and pick “As a time capsule”. Both of you see it waiting, and get a notice when it can be opened. Try one in “Notes to self”.\n\nThe app keeps it shut, not a lock that depends on time. Someone who takes their copy of the app apart could read it early.'),
      (LucideIcons.image, 'Can I send a photo that opens only once?', 'Yes. Pick a photo and turn on “Open once”. It is never stored on their device, and once closed it cannot be opened again. They can still photograph the screen, and in a browser take a screenshot.'),
      (LucideIcons.grid2x2, 'Can I hide a face or a number in a photo?', 'Yes. Pick the photo and tap “Edit”, then rub over it. The squares have made-up colours, so nothing of what was below is sent. You can also cut, turn and draw there. Use two fingers to zoom in.'),
      (LucideIcons.lockKeyhole, 'Can I lock one chat?', 'Yes, on Android, if your phone has a screen lock. Open the chat, tap its name, and turn on “Lock this chat”. It asks for your fingerprint, face or screen lock each time, and its messages stay out of notices, search and the list of chats. Its name still shows.'),
      (LucideIcons.listChecks, 'Can we share a list?', 'Yes. Tap the plus next to the message field, then “List”. Everyone in the chat can tick things off, add more and take things away. Changes make no sound. In “Notes to self” it is a to-do list just for you. To add many things at once, paste them with each on its own line.'),
      (LucideIcons.calendarHeart, 'Can we plan something?', 'Yes. Tap the plus, then “Plan”, and say what, when and where. Everyone picks “Going”, “Maybe” or “No”. If you are going, you are reminded an hour before. Everyone sees the time as it is where they are.'),
      (LucideIcons.receiptText, 'Who owes whom?', 'Tap the plus, then “Costs”, and give it a name, such as a trip. Everyone writes down what they paid and for whom, and it works out who should pay whom, in as few steps as it can. Tacitly only keeps count: it cannot move money, and no payment company hears of it. People who join a group later are not in it, so start a new one with them.'),
      (LucideIcons.calendarDays, 'Where do I see everything that is coming up?', 'In Settings, under “Coming up”: plans, reminders, time capsules and unfinished lists from all chats. The next plan also shows above your chats from two days before. Locked chats are left out.'),
      (LucideIcons.folder, 'Can I sort my chats into folders?', 'Yes. Once you have a few chats, tap the folder with a plus above them. Hold a folder, or right-click it, to change it. Folders stay on this device.'),
      (LucideIcons.bellPlus, 'Can a message remind me later?', 'Yes. Hold it, or right-click it, and choose “Remind me”. The chat is marked as unread at that time and you get a notice. Nobody else can tell. In a browser, Tacitly has to be open for it.'),
      (LucideIcons.phoneIncoming, 'Can a note call me?', 'Yes. In “Notes to self”, tap the phone, write what it is about and pick a time. Your phone then rings like for a call. “Got it” ends it, “In 10 min” calls again. While your phone is locked, it does not show what the note says. With any other message, choose “Remind me” and turn on “Ring like a call”.'),
      (LucideIcons.reply, 'Can I answer without opening Tacitly?', 'On Android, yes. Tap “Reply” on a notification, or one of your quick replies. On a call, “Message” declines it and sends your answer. You can change the quick replies in Settings, under “Notifications”. If Tacitly or that chat is locked, or notifications hide their content, open the app to answer.'),
      (LucideIcons.bellOff, 'Can I write without waking someone?', 'Yes. Hold the send button, or right-click it, and pick “Quietly”. The message arrives without a notification.'),
      (LucideIcons.link2Off, 'Why did my link get shorter?', 'Many links carry extra parts that tell shops, ad networks and apps who passed them on. Tacitly takes the well-known ones out before sending. You can turn this off with “Clean links” in Settings, under “Privacy”.'),
      (LucideIcons.heart, 'What is the quickest way to react?', 'On a phone or tablet, tap a message twice to send a heart. Tap the heart to take it back.'),
      (LucideIcons.brush, 'Can I send a drawing?', 'Yes. Tap the plus next to the message field, then “Drawing”. It is sent as a picture, locked like any other.'),
      (LucideIcons.bookmark, 'Where can I keep things for myself?', 'In “Notes to self”: tap the pencil at the top of your chats. It works like any chat, but only your own devices can read it.'),
      (LucideIcons.hardDrive, 'Tacitly takes up a lot of space', 'Settings, then “Storage”, shows which chats have the most photos and files, and lets you remove them from your device. Messages and starred files stay.'),
      (LucideIcons.fileText, 'Can I keep a copy of a chat?', 'Yes. Open the chat, tap its name, then “Save as text”. Anyone who gets that file can read it, so keep it somewhere safe.'),
      (LucideIcons.archive, 'How do I tidy my chats?', 'Hold a chat, or right-click it, to pin, mute or archive it, or to mark it as unread so you come back to it. You can mute for an hour, 8 hours or a week. On a phone you can also swipe it: right to pin it or mark it as read, left to archive it. An archived chat comes back when someone writes, unless it is muted.'),
    ]),
    ('Just for fun', [
      (LucideIcons.spellCheck, 'How does “Guess my word” work?', 'Pick a word of four to six letters. Everyone else gets six tries. A green square is the right letter in the right place, an orange circle is a letter that belongs somewhere else in the word. In a group each person guesses alone, and sees the others’ letters once done.\n\nThe app keeps the word hidden, but it does travel with the message, so someone with a modified app could peek.'),
      (LucideIcons.hand, 'Can anyone cheat at rock, paper, scissors?', 'No. Your phone only sends proof that you have picked. What you picked is passed on once the other person has settled on theirs.'),
      (LucideIcons.gamepad2, 'What can we play?', 'Open a chat, tap ⋮ at the top, then “Play something”. There is tic-tac-toe, four in a row, a word to guess, rock, paper, scissors, a coin, dice, a ball that answers questions, and a way to let luck pick. Whoever is invited to a game goes first.\n\nCoins and dice are thrown on the device of whoever taps, so they are for fun and not for settling a bet with a stranger.'),
      (LucideIcons.partyPopper, 'How do I send confetti?', 'Write something, then hold the send button, or right-click it. Pick confetti, hearts, balloons, faces or a nudge. It is under the plus too. Nothing flies about for people who asked for less motion.'),
      (LucideIcons.smile, 'Can I make my own face?', 'Yes. Open Settings, tap your picture and choose “Make a face”. It becomes your photo.'),
      (LucideIcons.smilePlus, 'Are there stickers?', 'Yes, and they are you. Tap the plus, then “Sticker”, to send your face in one of twelve moods. “Change my face” there leaves your photo as it is. Tacitly draws them itself, so nothing is fetched from anywhere.'),
      (LucideIcons.keyboard, 'Can I use GIFs and stickers from my keyboard?', 'On Android, yes. Open them in your keyboard and tap one, and it is sent at once. Other pictures it offers, such as a screenshot, are shown to you first. The keyboard finds the GIFs itself, so whoever makes it can see what you search for, but not who gets it.'),
      (LucideIcons.fingerprintPattern, 'What is Touch?', 'It is under the three dots of a chat with one person. When you both hold the circle at the same time, both phones beat like a heart. They need to have your chat open. Nothing is saved.'),
      (LucideIcons.palette, 'Can one chat look different?', 'Yes. Open it, tap ⋮, then “Look of this chat”. Give it a colour, a pattern or a photo of your own as its background. The photo stays on this device, and only you see it.'),
      (LucideIcons.chartColumn, 'Who counts our messages?', 'Only your own device. “In numbers”, under ⋮, adds up what is stored on it and sends nothing anywhere.'),
    ]),
    ('Without internet', [
      (LucideIcons.bluetooth, 'Can I chat without internet?', 'On Android, yes. Open Settings, then “Nearby”, and turn on Nearby mode. Messages travel by Bluetooth, and other phones with Tacitly pass them along, locked, for up to six hours. If one of them has internet, it sends and collects for the others too. All of this is still young, so do not rely on it for anything serious yet.'),
      (LucideIcons.userPlus, 'Can I add someone without internet?', 'Yes, if you are together. Both turn on Nearby mode, then one scans the code on the other’s “Add someone” page.'),
      (LucideIcons.image, 'Do photos and voice messages work too?', 'Voice messages and small files travel by Bluetooth. Photos and larger files need the two of you close to each other: in the same Wi-Fi or hotspot, or your phones make a small Wi-Fi network of their own.'),
      (LucideIcons.radio, 'What is a room?', 'A chat for whoever is close, contact or not. You get in by scanning its code. Hold the button to talk. You choose whether the others hear you while you talk or once you let go. Notices you put up are also seen by those who come later. Nothing is stored, and it is gone when you leave. Everyone who has the code can read along.'),
      (LucideIcons.radar, 'Who can tell that I am near?', 'Nobody, unless you turn on “Show contacts when I am near”. Then your contacts can, and nobody else. Phones around you do notice that some phone with Tacitly is there.'),
      (LucideIcons.lifeBuoy, 'What does “Check in” do?', 'It tells people you choose that you are safe or need help, with your place if you like. It goes ahead of other messages, and asking for help makes a sound even in a chat they muted. It does not call the emergency services.'),
      (LucideIcons.tickets, 'What does “Passed to 2 phones” mean?', 'Two phones nearby carry your message. It turns into two ticks once it has arrived.'),
    ]),
    ('When something is not working', [
      (LucideIcons.clock, 'What do the ticks mean?', 'A clock means it is waiting to be sent. One tick means the server has it. Two ticks mean it reached their device. Two coloured ticks mean they have read it, if they share that.'),
      (LucideIcons.bell, 'Why did I not get a notification?', 'On a phone, check that notifications are allowed for Tacitly, and that battery saving is not stopping it. On a computer, the browser tab has to stay open.'),
      (LucideIcons.music, 'Can I change the ringtone?', 'On Android, open Settings, then “Notifications”. Choose Tacitly’s own tune, or the ringtone of your phone.'),
      (LucideIcons.smartphone, 'My phone stays dark when someone calls', 'Open Settings, then “Notifications”, and tap “Let calls light up your phone”. If it is not there, it is allowed already.'),
      (LucideIcons.download, 'How do I get the newest version?', 'Open Settings and tap “Check for updates”. The update comes from GitHub, and only when you ask for it. Android then asks you to confirm. In a browser, the page loads again.'),
      (LucideIcons.eraser, 'How do I erase everything quickly?', 'Tap the word “Chats” at the top of the first page three times, or open Settings and choose “Erase this phone”. After you confirm, everything goes at once, also without internet. Only your recovery phrase brings your account back.'),
      (LucideIcons.map, 'I cannot see where someone is', 'They choose each time whether to say it. Phones also need a moment outdoors to find their place without internet.'),
    ]),
  ];

  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme, t = Tone.of(context);
    final words = _find.text.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final shown = [
      for (final (title, items) in _all)
        if ([for (final i in items) if (words.every('${i.$2} ${i.$3}'.toLowerCase().contains)) i] case final some when some.isNotEmpty) (title, some),
    ];
    return Panel(title: 'How Tacitly works', children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(s16, 0, s16, s24),
        child: TextField(
          controller: _find, onChanged: (_) => setState(() {}), //
          decoration: findBox(context, 'Search for an answer', onClear: words.isEmpty ? null : () => setState(_find.clear)),
        ),
      ),
      if (shown.isEmpty) Padding(padding: const EdgeInsets.fromLTRB(s24, s8, s24, s24), child: Text('Nothing about that here. Try another word.', textAlign: TextAlign.center, style: x.bodyMedium!.copyWith(color: t.quiet))),
      for (final (title, items) in shown)
        Group(title: title, children: [
          for (final (icon, q, a) in items)
            Theme(
              // The rows already have lines between them.
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              key: ValueKey(q),
              child: ExpansionTile(
                leading: Icon(icon, size: i20), iconColor: t.quiet, collapsedIconColor: t.quiet, textColor: t.ink, //
                title: Text(q),
                childrenPadding: const EdgeInsets.fromLTRB(s48, 0, s16, s16),
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                children: [Text(a, style: x.bodyMedium!.copyWith(color: t.quiet))],
              ),
            ),
        ]),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: s16),
        child: Text('You are using the server at ${App.i.engine.server.host}.', style: x.bodySmall),
      ),
    ]);
  }
}

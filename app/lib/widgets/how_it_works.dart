import 'package:flutter/material.dart';

/// "How Packet works" — the plain-language loop, shown from Home, the
/// Outbox, and Settings (spec 6.2, user call Oct 30, 2026).
///
/// First-time users could not tell what SYNC does, how finished work
/// gets back to the PC, or what Inbox/Outbox mean — and the OneDrive
/// folder names (In/Out) look backwards from the tablet's point of
/// view. This dialog answers all three in one place, in the user's
/// own words, with no folder names unexplained.
Future<void> showHowItWorks(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('How Packet works'),
      content: const SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'The loop, in four steps:',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            SizedBox(height: 6),
            Text(
                '1. Your work PC builds a packet — the day\'s documents — '
                'and puts it in the OneDrive folder.'),
            SizedBox(height: 4),
            Text(
                '2. Tap Get new packets on this screen. New packets appear '
                'here under Work Items. That is your Inbox: work to do.'),
            SizedBox(height: 4),
            Text(
                '3. Open an item and read it. Tap any sentence to attach '
                'a note to it, or press Record to talk. When an item is '
                'settled, tap Done.'),
            SizedBox(height: 4),
            Text(
                '4. When the block is over, open Outbox and tap Send returns '
                'to PC. That sends your finished notes back to the PC. '
                'That is your Outbox: finished work waiting to go back.'),
            SizedBox(height: 12),
            Text(
              'What the buttons do:',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            SizedBox(height: 6),
            Text(
                '• Get new packets (here) only brings packets IN. It never '
                'sends anything.'),
            Text(
                '• Import downloaded packet (here) does the same job by '
                'hand: download the packet in your browser, pick the file '
                'here, and Packet unzips it into the right folder itself.'),
            Text(
                '• Send returns to PC (in Outbox) only sends finished work '
                'OUT. Nothing leaves the tablet until you tap it. Without '
                'a OneDrive connection it saves one file to Downloads '
                "instead — upload that file into your PC's In folder."),
            Text(
                "• Packets come from your PC's Out folder; finished work "
                'goes back to its In folder.'),
            Text(
                '• + Quick Note captures a note with no packet open.'),
            Text(
                '• Triage appears when a note has no item attached — '
                'tap it to file the note against the right item.'),
            SizedBox(height: 12),
            Text(
              'More than one packet:',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            SizedBox(height: 6),
            Text(
                'Your PC can build several packets — one per block, one '
                'per day. They pile up under All packets (top of this '
                'screen) — the newest is today\'s. Tap any packet to '
                'open it; Home shows one packet at a time. Get new '
                'packets imports every new packet it finds, and Send '
                'returns to PC sends every Ready return — the Outbox '
                'groups them by packet so you can see which packet each '
                'note belongs to.'),
            SizedBox(height: 12),
            Text(
              'Actions are to-dos you speak in a note:',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            SizedBox(height: 6),
            Text(
                'Say "Action item: …" in a voice note and it appears on '
                'the Actions tab of that item — check it off when it\'s '
                'done. "Decision: …" and "Question: …" work the same '
                'way. You can also add one by hand from the Actions tab.'),
            SizedBox(height: 12),
            Text(
              'Handwriting:',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            SizedBox(height: 6),
            Text(
                'In a reader, tap the pen button and write on a page, '
                'then tap the text button to turn it into an editable '
                'text note — check it first, then save it. The ink stays '
                'on the page either way.'),
            SizedBox(height: 12),
            Text(
              'Profiles — Work and Personal:',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            SizedBox(height: 6),
            Text(
                'Tap Work / Personal at the top of Home to switch. Each '
                'profile keeps its own packets, notes, and returns. '
                'Personal is local-only and never uses OneDrive.'),
            SizedBox(height: 12),
            Text(
              'Why the names look backwards:',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            SizedBox(height: 6),
            Text(
                'In the OneDrive folder the PC calls them Out (packets '
                'leaving the PC) and In (returns coming into the PC) — '
                'the names are from the PC\'s point of view. On this '
                'tablet they are Inbox (packets to read) and Outbox '
                '(returns to send) — from your point of view. Same two '
                'folders, opposite names.'),
            SizedBox(height: 12),
            Text(
              'Voice notes are transcribed on this tablet, offline. '
              'Audio never leaves it — only the text goes back.',
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Got it'),
        ),
      ],
    ),
  );
}

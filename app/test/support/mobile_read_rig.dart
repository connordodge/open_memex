// WI #260 (B3): the read view rig, on top of A0's `mobile_pump.dart` and
// B1's `mobile_shell_rig.dart`. It pumps the Mobile app with "nas" and the
// vault [mobileVaultName] open, the note screen's read view slot at its
// default (the real `ReadView`), the editor and search slots filled with
// B1's stand-ins, the one `EditorController` counted, and
// `urlOpenerProvider` recording. Its FakeVaultServer serves an invented
// note set: the topic note "Sourdough starter" ([readNoteBody], A2.1/A2.2),
// the notes its links and footer name, three backlinking notes, the daily
// note an excerpt reads, and a photo note with an inline image and a file
// Attachment.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'dart:ui' show CheckedState;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/note/note_screen.dart';
import 'package:open_memex_app/src/mobile/shell/mobile_slots.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/url_opener.dart';

import 'fake_clock.dart';
import 'fake_vault_server.dart';
import 'hosted_harness.dart';
import 'mobile_pump.dart';
import 'mobile_shell_rig.dart';

// ---------------------------------------------------------------- fixtures

/// The read view's test clock: 2026-10-19 09:00 local.
final DateTime readNow = DateTime(2026, 10, 19, 9);

/// "updated 2 hours ago" (A2.1 meta).
final int readUpdatedAt = readNow
    .subtract(const Duration(hours: 2))
    .millisecondsSinceEpoch;

const readNoteId = '01M5RDSTARTERN0TE000000001';
const readNoteTitle = 'Sourdough starter';
const readNoteVersion = 7;

const ryeNoteId = '01M5RDRYERAT10S00000000002';
const ryeNoteTitle = 'Rye ratios';
const bakingNoteId = '01M5RDBAK1NGT0P1C000000003';
const kitchenNoteId = '01M5RDK1TCHENT0P1C00000004';
const day30NoteId = '01M5RDDAY30N0TE00000000005';
const day29NoteId = '01M5RDDAY29N0TE00000000006';
const breadNoteId = '01M5RDBREADBAK1NG000000007';
const day28NoteId = '01M5RDDAY28N0TE00000000008';
const photoNoteId = '01M5RDPH0T0N0TE00000000009';

/// The image Attachment of [photoNoteBody] (and of [readNoteBody]).
const readImageHash =
    'ab12340000000000000000000000000000000000000000000000000000000000';
const readImageName = 'IMG_2041.jpg';
const readImagePath = 'objects/ab/$readImageHash/$readImageName';

/// The file Attachment of [photoNoteBody] (and of [readNoteBody]).
const readFileHash =
    'cd56780000000000000000000000000000000000000000000000000000000000';
const readFileName = 'notes.pdf';
const readFilePath = 'objects/cd/$readFileHash/$readFileName';

/// 12 KB: `attachmentCaption('notes.pdf', 12288)` is "PDF · 12 KB".
const readFileSize = 12 * 1024;

/// The A2.1 loading placeholder of [readImageName].
const readImagePlaceholder = 'objects/IMG_2041.jpg · photo';

/// A 1x1 PNG (the bytes of [readImagePath]).
final Uint8List readImageBytes = Uint8List.fromList(const [
  137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 1, //
  0, 0, 0, 1, 8, 2, 0, 0, 0, 144, 119, 83, 222, 0, 0, 0, 12, 73, 68, 65, 84,
  120, 156, 99, 168, 249, 191, 9, 0, 4, 40, 2, 46, 152, 145, 99, 179, 0, 0, 0,
  0, 73, 69, 78, 68, 174, 66, 96, 130,
]);

/// The body of "Sourdough starter" (a topic note), line by line (0-based
/// line numbers are the task rows' source rows):
///  0 heading, 1-2 bullets (a resolved Wikilink in 1), 3-4 numbered,
///  5 open task, 6 done task, 8 quote, 10 paragraph (code span, an
///  unresolved Wikilink, an external link), 12-14 code block, 16-20 table,
///  22 image, 24 heading, 25 excerpt, 27 file, 28- Note footer.
const readNoteBody =
    '## Feeding\n' // 0
    '- Discard all but 50 g, then feed with [[Rye ratios]] flour.\n' // 1
    '- Keep it at 24°C until it peaks.\n' // 2
    '1. Mix the levain\n' // 3
    '2. Rest overnight\n' // 4
    '- [ ] Order more rye flour\n' // 5
    '- [x] Label the jar with the feed time\n' // 6
    '\n' // 7
    '> Smell is the best timer.\n' // 8
    '\n' // 9
    'Use `100 g` water. See [[Bakers percentages]] and '
    '[the rye guide](https://example.com/rye).\n' // 10
    '\n' // 11
    '```\n' // 12
    'feed: 50/50/50\n' // 13
    '```\n' // 14
    '\n' // 15
    '| Flour | Water | Result |\n' // 16
    '|---|---|---|\n' // 17
    '| 100% white | 70% | open crumb |\n' // 18
    '| 80/20 rye | 75% | dense, sour |\n' // 19
    '| 100% rye | 85% | brick |\n' // 20
    '\n' // 21
    '![IMG_2041.jpg]($readImagePath)\n' // 22
    '\n' // 23
    '## Log\n' // 24
    '![[2026-11-28#^b1]]\n' // 25
    '\n' // 26
    '[notes.pdf]($readFilePath)\n' // 27
    '<!-- memex:topics -->\n' // 28
    '[[Baking~about]]\n'
    '[[Kitchen~about]]\n'
    '#fermentation\n'
    '#weekly\n';

/// The text of the excerpt `![[2026-11-28#^b1]]` (its one block).
const readExcerptText = 'Starter doubled in 5 hours at 24°C';

/// A short note with one inline image, one file Attachment and plain text.
const photoNoteBody =
    'Crumb shot after the bake.\n'
    '\n'
    '![IMG_2041.jpg]($readImagePath)\n'
    '\n'
    '[notes.pdf]($readFilePath)\n';

/// The three notes linking to "Sourdough starter": (id, title, the line
/// holding the link, that line as read with the link markers removed).
const readBacklinks = [
  (
    id: day30NoteId,
    title: '2026-11-30',
    line: 'Feed the [[Sourdough starter]] before work',
    excerpt: 'Feed the Sourdough starter before work',
  ),
  (
    id: day29NoteId,
    title: '2026-11-29',
    line: 'Moved the [[Sourdough starter]] to the warm shelf',
    excerpt: 'Moved the Sourdough starter to the warm shelf',
  ),
  (
    id: breadNoteId,
    title: 'Bread baking',
    line: 'Use the [[Sourdough starter]] at its peak',
    excerpt: 'Use the Sourdough starter at its peak',
  ),
];

/// A `GET /notes/<id>` answer.
Map<String, Object?> readNoteJson(
  String id,
  String title,
  String content, {
  String? role,
  int version = readNoteVersion,
  int? updatedAt,
  List<String> footerTags = const [],
}) => {
  'agent_read_only': false,
  'content_md': content,
  'created_at': readUpdatedAt - 86400000,
  'footer_tags': footerTags,
  'frontmatter': {'role': ?role},
  'note_id': id,
  'tags': footerTags,
  'title': title,
  'updated_at': updatedAt ?? readUpdatedAt,
  'version': version,
};

String _api(String rest) => '/vaults/$mobileVaultName/api/v1$rest';

/// Serves the read view's note set on [fixture]'s fake: every note,
/// `/titles`, backlinks of "Sourdough starter", title lookups, the excerpt's
/// daily note and blocks, saves of "Sourdough starter" (version 8), and the
/// Attachments ([image]: store the image; [file]: store the file).
void serveReadFixtures(
  HostedServerFixture fixture, {
  bool image = true,
  bool file = true,
}) {
  final server = fixture.server;
  void note(String id, String title, String body, {String? role}) {
    server.route(
      'GET',
      _api('/notes/$id'),
      json: readNoteJson(id, title, body, role: role),
    );
    server.route('GET', _api('/notes/$id/links/in'), json: {'links': []});
  }

  note(readNoteId, readNoteTitle, readNoteBody, role: 'topic');
  server.route(
    'GET',
    _api('/notes/$readNoteId'),
    json: readNoteJson(
      readNoteId,
      readNoteTitle,
      readNoteBody,
      role: 'topic',
      footerTags: const ['fermentation', 'weekly'],
    ),
  );
  note(ryeNoteId, ryeNoteTitle, 'Rye takes more water than white flour.\n');
  note(
    bakingNoteId,
    'Baking',
    'Everything about baking bread.\n',
    role: 'topic',
  );
  note(kitchenNoteId, 'Kitchen', 'Tools and shelves.\n', role: 'topic');
  note(photoNoteId, 'Proofing photos', photoNoteBody);
  note(day28NoteId, '2026-11-28', '$readExcerptText ^b1\n', role: 'daily');
  for (final b in readBacklinks) {
    note(
      b.id,
      b.title,
      '${b.line}\n',
      role: b.title.startsWith('2026') ? 'daily' : null,
    );
  }

  server.route(
    'GET',
    _api('/notes/$readNoteId/links/in'),
    json: {
      'links': [
        for (final (i, b) in readBacklinks.indexed)
          {
            'id': '01M5RDL1NK00000000000000${i}0',
            'from_note_id': b.id,
            'to_note_id': readNoteId,
            'link_text': readNoteTitle,
            'kind': 'references',
            'label': null,
            'position': 0,
            'source': 'wikilink',
          },
      ],
    },
  );
  final titles = {
    readNoteId: readNoteTitle,
    ryeNoteId: ryeNoteTitle,
    bakingNoteId: 'Baking',
    kitchenNoteId: 'Kitchen',
    photoNoteId: 'Proofing photos',
    day28NoteId: '2026-11-28',
    for (final b in readBacklinks) b.id: b.title,
  };
  server.route(
    'GET',
    _api('/titles?limit=1000'),
    json: {
      'titles': [
        for (final e in titles.entries)
          {'id': e.key, 'title': e.value, 'updated_at': readUpdatedAt},
      ],
    },
  );
  server.route('POST', _api('/titles/lookup'), json: {'titles': titles});
  server.route(
    'GET',
    _api('/daily-notes/2026-11-28'),
    json: {
      'daily_note': {
        'date': '2026-11-28',
        'note_id': day28NoteId,
        'preview': readExcerptText,
        'review_state': 'Unreviewed',
      },
    },
  );
  server.route(
    'GET',
    _api('/notes/$day28NoteId/blocks'),
    json: {
      'blocks': [
        {
          'block_id': 'b1',
          'ord': 0,
          'text': readExcerptText,
          'source': 'manual',
          'created_version': 1,
          'created_at': readUpdatedAt,
          'start_byte': 0,
          'end_byte': 37,
        },
      ],
    },
  );
  fixture.serveSave(mobileVaultName, readNoteId, version: 8);
  server.serveAttachments(mobileVaultName);
  if (image) {
    server.putAttachment(mobileVaultName, readImagePath, readImageBytes);
  }
  if (file) {
    server.putAttachment(
      mobileVaultName,
      readFilePath,
      List<int>.filled(readFileSize, 7),
    );
  }
}

// ------------------------------------------------------------------ keys

/// Robot Keys of the read view (pack 260 "Keys").
const readViewKey = Key('mobile-read-view');
const readImageRetryKey = Key('mobile-read-image-retry');

/// The task row Key of the task on body line [sourceRow].
Key readTaskKey(int sourceRow) => Key('mobile-task-$sourceRow');

/// The image block Key of Attachment [name].
Key readImageKey(String name) => Key('mobile-read-image-$name');

// --------------------------------------------------------------- doubles

/// A [UrlOpener] that records every URL it is asked to open.
class RecordingUrlOpener implements UrlOpener {
  final List<String> opened = [];

  @override
  Future<void> open(String url) async => opened.add(url);
}

// ------------------------------------------------------------------- rig

/// A pumped Mobile app with the read view's note set served.
class ReadRig {
  ReadRig(this.shell, this.opener);

  final ShellRig shell;
  final RecordingUrlOpener opener;

  ProviderContainer get container => shell.container;
  T read<T>(ProviderListenable<T> provider) => shell.read(provider);
  FakeVaultServer get server => shell.server;
  ShellSlotLog get log => shell.log;
  MobileSelectionState get state => shell.state;
  MobileSelection get selection => shell.selection;
  EditorController get editor => read(editorControllerProvider.notifier);
  String get contentMd => read(editorControllerProvider).contentMd;

  /// Every request so far, the revision polls aside.
  List<http.Request> get requests => [
    for (final r in server.requests)
      if (!r.url.path.endsWith('/api/v1/revision')) r,
  ];

  /// The saves (`PATCH`) of [noteId] so far.
  List<http.Request> saves(String noteId) => [
    for (final r in server.requests)
      if (r.method == 'PATCH' && r.url.path == _api('/notes/$noteId')) r,
  ];

  /// The decoded JSON body of [request].
  Map<String, Object?> body(http.Request request) =>
      (jsonDecode(request.body) as Map).cast<String, Object?>();

  /// The `GET`s of the Attachment at [path] so far.
  List<http.Request> attachmentGets(String path) => [
    for (final r in server.requests)
      if (r.method == 'GET' && Uri.decodeFull(r.url.path).endsWith(path)) r,
  ];

  /// Every request (any method) for the Attachment at [path] so far.
  List<http.Request> attachmentRequests(String path) => [
    for (final r in server.requests)
      if (Uri.decodeFull(r.url.path).endsWith(path)) r,
  ];

  /// Selects [tab] and opens [noteId] as a row of its list
  /// ([MobileSelection.openFromList]), letting it load and render.
  Future<void> openNote(
    WidgetTester tester,
    String noteId, {
    MobileTab tab = MobileTab.topics,
  }) async {
    await shell.selectTab(tester, tab);
    unawaited(selection.openFromList(noteId));
    await settleMobile(tester);
  }

  /// The read view's vertical scrollable.
  Finder get readScrollable => find
      .descendant(
        of: find.byKey(readViewKey),
        matching: find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        ),
      )
      .first;

  /// Scrolls the read view until [finder] is built and on screen.
  Future<void> reveal(WidgetTester tester, Finder finder) async {
    expect(
      shown(find.byKey(readViewKey)),
      findsOneWidget,
      reason: 'the read view is shown',
    );
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: readScrollable,
      maxScrolls: 60,
    );
    await settleMobile(tester);
  }
}

/// Pumps the Mobile app at [size] (text scale [textScale]) with the read
/// view's note set served ([image], [file]: store those Attachments) and
/// the editor and search slots filled with B1's stand-ins. [overrides] come
/// last and win.
Future<ReadRig> pumpMobileRead(
  WidgetTester tester, {
  MobileSize size = MobileSize.iPhone,
  double? textScale,
  bool image = true,
  bool file = true,
  List<Override> overrides = const [],
}) async {
  final log = ShellSlotLog();
  final opener = RecordingUrlOpener();
  final fixture = mobileServer();
  serveReadFixtures(fixture, image: image, file: file);
  final rig = await pumpMobileApp(
    tester,
    size: size,
    servers: [fixture],
    recents: const [mobileHomeRef],
    lastVault: mobileHomeRef,
    clock: FakeClock(readNow),
    textScale: textScale,
    dismissKeyboard: true,
    overrides: [
      editorControllerProvider.overrideWith(
        (ref) => CountingEditorController(ref, log),
      ),
      mobileEditorSlotProvider.overrideWithValue(
        (noteId, onDone) =>
            EditorStandIn(noteId: noteId, onDone: onDone, log: log),
      ),
      mobileSearchSlotProvider.overrideWithValue((_) => const SearchStandIn()),
      urlOpenerProvider.overrideWithValue(opener),
      ...overrides,
    ],
  );
  return ReadRig(ShellRig(rig, log), opener);
}

// --------------------------------------------------------------- reading

/// Taps the middle of [text] where a shown RichText draws it (a link span,
/// or plain body text), then lets the app settle.
Future<void> tapText(WidgetTester tester, String text) async {
  expect(
    shownRichTextContaining(text),
    findsWidgets,
    reason: '"$text" is shown',
  );
  await tester.tapOnText(find.textRange.ofSubstring(text));
  await settleMobile(tester);
}

/// The shown RichTexts whose plain text contains [text].
Finder shownRichTextContaining(String text) =>
    shown(find.textContaining(text, findRichText: true));

/// The effective style of the innermost [TextSpan] holding [text] in the
/// shown RichText that holds it (each span's style merged over its
/// parents').
TextStyle spanStyleOf(WidgetTester tester, String text) {
  final rich = tester
      .widgetList<RichText>(
        find.descendant(
          of: shownRichTextContaining(text),
          matching: find.byType(RichText),
          matchRoot: true,
        ),
      )
      .where((r) => r.text.toPlainText().contains(text))
      .toList();
  expect(rich, isNotEmpty, reason: 'a shown RichText holds "$text"');
  TextStyle? found;
  void walk(InlineSpan span, TextStyle inherited) {
    final style = span.style == null ? inherited : inherited.merge(span.style);
    if (span is TextSpan) {
      if ((span.text ?? '').contains(text)) found = style;
      for (final child in span.children ?? const <InlineSpan>[]) {
        walk(child, style);
      }
    }
  }

  walk(rich.last.text, const TextStyle());
  expect(found, isNotNull, reason: 'one span holds all of "$text"');
  return found!;
}

/// The smallest tappable link, button or checkbox semantics node whose
/// label contains [label] (the VoiceOver target of a control).
SemanticsNode tapTargetNode(WidgetTester tester, Pattern label) {
  final nodes = find.semantics
      .byPredicate((node) {
        final data = node.getSemanticsData();
        final flags = data.flagsCollection;
        final control =
            flags.isLink ||
            flags.isButton ||
            flags.isChecked != CheckedState.none;
        return control &&
            data.hasAction(SemanticsAction.tap) &&
            data.label.contains(label);
      })
      .evaluate()
      .toList();
  expect(nodes, isNotEmpty, reason: 'a tappable control labelled "$label"');
  nodes.sort((a, b) => a.label.length.compareTo(b.label.length));
  return nodes.first;
}

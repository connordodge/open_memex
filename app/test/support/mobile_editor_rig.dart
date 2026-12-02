// WI #261 (B4): the mobile editor and Today rig, on top of A0's
// `mobile_pump.dart`. It pumps the Mobile app with the saved server "nas"
// and its vault open at FakeClock 2026-11-30 09:00, the real Today root and
// editor slots (B4's), and stand-ins for the read view (B3) and search (B2).
// Each test serves its notes through FakeVaultServer routes before the app
// pumps, and reads the requests the editor sent. It never edits
// mobile_pump.dart or mobile_shell_rig.dart.
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/note/note_screen.dart';
import 'package:open_memex_app/src/mobile/shell/mobile_slots.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';

import 'fake_clock.dart';
import 'fake_vault_server.dart';
import 'hosted_harness.dart';
import 'mobile_pump.dart';
import 'mobile_shell_rig.dart'
    show ReadViewStandIn, SearchStandIn, readStandInKey, shown;

/// The FakeClock day the rig starts on, and the next one.
const wi261Today = '2026-11-30';
const wi261Tomorrow = '2026-12-01';

/// The daily note of [wi261Today] (when a test serves one).
const wi261TodayNote = '01M6B4TDAY0000000000000A01';

/// The daily note a first edit creates (the `add` answer).
const wi261CreatedNote = '01M6B4NEWD0000000000000A02';

/// A topic note with a Note footer and a transclusion line (A2.7).
const wi261TopicNote = '01M6B4TPC00000000000000A03';
const wi261TopicTitle = 'Sourdough starter';

/// The person section of [wi261TodayBody].
const wi261TodayPerson =
    '- [x] Feed the [[Sourdough starter]]\n'
    '- [ ] Order bulbs for the [[Garden plan]]\n'
    '- [ ] Return library books #errands\n';

/// Today's stored daily body: [wi261TodayPerson] and a Topics footer.
const wi261TodayBody =
    '$wi261TodayPerson'
    '<!-- memex:topics -->\n'
    '[[Garden plan~about]]\n';

/// The transclusion line of [wi261TopicBody].
const wi261Transclusion = '![[Feeding schedule#^b1]]';

/// The person section of [wi261TopicBody].
const wi261TopicPerson =
    '## Feeding schedule\n'
    '- 50 g starter, 50 g rye, 50 g water\n'
    '$wi261Transclusion\n'
    '- [ ] Try the overnight levain\n';

/// The topic note's Note footer, exactly as stored.
const wi261TopicFooter =
    '<!-- memex:topics -->\n'
    '[[Bread~about]]\n'
    '#baking\n';

const wi261TopicBody = '$wi261TopicPerson$wi261TopicFooter';

/// Robot Keys of pack 261 ("Keys").
const mobileTodayScreenKey = Key('mobile-today-screen');
const mobileTodayHeaderKey = Key('mobile-today-header');
const mobileEditorFieldKey = Key('mobile-editor-field');
const mobileEditorTitleKey = Key('mobile-editor-title');
const mobileEditorDoneKey = Key('mobile-editor-done');
const mobileSavePillKey = Key('mobile-save-pill');
const mobileSavePillErrorKey = Key('mobile-save-pill-error');

/// The iOS keyboard's height on the iPhone board (A1.1).
const wi261KeyboardHeight = 291.0;

/// The vault-relative API path of [rest] in the test vault.
String wi261Path(String rest) => '/vaults/$mobileVaultName/api/v1$rest';

/// The JSON a `GET /notes/<id>` answers.
Map<String, Object?> wi261NoteJson({
  required String id,
  required String title,
  required String body,
  required String role,
  int version = 1,
  int updatedAt = 1795000000000,
}) => {
  'agent_read_only': false,
  'content_md': body,
  'created_at': 1794000000000,
  'footer_tags': const <String>[],
  'frontmatter': {'role': role},
  'note_id': id,
  'tags': const <String>[],
  'title': title,
  'updated_at': updatedAt,
  'version': version,
};

/// The routes a test serves on the rig's server [fixture]; note reads stamp
/// `updated_at` from [clock] unless given.
class Wi261Routes {
  Wi261Routes(this.fixture, this.clock);

  final HostedServerFixture fixture;
  final FakeClock clock;
  FakeVaultServer get server => fixture.server;

  /// Answers every save of [noteId] with [version].
  void serveSave(String noteId, {int version = 2}) =>
      fixture.serveSave(mobileVaultName, noteId, version: version);

  /// Refuses every save of [noteId] with C1 error [code] and [message]
  /// (HTTP [status]), a non-network refusal.
  void refuseSave(
    String noteId, {
    String code = 'invalid_body',
    String message = 'body too large',
    int status = 400,
  }) => server.route(
    'PATCH',
    wi261Path('/notes/$noteId'),
    status: status,
    json: {
      'error': {'code': code, 'message': message},
    },
  );

  /// Answers a create (`POST /notes`) with daily note [noteId] titled
  /// [title], and its read-back with [body] at version 1.
  void serveCreate(
    String noteId, {
    required String title,
    required String body,
  }) {
    server.route(
      'POST',
      wi261Path('/notes'),
      json: {
        'adopted': false,
        'note_id': noteId,
        'tags': const <String>[],
        'title': title,
      },
    );
    serveNote(noteId, title: title, body: body, role: 'daily');
  }

  /// Serves `GET /notes/<noteId>`.
  void serveNote(
    String noteId, {
    required String title,
    required String body,
    required String role,
    int version = 1,
    int? updatedAt,
  }) => server.route(
    'GET',
    wi261Path('/notes/$noteId'),
    json: wi261NoteJson(
      id: noteId,
      title: title,
      body: body,
      role: role,
      version: version,
      updatedAt: updatedAt ?? clock.now().millisecondsSinceEpoch,
    ),
  );

  /// Serves the daily notes [days] (date to note id): the list, newest
  /// first, and each date's own route; [wi261Today] and [wi261Tomorrow]
  /// answer null unless [days] names them.
  void serveDays(Map<String, String> days) {
    final dates = days.keys.toList()..sort((a, b) => b.compareTo(a));
    server.route(
      'GET',
      wi261Path('/daily-notes'),
      json: {
        'daily_notes': [
          for (final d in dates)
            {
              'date': d,
              'note_id': days[d],
              'preview': '',
              'review_state': 'Unreviewed',
            },
        ],
      },
    );
    for (final d in {wi261Today, wi261Tomorrow, ...dates}) {
      final id = days[d];
      server.route(
        'GET',
        wi261Path('/daily-notes/$d'),
        json: {
          'daily_note': id == null
              ? null
              : {
                  'date': d,
                  'note_id': id,
                  'preview': '',
                  'review_state': 'Unreviewed',
                },
        },
      );
    }
  }
}

/// A pumped Mobile app over the rig's server.
class EditorRig extends Wi261Routes {
  EditorRig(this.mobile) : super(mobile.servers.single, mobile.clock);

  final MobileRig mobile;

  ProviderContainer get container => mobile.container;
  T read<T>(ProviderListenable<T> provider) => mobile.read(provider);

  /// Every request the fake server saw, in order.
  List<http.Request> get requests => server.requests;

  /// The decoded bodies of every save (`PATCH`) of [noteId], in order.
  List<Map<String, Object?>> patches(String noteId) => [
    for (final r in requests)
      if (r.method == 'PATCH' && r.url.path == wi261Path('/notes/$noteId'))
        jsonDecode(r.body) as Map<String, Object?>,
  ];

  /// The `content_md` of every save of [noteId], in order.
  List<String> savedBodies(String noteId) => [
    for (final p in patches(noteId)) p['content_md']! as String,
  ];

  /// The decoded bodies of every create (`POST /notes`), in order.
  List<Map<String, Object?>> get creates => [
    for (final r in requests)
      if (r.method == 'POST' && r.url.path == wi261Path('/notes'))
        jsonDecode(r.body) as Map<String, Object?>,
  ];

  /// The index in [requests] of the first one [test] matches, or -1.
  int indexWhere(bool Function(http.Request r) test) =>
      requests.indexWhere(test);

  MobileSelection get selection => read(mobileSelectionProvider.notifier);

  /// The one editor field (Key `mobile-editor-field`) shown.
  Finder get field => find.descendant(
    of: shown(find.byKey(mobileEditorFieldKey)),
    matching: find.byType(TextField),
    matchRoot: true,
  );

  TextField fieldWidget(WidgetTester tester) {
    expect(field, findsOneWidget, reason: 'the editor field is shown');
    return tester.widget<TextField>(field);
  }

  /// The text the field shows.
  String fieldText(WidgetTester tester) =>
      tester.widget<EditableText>(_editable).controller.text;

  /// The field's selection.
  TextSelection fieldSelection(WidgetTester tester) =>
      tester.widget<EditableText>(_editable).controller.selection;

  /// Whether the field holds the keyboard focus.
  bool fieldFocused(WidgetTester tester) =>
      tester.widget<EditableText>(_editable).focusNode.hasFocus;

  Finder get _editable {
    expect(field, findsOneWidget, reason: 'the editor field is shown');
    return find.descendant(
      of: field,
      matching: find.byType(EditableText),
      matchRoot: true,
    );
  }

  /// Replaces the field's text with [text], as typing does, without moving
  /// the clock (no debounce fires).
  Future<void> type(WidgetTester tester, String text) async {
    final f = field;
    expect(f, findsOneWidget, reason: 'the editor field is shown');
    await tester.enterText(f, text);
    await tester.pump();
  }

  /// Moves the FakeClock by [by] and lets the requests it started land.
  Future<void> advance(WidgetTester tester, Duration by) async {
    clock.advance(by);
    await settleMobile(tester);
  }

  /// The iOS keyboard comes up (A1.1): a bottom view inset of 291.
  Future<void> keyboardUp(WidgetTester tester) async {
    tester.view.viewInsets = const FakeViewPadding(bottom: wi261KeyboardHeight);
    await settleMobile(tester);
  }

  /// The iOS keyboard goes down (A1.9): the bottom inset is 0 and the text
  /// field that had the keyboard loses the focus, as iOS closing the text
  /// input connection does (WI #308, ruling D9). A focus held by anything
  /// other than a text field stays.
  Future<void> keyboardDown(WidgetTester tester) async {
    tester.view.viewInsets = FakeViewPadding.zero;
    final primary = FocusManager.instance.primaryFocus;
    final textFields = [
      for (final e in find.byType(EditableText).evaluate())
        (e.widget as EditableText).focusNode,
    ];
    if (primary != null && textFields.contains(primary)) primary.unfocus();
    await settleMobile(tester);
  }

  /// An iPad hardware keyboard is attached (WI #308, Spec #299 Req 19): the
  /// view's bottom inset is 0 (the iOS shortcuts bar hidden) and the editor
  /// field keeps the focus, taking it when it does not have it.
  Future<void> hardwareKeyboard(WidgetTester tester) async {
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.showKeyboard(_editable);
    await settleMobile(tester);
  }

  /// Opens the topic note from the Topics tab and taps "Edit".
  Future<void> editTopic(WidgetTester tester) async {
    final tab = selection.selectTab(MobileTab.topics);
    await settleMobile(tester);
    await tab;
    final opened = selection.openFromList(wi261TopicNote);
    await settleMobile(tester);
    await opened;
    expect(find.byKey(readStandInKey(wi261TopicNote)), findsOneWidget);
    final edit = shown(find.text('Edit'));
    final scale = MediaQuery.textScalerOf(
      tester.element(find.byKey(readStandInKey(wi261TopicNote))),
    ).scale(1);
    if (scale < 2) {
      expect(edit, findsOneWidget, reason: 'Edit is shown below 200% text');
    }
    if (edit.evaluate().isEmpty) {
      // B1 hides the Edit button at 200% text (A7.2); the read view's own
      // body tap goes into edit through the same controller.
      final controller = MobileNoteController.maybeOf(
        tester.element(find.byKey(readStandInKey(wi261TopicNote))),
      );
      expect(controller, isNotNull, reason: 'the read view has a controller');
      controller!.edit();
    } else {
      await tester.tap(edit);
    }
    await settleMobile(tester);
  }

  /// The editor's save status.
  SaveStatus get status => read(editorControllerProvider).status;
}

/// Serves routes before the app pumps.
typedef Wi261Setup = void Function(Wi261Routes routes);

/// Pumps the Mobile app at [size] with "notes" open on "nas", the clock at
/// [clock] (2026-11-30 09:00 by default). Today's daily note
/// ([wi261TodayBody]) is served unless [todayNote] is false; the topic note
/// always is, and saves of both answer. [setup] adds routes before the
/// pump; [overrides] come after the rig's stand-ins.
Future<EditorRig> pumpEditorApp(
  WidgetTester tester, {
  MobileSize size = MobileSize.iPhone,
  bool todayNote = true,
  FakeClock? clock,
  double? textScale,
  Wi261Setup? setup,
  List<Override> overrides = const [],
  List<ProviderObserver> observers = const [],
}) async {
  final fakeClock = clock ?? FakeClock(DateTime(2026, 11, 30, 9));
  final server = mobileServer();
  final routes = Wi261Routes(server, fakeClock)
    ..serveDays({if (todayNote) wi261Today: wi261TodayNote});
  if (todayNote) {
    routes
      ..serveNote(
        wi261TodayNote,
        title: wi261Today,
        body: wi261TodayBody,
        role: 'daily',
      )
      ..serveSave(wi261TodayNote);
  }
  routes
    ..serveNote(
      wi261TopicNote,
      title: wi261TopicTitle,
      body: wi261TopicBody,
      role: 'topic',
    )
    ..serveSave(wi261TopicNote);
  setup?.call(routes);
  final mobile = await pumpMobileApp(
    tester,
    size: size,
    servers: [server],
    recents: const [mobileHomeRef],
    lastVault: mobileHomeRef,
    clock: fakeClock,
    textScale: textScale,
    overrides: [
      mobileReadViewSlotProvider.overrideWithValue(
        (noteId) => ReadViewStandIn(noteId: noteId),
      ),
      mobileSearchSlotProvider.overrideWithValue((_) => const SearchStandIn()),
      ...overrides,
    ],
    observers: observers,
  );
  return EditorRig(mobile);
}

/// Every piece of text under [finder] (RichText and EditableText), in tree
/// order, joined by single spaces.
String textUnder(WidgetTester tester, Finder finder) {
  final out = <String>[];
  void visit(Element el) {
    final w = el.widget;
    if (w is RichText) {
      out.add(w.text.toPlainText());
    } else if (w is EditableText) {
      out.add(w.controller.text);
      return;
    }
    el.visitChildren(visit);
  }

  for (final e in finder.evaluate()) {
    visit(e);
  }
  return out.join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// One run of text with its effective style (ancestor spans merged in).
typedef StyledRun = ({String text, TextStyle style});

/// The styled runs of [span], each child's style merged over its parent's.
List<StyledRun> styledRuns(InlineSpan span, [TextStyle? parent]) {
  final out = <StyledRun>[];
  void walk(InlineSpan s, TextStyle inherited) {
    final style = inherited.merge(s.style);
    if (s is TextSpan) {
      final text = s.text;
      if (text != null && text.isNotEmpty) out.add((text: text, style: style));
      for (final c in s.children ?? const <InlineSpan>[]) {
        walk(c, style);
      }
    }
  }

  walk(span, parent ?? const TextStyle());
  return out;
}

/// The styled runs of every RichText under [finder].
List<StyledRun> styledRunsUnder(WidgetTester tester, Finder finder) => [
  for (final rich in tester.widgetList<RichText>(
    find.descendant(of: finder, matching: find.byType(RichText)),
  ))
    ...styledRuns(rich.text),
];

/// The effective style of the character at [offset] of [runs]' text.
TextStyle styleAt(List<StyledRun> runs, int offset) {
  var at = 0;
  for (final r in runs) {
    if (offset < at + r.text.length) return r.style;
    at += r.text.length;
  }
  throw RangeError.index(offset, runs, 'offset');
}

/// The style of the first run under [finder] whose text contains [needle].
TextStyle runStyleContaining(
  WidgetTester tester,
  Finder finder,
  String needle,
) {
  final runs = styledRunsUnder(tester, finder);
  for (final r in runs) {
    if (r.text.contains(needle)) return r.style;
  }
  fail('no text run under the finder contains "$needle": $runs');
}

/// The effective style of the one Text, RichText or EditableText showing
/// exactly [text] under [scope].
TextStyle styleOfText(WidgetTester tester, Finder scope, String text) {
  final match = find.descendant(
    of: scope,
    matching: find.text(text, findRichText: true),
  );
  expect(match, findsWidgets, reason: 'text "$text" is shown');
  final w = tester.widget(match.first);
  if (w is EditableText) return w.style;
  final rich = w is RichText
      ? w
      : tester.widget<RichText>(
          find.descendant(
            of: match.first,
            matching: find.byType(RichText),
            matchRoot: true,
          ),
        );
  return rich.text.style!;
}

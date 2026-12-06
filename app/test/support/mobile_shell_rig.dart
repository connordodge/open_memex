// WI #258 (B1): the mobile shell rig, on top of A0's `mobile_pump.dart`.
// It pumps the Mobile app with the saved server "nas" and its vault "home"
// open, the note screen's read view and editor slots and the search slot
// filled with stand-ins (B3, B4 and B2 fill them for real), and the one
// `EditorController` replaced by a subclass that counts `loadNote` and
// `dispose`. Every mobile test that drives the shell adds this rig, never
// edits mobile_pump.dart.
import 'dart:async';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:open_memex_app/src/db.dart';
import 'package:open_memex_app/src/mobile/note/note_screen.dart';
import 'package:open_memex_app/src/mobile/shell/mobile_slots.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';

import 'fake_vault_server.dart';
import 'hosted_harness.dart';
import 'mobile_pump.dart';

/// Fixture notes of the vault "home" (the `notes` domain, served by
/// [mobileServer]): three plain notes and a daily note.
const shellNoteA = '01M5DQAYZ3WP7H0NXZZV9M2315';
const shellNoteATitle = 'Player Loop';
const shellNoteB = '01M5DQAYZ47QW55S90ZF0A56AH';
const shellNoteBTitle = 'Economy Design';
const shellNoteC = '01M5DQAYZ4YAPYMEDWXP8WCNGJ';
const shellNoteCTitle = 'Pacing Notes';

/// The daily note of 2026-10-18.
const shellDailyNote = '01M5DQAYZ4TAPTHDWE5PNWE4W5';

/// The robot Key of [tab]'s item, in the bottom tab bar or the iPad's tab
/// pill: `mobile-tab-<name>`.
Key mobileTabKey(MobileTab tab) => Key('mobile-tab-${tab.name}');

/// The tab labels, in tab-bar order (A1.9).
const mobileTabLabels = {
  MobileTab.today: 'Today',
  MobileTab.days: 'Days',
  MobileTab.topics: 'Topics',
  MobileTab.notes: 'Notes',
  MobileTab.tags: 'Tags',
  MobileTab.maps: 'Maps',
};

/// The Key of the read view stand-in for [noteId].
Key readStandInKey(String noteId) => ValueKey('wi258-read-$noteId');

/// The Key of the editor stand-in for [noteId].
Key editorStandInKey(String noteId) => ValueKey('wi258-edit-$noteId');

/// The Key of the editor stand-in's text field for [noteId].
Key editorFieldKey(String noteId) => ValueKey('wi258-edit-field-$noteId');

/// The Key of the search slot's stand-in.
const searchStandInKey = ValueKey('wi258-search');

/// Robot Keys the shell gives its controls (WI #258, pack 258 "Keys").
const mobileShellKey = Key('mobile-shell');
const mobileNavBarKey = Key('mobile-nav-bar');
const mobileNavBackKey = Key('mobile-nav-back');
const mobileSearchButtonKey = Key('mobile-search-button');
const mobileNavMoreKey = Key('mobile-nav-more');
const mobileVaultChipSlotKey = Key('mobile-vault-chip-slot');
const mobileSidebarToggleKey = Key('mobile-sidebar-toggle');
const mobileListColumnKey = Key('mobile-list-column');
const mobileNoteColumnKey = Key('mobile-note-column');
const mobileBannerUnreachableKey = Key('mobile-banner-unreachable');
const mobileBannerUnauthorizedKey = Key('mobile-banner-unauthorized');
const mobileBannerRetryKey = Key('mobile-banner-retry');
const mobileBannerUpdateTokenKey = Key('mobile-banner-update-token');

/// The shown (painted and hit-testable) widgets of [finder]: a tab's
/// stack that isn't selected may stay built but is never shown.
Finder shown(Finder finder) => finder.hitTestable();

/// Taps the one shown widget [finder] finds, then lets the app settle.
Future<void> tapShown(WidgetTester tester, Finder finder) async {
  final target = shown(finder);
  expect(target, findsOneWidget, reason: 'the control to tap is shown');
  await tester.tap(target);
  await settleMobile(tester);
}

/// The nav bar holding the shown search button.
Finder shownNavBar() => find.ancestor(
  of: shown(find.byKey(mobileSearchButtonKey)),
  matching: find.byKey(mobileNavBarKey),
);

/// The effective style of the one [Text] [text] finds (its RichText's
/// root span, default text style merged in).
TextStyle textStyleOf(WidgetTester tester, Finder text) {
  expect(text, findsOneWidget, reason: 'the text whose style is read');
  final rich = tester.widget<RichText>(
    find.descendant(of: text, matching: find.byType(RichText), matchRoot: true),
  );
  return rich.text.style!;
}

/// The colour painted behind [finder]: its nearest opaque ancestor fill
/// with every translucent fill between composited over it (`surface1`,
/// the app background, when none is opaque).
Color backgroundBehind(WidgetTester tester, Finder finder) {
  final layers = <Color>[];
  Color? base;
  tester.element(finder).visitAncestorElements((e) {
    final fill = _fillOf(e.widget);
    if (fill == null) return true;
    if (fill.a >= 1.0) {
      base = fill;
      return false;
    }
    layers.add(fill);
    return true;
  });
  var result = base ?? const Color(0xFF0B0E11);
  for (final c in layers.reversed) {
    result = Color.alphaBlend(c, result);
  }
  return result;
}

Color? _fillOf(Widget w) => switch (w) {
  DecoratedBox(decoration: BoxDecoration(:final color?)) => color,
  ColoredBox(:final color) => color,
  Material(:final type, :final color?) when type != MaterialType.transparency =>
    color,
  _ => null,
};

/// The WCAG contrast ratio of [fg] drawn over the opaque [bg].
double contrastRatio(Color fg, Color bg) {
  final l1 = Color.alphaBlend(fg, bg).computeLuminance();
  final l2 = bg.computeLuminance();
  return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05);
}

/// What the stand-ins and the counting editor controller saw.
class ShellSlotLog {
  /// Every `EditorController.loadNote` call, as the loaded note's id.
  final List<String?> loads = [];

  /// How many times the editor controller was disposed.
  int controllerDisposes = 0;

  /// How many editor stand-in States were created and disposed.
  int editorInits = 0;
  int editorDisposes = 0;

  /// The `onDone` the editor slot was last handed, per note.
  final Map<String, VoidCallback> onDone = {};
}

/// The one `EditorController`, counting [loadNote] and [dispose].
class CountingEditorController extends EditorController {
  CountingEditorController(super.ref, this.log);

  final ShellSlotLog log;

  @override
  void loadNote(Note? note) {
    log.loads.add(note?.id);
    super.loadNote(note);
  }

  @override
  void dispose() {
    log.controllerDisposes++;
    super.dispose();
  }
}

/// The read view slot's stand-in for `ReadView(noteId:)`: fills its space
/// with one unstyled line of body text. A transparent ColoredBox under the
/// text makes the whole area hit-testable, so `hitTestable()` finds it.
class ReadViewStandIn extends StatelessWidget {
  ReadViewStandIn({required this.noteId}) : super(key: readStandInKey(noteId));

  final String noteId;

  @override
  Widget build(BuildContext context) => SizedBox.expand(
    child: ColoredBox(
      color: const Color(0x00000000),
      child: Align(
        alignment: Alignment.topLeft,
        child: Text('Read view stand-in $noteId'),
      ),
    ),
  );
}

/// The editor slot's stand-in for `MobileEditor(noteId:, onDone:)`: a text
/// field over its own controller that hands each change to the one
/// `EditorController`, counting its State's creation and disposal.
class EditorStandIn extends ConsumerStatefulWidget {
  EditorStandIn({required this.noteId, required this.onDone, required this.log})
    : super(key: editorStandInKey(noteId));

  final String noteId;
  final VoidCallback onDone;
  final ShellSlotLog log;

  @override
  ConsumerState<EditorStandIn> createState() => _EditorStandInState();
}

class _EditorStandInState extends ConsumerState<EditorStandIn> {
  late final TextEditingController _text;

  @override
  void initState() {
    super.initState();
    widget.log.editorInits++;
    _text = TextEditingController(
      text: ref.read(editorControllerProvider).contentMd,
    );
  }

  @override
  void dispose() {
    widget.log.editorDisposes++;
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    widget.log.onDone[widget.noteId] = widget.onDone;
    return Material(
      type: MaterialType.transparency,
      child: SizedBox.expand(
        child: TextField(
          key: editorFieldKey(widget.noteId),
          controller: _text,
          maxLines: null,
          onChanged: (v) =>
              ref.read(editorControllerProvider.notifier).onContentChanged(v),
        ),
      ),
    );
  }
}

/// The search slot's stand-in.
class SearchStandIn extends StatelessWidget {
  const SearchStandIn() : super(key: searchStandInKey);

  @override
  Widget build(BuildContext context) =>
      const SizedBox.expand(child: Center(child: Text('Search stand-in')));
}

/// The overrides that fill the slots with stand-ins and count the editor
/// controller, recording into [log].
List<Override> shellSlotOverrides(ShellSlotLog log) => [
  editorControllerProvider.overrideWith(
    (ref) => CountingEditorController(ref, log),
  ),
  mobileReadViewSlotProvider.overrideWithValue(
    (noteId) => ReadViewStandIn(noteId: noteId),
  ),
  mobileEditorSlotProvider.overrideWithValue(
    (noteId, onDone) => EditorStandIn(noteId: noteId, onDone: onDone, log: log),
  ),
  mobileSearchSlotProvider.overrideWithValue((_) => const SearchStandIn()),
];

/// A pumped Mobile app with "home" open on "nas".
class ShellRig {
  ShellRig(this.mobile, this.log);

  final MobileRig mobile;
  final ShellSlotLog log;

  ProviderContainer get container => mobile.container;
  T read<T>(ProviderListenable<T> provider) => mobile.read(provider);

  HostedServerFixture get fixture => mobile.servers.single;
  FakeVaultServer get server => fixture.server;

  MobileSelection get selection => read(mobileSelectionProvider.notifier);
  MobileSelectionState get state => read(mobileSelectionProvider);

  /// Every request the fake server saw, in order.
  List<http.Request> get requests => server.requests;

  /// The `GET /vaults/<vault>/api/v1/notes/<noteId>` requests so far.
  int noteGets(String noteId) => requests
      .where(
        (r) =>
            r.method == 'GET' &&
            r.url.path == '/vaults/$mobileVaultName/api/v1/notes/$noteId',
      )
      .length;

  /// The index in [requests] of the first save (`PATCH`) of [noteId] at or
  /// after [from], or -1.
  int saveIndex(String noteId, {int from = 0}) => _indexWhere(
    (r) =>
        r.method == 'PATCH' &&
        r.url.path == '/vaults/$mobileVaultName/api/v1/notes/$noteId',
    from,
  );

  /// The index in [requests] of the first `GET` of [noteId] at or after
  /// [from], or -1.
  int getIndex(String noteId, {int from = 0}) => _indexWhere(
    (r) =>
        r.method == 'GET' &&
        r.url.path == '/vaults/$mobileVaultName/api/v1/notes/$noteId',
    from,
  );

  int _indexWhere(bool Function(http.Request) test, int from) {
    for (var i = from; i < requests.length; i++) {
      if (test(requests[i])) return i;
    }
    return -1;
  }

  /// The `GET /vaults/<vault>/api/v1/revision` requests so far.
  int get revisionGets => requests
      .where(
        (r) =>
            r.method == 'GET' &&
            r.url.path == '/vaults/$mobileVaultName/api/v1/revision',
      )
      .length;

  /// The server-level `GET /api/v1/info` requests (a probe) so far.
  int get serverProbes => requests
      .where((r) => r.method == 'GET' && r.url.path == '/api/v1/info')
      .length;

  /// Answers every save of [noteId] (version 2).
  void serveSave(String noteId) => fixture.serveSave(mobileVaultName, noteId);

  /// Types [text] into the one editor without saving: the debounce never
  /// fires, since the FakeClock only moves when a test advances it.
  void typeUnsaved(String text) =>
      read(editorControllerProvider.notifier).onContentChanged(text);

  /// Opens [noteId] through [MobileSelection.open] and lets it load.
  Future<void> open(WidgetTester tester, String noteId) async {
    unawaited(selection.open(noteId));
    await settleMobile(tester);
  }

  /// Selects [tab] through [MobileSelection.selectTab] and lets it load.
  Future<void> selectTab(WidgetTester tester, MobileTab tab) async {
    unawaited(selection.selectTab(tab));
    await settleMobile(tester);
  }

  /// Taps [tab]'s item in the tab bar (or the iPad's pill).
  Future<void> tapTab(WidgetTester tester, MobileTab tab) async {
    final item = shown(find.byKey(mobileTabKey(tab)));
    expect(item, findsOneWidget, reason: 'the ${tab.name} tab item is shown');
    await tester.tap(item);
    await settleMobile(tester);
  }

  /// Resizes the app's window live to [window] (the display stays).
  Future<void> resize(WidgetTester tester, Size window) async {
    tester.view.physicalSize = window;
    await settleMobile(tester);
  }
}

/// Pumps the Mobile app at [size] with "home" open on [server] ("nas" by
/// default) and the slots filled with stand-ins. [overrides] come after the
/// rig's own and win over them.
Future<ShellRig> pumpMobileShell(
  WidgetTester tester, {
  MobileSize size = MobileSize.iPhone,
  HostedServerFixture? server,
  double? textScale,
  AppLifecycleState lifecycle = AppLifecycleState.resumed,
  List<Override> overrides = const [],
  List<ProviderObserver> observers = const [],
}) async {
  final log = ShellSlotLog();
  final rig = await pumpMobileApp(
    tester,
    size: size,
    servers: [server ?? mobileServer()],
    recents: const [mobileHomeRef],
    lastVault: mobileHomeRef,
    textScale: textScale,
    lifecycle: lifecycle,
    dismissKeyboard: true,
    overrides: [...shellSlotOverrides(log), ...overrides],
    observers: observers,
  );
  return ShellRig(rig, log);
}

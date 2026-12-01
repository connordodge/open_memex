// WI #263 (B6, Spec #248 Req 44b, L26; pack 263 "Deleted elsewhere"; rulings
// D10, design-pack ruling: read-only while the notice shows): a note
// deleted on another device while it is open in the editor. When its save
// or a reload answers `not_found` the editor shows "This note was deleted
// on nas" with "Copy my text" and "Close"; the note's unsent text stays in
// A5's durable queue (`PendingSaveQueue`) until the person chooses, and
// the text is read-only meanwhile. Copy my text puts the whole local text
// on the clipboard and keeps the queue entry; Close removes the entry and
// closes the note.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/mobile/unsent_store.dart'
    show UnsentContents;
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_note_actions_rig.dart';
import '../../support/mobile_shell_rig.dart' show shown, tapShown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _notice = 'This note was deleted on $wi263ServerName';
const _typed = 'Feed it at ten.\nKeep the jar warm.\n';

/// "Sourdough starter" open in the editor from the Notes list.
Future<NoteActionsRig> _wi263Editing(WidgetTester tester) async {
  final rig = await pumpNoteActions(tester);
  await rig.openFromNotes(tester, wi263Sourdough);
  await rig.tapEdit(tester);
  expect(rig.field, findsOneWidget);
  return rig;
}

/// The note is deleted on the server, then the person types [_typed] and
/// the debounced save answers `not_found`.
Future<NoteActionsRig> _wi263SaveNotFound(WidgetTester tester) async {
  final rig = await _wi263Editing(tester);
  rig.server.deleteElsewhere(wi263Sourdough);
  await rig.type(tester, _typed);
  await rig.advance(tester);
  expect(rig.patches(wi263Sourdough), isNotEmpty, reason: 'the save went');
  return rig;
}

/// The text of every durable entry and draft of the note in [stored].
List<String> _storedTexts(UnsentContents stored, NoteActionsRig rig) => [
  for (final q in [...stored.entries, ...stored.drafts])
    if (q.save.noteId == wi263Sourdough) q.save.text,
];

/// Expects the notice with its two buttons.
void _expectNotice(WidgetTester tester) {
  final banner = shown(find.byKey(wi263DeletedBannerKey));
  expect(banner, findsOneWidget, reason: 'the deleted notice shows');
  expect(wi263TextUnder(tester, banner), _notice);
  final copy = shown(find.byKey(wi263DeletedCopyKey));
  final close = shown(find.byKey(wi263DeletedCloseKey));
  expect(copy, findsOneWidget);
  expect(close, findsOneWidget);
  expect(wi263TextUnder(tester, copy), 'Copy my text');
  expect(wi263TextUnder(tester, close), 'Close');
}

void main() {
  holdFontFetches();

  group('AC13 the deleted notice', () {
    testWidgets(
      'a save answering not found shows This note was deleted on nas with Copy my text and Close and keeps the text in the queue',
      (tester) async {
        final rig = await _wi263SaveNotFound(tester);

        _expectNotice(tester);
        final queued = rig.queued(wi263Sourdough);
        expect(queued, isNotNull, reason: 'the unsent text stays queued');
        expect(queued!.save.text, _typed);
        expect(
          rig.editable(tester).controller.text,
          _typed,
          reason: 'the unsent text stays in the field',
        );
        expect(rig.state.visibleNoteId, wi263Sourdough);
        // The danger banner of A4.5's pieces: dangerBg under the nav bar.
        final banner = shown(find.byKey(wi263DeletedBannerKey));
        expect(
          tester.getRect(banner).top,
          lessThan(tester.getRect(rig.field).top),
        );
        expect(tester.takeException(), isNull);
        // The queue keeps it across later frames and clock ticks.
        await rig.advance(tester, const Duration(seconds: 30));
        expect(rig.queued(wi263Sourdough)?.save.text, _typed);
        _expectNotice(tester);
      },
      variant: _ios,
    );

    testWidgets(
      'a queued edit whose retry answers not found shows the deleted notice and keeps the queue entry',
      (tester) async {
        final rig = await _wi263Editing(tester);
        await rig.goOffline(tester);
        await rig.type(tester, _typed);
        await rig.advance(tester);
        expect(
          rig.queued(wi263Sourdough)?.save.text,
          _typed,
          reason: 'queued while unreachable',
        );
        expect(find.byKey(wi263DeletedBannerKey), findsNothing);

        rig.server.deleteElsewhere(wi263Sourdough);
        await rig.goOnline(tester);
        await rig.advance(tester);

        _expectNotice(tester);
        expect(rig.queued(wi263Sourdough)?.save.text, _typed);
        expect(
          rig.server.notes.containsKey(wi263Sourdough),
          isFalse,
          reason: 'nothing recreates the note',
        );
        expect(rig.creates, isEmpty);
      },
      variant: _ios,
    );

    testWidgets('a reload answering not found shows the deleted notice', (
      tester,
    ) async {
      final rig = await _wi263Editing(tester);
      rig.server.deleteElsewhere(wi263Sourdough);

      await rig.backgroundAndResume(tester);

      _expectNotice(tester);
      expect(rig.editable(tester).controller.text, wi263SourdoughBody);
      expect(rig.state.visibleNoteId, wi263Sourdough);
    }, variant: _ios);

    testWidgets('while the deleted notice shows the note text is read only', (
      tester,
    ) async {
      final rig = await _wi263SaveNotFound(tester);
      _expectNotice(tester);

      expect(rig.editable(tester).readOnly, isTrue);
      final patches = rig.patches(wi263Sourdough).length;
      await rig.advance(tester, const Duration(seconds: 5));
      expect(
        rig.patches(wi263Sourdough),
        hasLength(patches),
        reason: 'nothing more is sent for a deleted note',
      );
    }, variant: _ios);

    testWidgets(
      'the deleted notice is a danger banner and its buttons are at least 44 pt with VoiceOver labels',
      (tester) async {
        await _wi263SaveNotFound(tester);
        final semantics = tester.ensureSemantics();
        _expectNotice(tester);
        final text = shown(find.text(_notice));
        expect(text, findsOneWidget);

        for (final label in ['Copy my text', 'Close']) {
          final node = wi263Button(tester, label);
          expect(node.rect.height, greaterThanOrEqualTo(44), reason: label);
          expect(node.rect.width, greaterThanOrEqualTo(44), reason: label);
        }
        expect(
          tester.getSemantics(text).getSemanticsData().label,
          contains(_notice),
        );
        // dangerBg fill behind the banner text (pack 263).
        final fills = <Color>[];
        tester.element(text).visitAncestorElements((e) {
          final w = e.widget;
          if (w is DecoratedBox && w.decoration is BoxDecoration) {
            final c = (w.decoration as BoxDecoration).color;
            if (c != null) fills.add(c);
          } else if (w is ColoredBox) {
            fills.add(w.color);
          } else if (w is Container && w.color != null) {
            fills.add(w.color!);
          } else if (w is Material &&
              w.type != MaterialType.transparency &&
              w.color != null) {
            fills.add(w.color!);
          }
          return fills.isEmpty;
        });
        expect(fills, isNotEmpty);
        expect(fills.first, OmColors.dangerBg);
        semantics.dispose();
      },
      variant: _ios,
    );
  });

  group('AC13 the unsent text stays durable', () {
    testWidgets(
      'a save answering not found leaves the typed text in the durable store and Copy my text keeps it there',
      (tester) async {
        final rig = await _wi263SaveNotFound(tester);

        final stored = await rig.stored(tester);
        expect(
          _storedTexts(stored, rig),
          contains(_typed),
          reason: 'a relaunch restores the unsent text',
        );
        expect([
          for (final e in stored.entries) e.save.noteId,
        ], contains(wi263Sourdough));

        final copied = wi263RecordClipboard(tester);
        await tapShown(tester, find.byKey(wi263DeletedCopyKey));
        expect(copied, [_typed]);

        final after = await rig.stored(tester);
        expect(_storedTexts(after, rig), contains(_typed));
        expect(
          [for (final e in after.entries) e.save.noteId],
          contains(wi263Sourdough),
          reason: 'Copy keeps the durable entry',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'a queued edit whose retry answers not found keeps the durable entry',
      (tester) async {
        final rig = await _wi263Editing(tester);
        await rig.goOffline(tester);
        await rig.type(tester, _typed);
        await rig.advance(tester);
        rig.server.deleteElsewhere(wi263Sourdough);
        await rig.goOnline(tester);
        await rig.advance(tester);
        _expectNotice(tester);

        final stored = await rig.stored(tester);

        expect(_storedTexts(stored, rig), contains(_typed));
        expect([
          for (final e in stored.entries) e.save.noteId,
        ], contains(wi263Sourdough));
      },
      variant: _ios,
    );

    testWidgets(
      'Close leaves neither a durable entry nor a draft of the note so a relaunch restores nothing',
      (tester) async {
        final rig = await _wi263SaveNotFound(tester);
        expect(
          _storedTexts(await rig.stored(tester), rig),
          contains(_typed),
          reason: 'before Close the text is durable',
        );

        await tapShown(tester, find.byKey(wi263DeletedCloseKey));
        await rig.advance(tester, const Duration(seconds: 30));

        final stored = await rig.stored(tester);
        expect(
          [for (final e in stored.entries) e.save.noteId],
          isNot(contains(wi263Sourdough)),
          reason: 'the entry is gone',
        );
        expect(
          [for (final d in stored.drafts) d.save.noteId],
          isNot(contains(wi263Sourdough)),
          reason: 'the write-ahead draft is gone',
        );
        expect(_storedTexts(stored, rig), isNot(contains(_typed)));
      },
      variant: _ios,
    );
  });

  group('AC14 Copy my text and Close', () {
    testWidgets(
      'Copy my text copies the whole local text and keeps the queue entry',
      (tester) async {
        final rig = await _wi263SaveNotFound(tester);
        final copied = wi263RecordClipboard(tester);

        await tapShown(tester, find.byKey(wi263DeletedCopyKey));

        expect(copied, [_typed]);
        expect(
          rig.queued(wi263Sourdough)?.save.text,
          _typed,
          reason: 'Copy keeps the entry',
        );
        _expectNotice(tester);
        expect(rig.state.visibleNoteId, wi263Sourdough);
      },
      variant: _ios,
    );

    testWidgets('Close removes the queue entry and closes the note', (
      tester,
    ) async {
      final rig = await _wi263SaveNotFound(tester);
      final copied = wi263RecordClipboard(tester);

      await tapShown(tester, find.byKey(wi263DeletedCloseKey));

      expect(rig.queued(wi263Sourdough), isNull, reason: 'entry removed');
      expect(rig.state.visibleNoteId, isNot(wi263Sourdough));
      expect(rig.state.stackOf(MobileTab.notes), isEmpty);
      expect(find.byKey(wi263DeletedBannerKey), findsNothing);
      expect(rig.field, findsNothing);
      expect(copied, isEmpty, reason: 'Close copies nothing');
      expect(rig.creates, isEmpty);
      // Nothing comes back later.
      await rig.advance(tester, const Duration(seconds: 30));
      expect(rig.queued(wi263Sourdough), isNull);
      expect(rig.server.notes.containsKey(wi263Sourdough), isFalse);
    }, variant: _ios);
  });
}

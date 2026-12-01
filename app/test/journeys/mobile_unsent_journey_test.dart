// WI #255 (A6, Spec #248 Req 46a, 47, D10, D11, D15): the offline journeys
// J3, J4 and J5, driven by a robot through the Mobile app's Today editor
// (B4) over A5's durable store. "Kill" pumps a new ProviderContainer over
// the same store folder without disposing the old one (a real kill runs no
// dispose hook); the relaunch restores the queue before the app pumps, as
// main()'s mobile arm does. A resume re-probes the server (D15) and the
// retry driver's pass sends what was queued.
//
// - J3: with the server unreachable, edit Today ("Not saved to nas yet"),
//   kill, relaunch, bring the server back and resume: saved, label gone.
// - J4: kill while a save is in flight, relaunch, resume: saved once.
// - J5: cold launch offline and type in Today while the server's daily note
//   gains an agent block; the server comes back: the saved note holds both.
// - AC16: kill while a queued photo's upload is in flight, relaunch, resume:
//   the photo uploads once and the text that references it saves after it
//   (only a real iOS kill of an HTTP body needs a device).
//
// FakeVaultServers behind mobile_pump's router, FakeClock (debounce and poll
// ticks), FakeAppLifecycle; widgets found by Key. Invented values only:
// server "nas" at 100.101.102.103, vault "notes".
import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/mobile_app.dart';
import 'package:open_memex_app/src/mobile/note/note_screen.dart';
import 'package:open_memex_app/src/mobile/shell/mobile_slots.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/mobile/unsent_store.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../support/fake_clock.dart';
import '../support/fake_vault_server.dart';
import '../support/font_fetch_hold.dart';
import '../support/hosted_harness.dart';
import '../support/mobile_editor_rig.dart';
import '../support/mobile_pump.dart';
import '../support/mobile_shell_rig.dart' show ReadViewStandIn, SearchStandIn;
import '../support/wi255_content_address.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _debounce = Duration(milliseconds: 500);

/// The pill a save that couldn't reach "nas" shows (pack 254).
const _notSaved = 'Not saved to nas yet';

/// Today's body saved with person text [person] (its Topics footer kept).
String _todaySaved(String person) =>
    '$person<!-- memex:topics -->\n[[Garden plan~about]]\n';

/// The FakeClock start of every launch: 2026-11-30 09:00.
DateTime get _start => DateTime(2026, 11, 30, 9);

/// How many times [needle] occurs in [hay].
int _count(String hay, String needle) {
  var n = 0;
  for (var i = hay.indexOf(needle); i >= 0; i = hay.indexOf(needle, i + 1)) {
    n++;
  }
  return n;
}

/// One launch of the Mobile app over [nas] and the durable [store] (one
/// in-memory store outlives every launch, as the queue files do; A5 pins
/// the file store itself): a new container on a new FakeClock at [_start],
/// its queue restored from [store] before the app pumps (main's load
/// order), then the app pumped
/// in place of whatever ran before (the old container is left alive: a
/// kill runs no dispose hook).
Future<EditorRig> _launch(
  WidgetTester tester,
  HostedServerFixture nas,
  UnsentStore store,
) async {
  final mobile = (await tester.runAsync(() async {
    final m = await mobileContainer(
      servers: [nas],
      recents: const [mobileHomeRef],
      lastVault: mobileHomeRef,
      clock: FakeClock(_start),
      overrides: [
        unsentStoreProvider.overrideWithValue(store),
        mobileReadViewSlotProvider.overrideWithValue(
          (noteId) => ReadViewStandIn(noteId: noteId),
        ),
        mobileSearchSlotProvider.overrideWithValue(
          (_) => const SearchStandIn(),
        ),
      ],
    );
    await m.container.read(pendingSaveQueueProvider.notifier).restore();
    return m;
  }))!;
  tester.view.display.devicePixelRatio = 1.0;
  tester.view.display.size = MobileSize.iPhone.display;
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = MobileSize.iPhone.window;
  addTearDown(tester.view.reset);
  addTearDown(tester.view.display.reset);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      // A new launch is a new app: nothing of the old tree is kept.
      key: ObjectKey(mobile.container),
      container: mobile.container,
      child: const MobileApp(),
    ),
  );
  await settleMobile(tester);
  return EditorRig(mobile);
}

/// The app goes to the background (its store writes land) and comes back.
Future<void> _pause(WidgetTester tester, EditorRig app) async {
  app.mobile.lifecycle.pause();
  await settleMobile(tester);
  final flushed = app.read(pendingSaveQueueProvider.notifier).flush();
  await settleMobile(tester);
  await flushed;
}

Future<void> _resume(WidgetTester tester, EditorRig app) async {
  app.mobile.lifecycle.resume();
  await settleMobile(tester);
  await settleMobile(tester);
}

/// The saves (`PATCH`) of [noteId] the server saw from index [from] on.
List<http.Request> _patchesSince(EditorRig app, String noteId, int from) => [
  for (final r in app.requests.skip(from))
    if (r.method == 'PATCH' && r.url.path == wi261Path('/notes/$noteId')) r,
];

String _bodyOf(http.Request r) =>
    (jsonDecode(r.body) as Map<String, Object?>)['content_md']! as String;

/// The index of the first probe (`GET /api/v1/info`) from [from] on, or -1.
int _probeSince(EditorRig app, int from) {
  final i = app.requests
      .skip(from)
      .toList()
      .indexWhere((r) => r.method == 'GET' && r.url.path == '/api/v1/info');
  return i < 0 ? -1 : from + i;
}

/// Serves Today's daily note, its day and its saves on [nas].
void _serveToday(HostedServerFixture nas, FakeClock clock) {
  Wi261Routes(nas, clock)
    ..serveDays({wi261Today: wi261TodayNote})
    ..serveNote(
      wi261TodayNote,
      title: wi261Today,
      body: wi261TodayBody,
      role: 'daily',
    )
    ..serveSave(wi261TodayNote);
}

void main() {
  holdFontFetches();

  group('AC13 J3 unsent edit survives a kill', () {
    testWidgets(
      'J3 an edit made while nas is unreachable survives a kill and saves on resume once nas is back',
      (tester) async {
        final store = InMemoryUnsentStore();
        final nas = mobileServer();
        _serveToday(nas, FakeClock(_start));
        final first = await _launch(tester, nas, store);
        expect(first.fieldText(tester), wi261TodayPerson);

        nas.server.failure = FakeServerFailure.refused;
        final typed = '${wi261TodayPerson}Planted garlic\n';
        await first.type(tester, typed);
        await first.advance(tester, _debounce);

        final pill = find.byKey(mobileSavePillKey);
        expect(pill, findsOneWidget);
        expect(textUnder(tester, pill), _notSaved);
        expect(first.read(pendingSaveQueueProvider), hasLength(1));
        await _pause(tester, first);

        // Kill, then relaunch while nas is still unreachable.
        final second = await _launch(tester, nas, store);
        expect(second.read(currentVaultProvider), mobileHomeRef);
        expect(
          [for (final q in second.read(pendingSaveQueueProvider)) q.save.text],
          [_todaySaved(typed)],
          reason: 'the relaunch restored the queued text',
        );
        await _pause(tester, second);

        nas.server.failure = null;
        final from = nas.server.requests.length;
        await _resume(tester, second);

        final probe = _probeSince(second, from);
        final saves = _patchesSince(second, wi261TodayNote, from);
        expect(probe, greaterThanOrEqualTo(0), reason: 'resume re-probes');
        expect(saves, hasLength(1));
        expect(_bodyOf(saves.single), _todaySaved(typed));
        expect(second.requests.indexOf(saves.single), greaterThan(probe));
        expect(second.read(pendingSaveQueueProvider), isEmpty);
        expect(find.byKey(mobileSavePillKey), findsNothing);
        expect(find.text(_notSaved, findRichText: true), findsNothing);
        expect(
          second.read(hostedConnectionStatusProvider(fakeServerId)),
          HostedConnectionStatus.connected,
        );
      },
      variant: _ios,
    );
  });

  group('AC14 J4 kill during a save', () {
    testWidgets(
      'J4 a save in flight when the app is killed is saved exactly once after the relaunch',
      (tester) async {
        final store = InMemoryUnsentStore();
        final nas = mobileServer();
        _serveToday(nas, FakeClock(_start));
        final first = await _launch(tester, nas, store);

        // The save goes out and its answer never comes back.
        final held = <http.Request>[];
        nas.server.onRequest = (r) {
          if (r.method != 'PATCH') return null;
          held.add(r);
          return Completer<http.Response>().future;
        };
        final typed = '${wi261TodayPerson}Planted garlic\n';
        await first.type(tester, typed);
        await first.advance(tester, _debounce);
        expect(held, hasLength(1), reason: 'the save is in flight');
        await _pause(tester, first);

        // Kill; the in-flight request dies with the app. Relaunch while the
        // network is down.
        nas.server.onRequest = null;
        nas.server.failure = FakeServerFailure.refused;
        final second = await _launch(tester, nas, store);
        expect(
          [for (final q in second.read(pendingSaveQueueProvider)) q.save.text],
          [_todaySaved(typed)],
          reason: 'the write-ahead draft came back as an entry',
        );
        await _pause(tester, second);

        nas.server.failure = null;
        final from = nas.server.requests.length;
        await _resume(tester, second);
        // More triggers: another resume and a poll tick.
        await _pause(tester, second);
        await _resume(tester, second);
        await second.advance(tester, const Duration(seconds: 2));

        expect(_probeSince(second, from), greaterThanOrEqualTo(0));
        final saves = _patchesSince(second, wi261TodayNote, from);
        expect(saves, hasLength(1), reason: 'saved exactly once');
        expect(_bodyOf(saves.single), _todaySaved(typed));
        expect(second.read(pendingSaveQueueProvider), isEmpty);
        expect(find.byKey(mobileSavePillKey), findsNothing);
      },
      variant: _ios,
    );
  });

  group('AC15 J5 offline cold launch merges with the agent', () {
    testWidgets(
      'J5 Today typed after an offline cold launch saves with the agent block the server gained meanwhile',
      (tester) async {
        const created = '01M6A6J5DY0000000000000A66';
        const agent = 'Agent note: the bulbs shipped today.';
        const typedLine = 'Called the nursery about the bulbs';
        final store = InMemoryUnsentStore();
        final nas = mobileServer();
        final clock = FakeClock(_start);
        Wi261Routes(nas, clock).serveDays({});
        nas.server.failure = FakeServerFailure.refused;

        final app = await _launch(tester, nas, store);
        expect(app.read(currentVaultProvider), mobileHomeRef);
        expect(app.field, findsOneWidget, reason: 'Today is typeable offline');
        await app.type(tester, '$typedLine\n');
        await app.advance(tester, _debounce);
        expect(find.byKey(mobileSavePillKey), findsOneWidget);
        expect(app.read(pendingSaveQueueProvider), hasLength(1));

        // Meanwhile an agent writes today's daily note on the server.
        final routes = Wi261Routes(nas, clock)
          ..serveDays({wi261Today: created})
          ..serveNote(
            created,
            title: wi261Today,
            body: '$agent\n<!-- memex:topics -->\n',
            role: 'daily',
          )
          ..serveSave(created, version: 2);
        routes.server.route(
          'POST',
          wi261Path('/notes'),
          status: 409,
          json: {
            'error': {
              'code': 'daily_note_exists',
              'date': wi261Today,
              'existing_id': created,
              'message':
                  'a daily note for $wi261Today already exists: $created',
            },
          },
        );
        await _pause(tester, app);

        nas.server.failure = null;
        final from = nas.server.requests.length;
        await _resume(tester, app);

        expect(_probeSince(app, from), greaterThanOrEqualTo(0));
        final saves = _patchesSince(app, created, from);
        expect(saves, isNotEmpty, reason: 'the typed text was saved');
        final saved = _bodyOf(saves.last);
        expect(_count(saved, agent), 1, reason: saved);
        expect(_count(saved, typedLine), 1, reason: saved);
        expect(app.read(pendingSaveQueueProvider), isEmpty);
        expect(find.byKey(mobileSavePillKey), findsNothing);
      },
      variant: _ios,
    );
  });

  group('AC16 kill during a photo upload', () {
    testWidgets(
      'a photo upload in flight when the app is killed uploads once after the relaunch and the text that references it saves after it',
      (tester) async {
        const other = '01M6A6PHOTO000000000000A67';
        final store = InMemoryUnsentStore();
        final nas = mobileServer();
        _serveToday(nas, FakeClock(_start));
        nas.server.serveAttachments(mobileVaultName);
        nas.serveSave(mobileVaultName, other, version: 5);
        final first = await _launch(tester, nas, store);
        final typed = '- [ ] Starter at 9am\n${wi255Photo.markdown}\n';
        final queue = first.read(pendingSaveQueueProvider.notifier);
        await tester.runAsync(
          () => queue.putPhoto(
            vault: mobileHomeRef,
            name: wi255Photo.name,
            sha256: wi255Photo.sha256,
            bytes: wi255Photo.bytes,
          ),
        );
        queue.put(
          vault: mobileHomeRef,
          noteId: other,
          title: 'Starter',
          text: typed,
          baseVersion: 4,
          now: _start,
          serverName: fakeServerName,
        );

        // The resume's pass starts the upload and its answer never comes.
        final held = <http.Request>[];
        nas.server.onRequest = (r) {
          if (r.method != 'POST' || !r.url.path.endsWith('/attachments')) {
            return null;
          }
          held.add(r);
          return Completer<http.Response>().future;
        };
        await _pause(tester, first);
        await _resume(tester, first);
        expect(held, hasLength(1), reason: 'the upload is in flight');
        expect(_patchesSince(first, other, 0), isEmpty);
        await _pause(tester, first);

        // Kill; relaunch while the network is down: the photo and its text
        // came back from the store.
        nas.server.onRequest = null;
        nas.server.failure = FakeServerFailure.refused;
        final second = await _launch(tester, nas, store);
        expect(
          second
              .read(pendingSaveQueueProvider.notifier)
              .photos
              .map((p) => p.sha256),
          [wi255Photo.sha256],
        );
        expect(
          [for (final q in second.read(pendingSaveQueueProvider)) q.save.text],
          [typed],
        );
        await _pause(tester, second);

        nas.server.failure = null;
        final from = nas.server.requests.length;
        await _resume(tester, second);

        final uploads = [
          for (final r in second.requests.skip(from))
            if (r.method == 'POST' && r.url.path.endsWith('/attachments')) r,
        ];
        final saves = _patchesSince(second, other, from);
        expect(uploads, hasLength(1), reason: 'uploaded exactly once');
        expect(saves, hasLength(1));
        expect(_bodyOf(saves.single), typed);
        expect(
          second.requests.indexOf(saves.single),
          greaterThan(second.requests.indexOf(uploads.single)),
          reason: 'the text goes after its photo',
        );
        expect(
          nas.server.storedAttachment(mobileVaultName, wi255Photo.path),
          wi255Photo.bytes,
        );
        expect(second.read(pendingSaveQueueProvider.notifier).photos, isEmpty);
        expect(second.read(pendingSaveQueueProvider), isEmpty);
      },
      variant: _ios,
    );
  });
}

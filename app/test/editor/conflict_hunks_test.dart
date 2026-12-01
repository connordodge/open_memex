// WI #264 (Spec #248 Req 45, D12) part 1: the conflict hunks a non-daily
// overlap reports. `mergeNonDaily` on an overlap returns `NonDailyOverlap`
// whose `hunks` list every conflicting place in note order: whole lines of
// the local text ("yours") and of the server text ("theirs"), with 0-based
// line ranges (end exclusive) into each body. The merge works on the person
// section, which starts each body, so the ranges index the body's lines.
//
// A conflicting place covers every base line either side changed there: when
// the local and the server changes overlap only in part, the hunk spans both
// (each side's lines over the same stretch of the base), so no changed line
// is cut off.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/editor/conflict_merge.dart';

const _footer = '<!-- memex:topics -->\n[[Garden~about]]\n';
const _footerMore =
    '<!-- memex:topics -->\n[[Garden~about]]\n[[Seeds~about]]\n';

typedef _HunkView = ({
  int localStart,
  int localEnd,
  int serverStart,
  int serverEnd,
  String yours,
  String theirs,
});

_HunkView _view(ConflictHunk h) => (
  localStart: h.localStart,
  localEnd: h.localEnd,
  serverStart: h.serverStart,
  serverEnd: h.serverEnd,
  yours: h.yours,
  theirs: h.theirs,
);

/// [text]'s lines, each with its newline (the last without one when [text]
/// does not end with one).
List<String> _lines(String text) {
  final out = <String>[];
  var start = 0;
  while (start < text.length) {
    final nl = text.indexOf('\n', start);
    final end = nl < 0 ? text.length : nl + 1;
    out.add(text.substring(start, end));
    start = end;
  }
  return out;
}

/// The hunks of the overlap of [local] and [server] against [base], failing
/// the test when they merge. Each hunk's text must be its range's lines.
List<ConflictHunk> _hunks(String base, String local, String server) {
  final result = mergeNonDaily(base: base, local: local, server: server);
  expect(result, isA<NonDailyOverlap>(), reason: 'expected an overlap');
  final hunks = (result as NonDailyOverlap).hunks;
  final localLines = _lines(local);
  final serverLines = _lines(server);
  for (final h in hunks) {
    expect(
      localLines.sublist(h.localStart, h.localEnd).join(),
      h.yours,
      reason: 'yours is the local lines of its range',
    );
    expect(
      serverLines.sublist(h.serverStart, h.serverEnd).join(),
      h.theirs,
      reason: 'theirs is the server lines of its range',
    );
  }
  return hunks;
}

void main() {
  group('mergeNonDaily reports each conflicting place (AC 1)', () {
    test('a line changed on both sides is one hunk with both full lines', () {
      final hunks = _hunks(
        'Alpha\nBravo\nCharlie\n',
        'Alpha\nBravo mine\nCharlie\n',
        'Alpha\nBravo theirs\nCharlie\n',
      );
      expect(hunks.map(_view), [
        (
          localStart: 1,
          localEnd: 2,
          serverStart: 1,
          serverEnd: 2,
          yours: 'Bravo mine\n',
          theirs: 'Bravo theirs\n',
        ),
      ]);
    });

    test('two separate conflicting places are two hunks in note order with ranges in each body', () {
      // The local side also inserts a line at the top (so its line numbers
      // run one ahead of the server's), and the server also changes Delta
      // alone: neither is a conflicting place.
      final hunks = _hunks(
        'Alpha\nBravo\nCharlie\nDelta\nEcho\nFoxtrot\nGolf\n',
        'Seed list\nAlpha\nBravo mine\nCharlie\nDelta\nEcho\nFoxtrot mine\nGolf\n',
        'Alpha\nBravo theirs\nCharlie\nDelta theirs\nEcho\nFoxtrot theirs\nGolf\n',
      );
      expect(hunks.map(_view), [
        (
          localStart: 2,
          localEnd: 3,
          serverStart: 1,
          serverEnd: 2,
          yours: 'Bravo mine\n',
          theirs: 'Bravo theirs\n',
        ),
        (
          localStart: 6,
          localEnd: 7,
          serverStart: 5,
          serverEnd: 6,
          yours: 'Foxtrot mine\n',
          theirs: 'Foxtrot theirs\n',
        ),
      ]);
    });

    test('a three line hunk changed on both sides is reported whole', () {
      final hunks = _hunks(
        'Alpha\nBravo\nCharlie\nDelta\nEcho\n',
        'Alpha\nBravo mine\nCharlie mine\nDelta mine\nEcho\n',
        'Alpha\nBravo theirs\nCharlie theirs\nDelta theirs\nEcho\n',
      );
      expect(hunks.map(_view), [
        (
          localStart: 1,
          localEnd: 4,
          serverStart: 1,
          serverEnd: 4,
          yours: 'Bravo mine\nCharlie mine\nDelta mine\n',
          theirs: 'Bravo theirs\nCharlie theirs\nDelta theirs\n',
        ),
      ]);
    });

    test('a three line local hunk against a two line server change is reported whole on both sides', () {
      final hunks = _hunks(
        'Alpha\nBravo\nCharlie\nDelta\nEcho\n',
        'Alpha\nBravo mine\nCharlie mine\nDelta mine\nEcho\n',
        'Alpha\nPlanting theirs\nWatering theirs\nEcho\n',
      );
      expect(hunks.map(_view), [
        (
          localStart: 1,
          localEnd: 4,
          serverStart: 1,
          serverEnd: 3,
          yours: 'Bravo mine\nCharlie mine\nDelta mine\n',
          theirs: 'Planting theirs\nWatering theirs\n',
        ),
      ]);
    });

    test('changes that overlap in part form one hunk spanning every line either side changed', () {
      // Local changes Bravo and Charlie; the server changes Charlie and
      // Delta. The conflicting place is Bravo to Delta on both sides.
      final hunks = _hunks(
        'Alpha\nBravo\nCharlie\nDelta\nEcho\n',
        'Alpha\nBravo mine\nCharlie mine\nDelta\nEcho\n',
        'Alpha\nBravo\nCharlie theirs\nDelta theirs\nEcho\n',
      );
      expect(hunks.map(_view), [
        (
          localStart: 1,
          localEnd: 4,
          serverStart: 1,
          serverEnd: 4,
          yours: 'Bravo mine\nCharlie mine\nDelta\n',
          theirs: 'Bravo\nCharlie theirs\nDelta theirs\n',
        ),
      ]);
    });

    test('different insertions into the same gap are one hunk of the inserted lines', () {
      final hunks = _hunks(
        'Alpha\nBravo\n',
        'Alpha\nMine one\nMine two\nBravo\n',
        'Alpha\nTheirs\nBravo\n',
      );
      expect(hunks.map(_view), [
        (
          localStart: 1,
          localEnd: 3,
          serverStart: 1,
          serverEnd: 2,
          yours: 'Mine one\nMine two\n',
          theirs: 'Theirs\n',
        ),
      ]);
    });

    test('a line deleted locally and changed on the server is a hunk with empty yours', () {
      final hunks = _hunks(
        'Alpha\nBravo\nCharlie\n',
        'Alpha\nCharlie\n',
        'Alpha\nBravo theirs\nCharlie\n',
      );
      expect(hunks.map(_view), [
        (
          localStart: 1,
          localEnd: 1,
          serverStart: 1,
          serverEnd: 2,
          yours: '',
          theirs: 'Bravo theirs\n',
        ),
      ]);
    });

    test(
      'the same change made on both sides is not a hunk beside a real conflict',
      () {
        final hunks = _hunks(
          'Alpha\nBravo\nCharlie\n',
          'Alpha both\nBravo\nCharlie mine\n',
          'Alpha both\nBravo\nCharlie theirs\n',
        );
        expect(hunks.map(_view), [
          (
            localStart: 2,
            localEnd: 3,
            serverStart: 2,
            serverEnd: 3,
            yours: 'Charlie mine\n',
            theirs: 'Charlie theirs\n',
          ),
        ]);
      },
    );

    test(
      'a conflict above the note footer leaves the footer out of the hunk',
      () {
        final hunks = _hunks(
          'Alpha\nBravo\n$_footer',
          'Alpha\nBravo mine\n$_footer',
          'Alpha\nBravo theirs\n$_footerMore',
        );
        expect(hunks.map(_view), [
          (
            localStart: 1,
            localEnd: 2,
            serverStart: 1,
            serverEnd: 2,
            yours: 'Bravo mine\n',
            theirs: 'Bravo theirs\n',
          ),
        ]);
      },
    );

    test('a conflicting last line without a newline is reported whole', () {
      final hunks = _hunks(
        'Alpha\nBravo',
        'Alpha\nBravo mine',
        'Alpha\nBravo theirs',
      );
      expect(hunks.map(_view), [
        (
          localStart: 1,
          localEnd: 2,
          serverStart: 1,
          serverEnd: 2,
          yours: 'Bravo mine',
          theirs: 'Bravo theirs',
        ),
      ]);
    });

    test('changes on different lines still merge with no hunks', () {
      final result = mergeNonDaily(
        base: 'Alpha\nBravo\nCharlie\n',
        local: 'Alpha mine\nBravo\nCharlie\n',
        server: 'Alpha\nBravo\nCharlie theirs\n',
      );
      expect(result, isA<NonDailyMerged>());
      expect(
        (result as NonDailyMerged).text,
        'Alpha mine\nBravo\nCharlie theirs\n',
      );
    });
  });

  group('hunk ranges stay true past earlier changes (AC 1)', () {
    const base6 = 'L0\nL1\nL2\nL3\nL4\nL5\n';
    for (final (name, base, local, server, expected)
        in <(String, String, String, String, List<_HunkView>)>[
          (
            'a line the server inserted above a conflict moves only the server range',
            'A\nB\nC\n',
            'A\nB mine\nC\n',
            'Top\nA\nB theirs\nC\n',
            [
              (
                localStart: 1,
                localEnd: 2,
                serverStart: 2,
                serverEnd: 3,
                yours: 'B mine\n',
                theirs: 'B theirs\n',
              ),
            ],
          ),
          (
            'a first hunk that grows each side by a different amount moves the ranges of the next hunk by those amounts',
            'A\nB\nC\nD\nE\nF\n',
            'A\nB1\nB2\nB3\nC\nD\nE mine\nF\n',
            'A\nBs1\nBs2\nC\nD\nE theirs\nF\n',
            [
              (
                localStart: 1,
                localEnd: 4,
                serverStart: 1,
                serverEnd: 3,
                yours: 'B1\nB2\nB3\n',
                theirs: 'Bs1\nBs2\n',
              ),
              (
                localStart: 6,
                localEnd: 7,
                serverStart: 5,
                serverEnd: 6,
                yours: 'E mine\n',
                theirs: 'E theirs\n',
              ),
            ],
          ),
          (
            'a later local change inside the lines the server changed extends the hunk over its lines',
            base6,
            'L0\nM1\nL2\nM2\nL5\n',
            'L0\nS\nL4\nL5\n',
            [
              (
                localStart: 1,
                localEnd: 4,
                serverStart: 1,
                serverEnd: 3,
                yours: 'M1\nL2\nM2\n',
                theirs: 'S\nL4\n',
              ),
            ],
          ),
          (
            'a later server change inside the lines the local text changed extends the hunk over its lines',
            base6,
            'L0\nS\nL4\nL5\n',
            'L0\nM1\nL2\nM2\nL5\n',
            [
              (
                localStart: 1,
                localEnd: 3,
                serverStart: 1,
                serverEnd: 4,
                yours: 'S\nL4\n',
                theirs: 'M1\nL2\nM2\n',
              ),
            ],
          ),
          (
            'a local change that starts where the server change ends is not part of the hunk',
            base6,
            'L0\nM1\nL2\nL3\nM4\nL5\n',
            'L0\nS\nL4\nL5\n',
            [
              (
                localStart: 1,
                localEnd: 4,
                serverStart: 1,
                serverEnd: 2,
                yours: 'M1\nL2\nL3\n',
                theirs: 'S\n',
              ),
            ],
          ),
          (
            'a server change that starts where the local change ends is not part of the hunk',
            base6,
            'L0\nS\nL4\nL5\n',
            'L0\nM1\nL2\nL3\nM4\nL5\n',
            [
              (
                localStart: 1,
                localEnd: 2,
                serverStart: 1,
                serverEnd: 4,
                yours: 'S\n',
                theirs: 'M1\nL2\nL3\n',
              ),
            ],
          ),
          (
            'a server change that starts first and a local change that starts inside it form one hunk from the earlier start',
            'Alpha\nBravo\nCharlie\nDelta\nEcho\n',
            'Alpha\nBravo\nCharlie mine\nDelta mine\nEcho\n',
            'Alpha\nBravo theirs\nCharlie theirs\nDelta\nEcho\n',
            [
              (
                localStart: 1,
                localEnd: 4,
                serverStart: 1,
                serverEnd: 4,
                yours: 'Bravo\nCharlie mine\nDelta mine\n',
                theirs: 'Bravo theirs\nCharlie theirs\nDelta\n',
              ),
            ],
          ),
          (
            'a second local change wholly inside a server change keeps the hunk as long as the server change',
            base6,
            'L0\nM1\nL2\nM3\nL4\nL5\n',
            'L0\nS\nL5\n',
            [
              (
                localStart: 1,
                localEnd: 5,
                serverStart: 1,
                serverEnd: 2,
                yours: 'M1\nL2\nM3\nL4\n',
                theirs: 'S\n',
              ),
            ],
          ),
          (
            'a second server change wholly inside a local change keeps the hunk as long as the local change',
            base6,
            'L0\nS\nL5\n',
            'L0\nM1\nL2\nM3\nL4\nL5\n',
            [
              (
                localStart: 1,
                localEnd: 2,
                serverStart: 1,
                serverEnd: 5,
                yours: 'S\n',
                theirs: 'M1\nL2\nM3\nL4\n',
              ),
            ],
          ),
          (
            'a change both sides made alike above a conflict moves both ranges',
            'A\nB\nC\nD\n',
            'A1\nA2\nB\nC\nD mine\n',
            'A1\nA2\nB\nC\nD theirs\n',
            [
              (
                localStart: 4,
                localEnd: 5,
                serverStart: 4,
                serverEnd: 5,
                yours: 'D mine\n',
                theirs: 'D theirs\n',
              ),
            ],
          ),
        ]) {
      test(name, () {
        expect(_hunks(base, local, server).map(_view), expected);
      });
    }
  });

  group('NonDailyOverlap stays source compatible (AC 2)', () {
    test('a const NonDailyOverlap with no arguments has no hunks', () {
      const overlap = NonDailyOverlap();
      expect(overlap.hunks, isEmpty);
    });

    test(
      'a NonDailyOverlap built at run time keeps the hunks it was given',
      () {
        final line = 'Bravo ${DateTime(2026, 11, 30).day}\n';
        final hunk = ConflictHunk(
          localStart: line.length,
          localEnd: line.length + 1,
          serverStart: 1,
          serverEnd: 2,
          yours: line,
          theirs: 'Bravo theirs\n',
        );
        final overlap = NonDailyOverlap(hunks: [hunk]);
        expect(overlap.hunks.map(_view), [
          (
            localStart: 9,
            localEnd: 10,
            serverStart: 1,
            serverEnd: 2,
            yours: 'Bravo 30\n',
            theirs: 'Bravo theirs\n',
          ),
        ]);
      },
    );
  });
}

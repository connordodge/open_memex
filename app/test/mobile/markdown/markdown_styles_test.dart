// WI #301 (Spec #299 Req 3, D12; AC2-AC5, AC9): the shared mobile markdown
// styles hold the read view's former values, for iPhone and iPad and at
// 100% and 200% text, and the read view draws with them. Every expected
// value is written out here from the read view's code of main 5f63a218
// (read_view.dart L271-278, L396-440, L469-481, L487-522, L531-597,
// L682-700), never read back from the file under test.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/markdown/markdown_styles.dart';
import 'package:open_memex_app/src/mobile/read/read_blocks.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:open_memex_app/src/theme/typography.dart';
import 'package:path/path.dart' as p;

import '../../support/font_fetch_hold.dart';

double _bodyHeight({required bool large, required bool wide}) => large
    ? 1.35
    : wide
    ? 1.59
    : 1.53;

/// Pumps a [MobileMarkdownStyles.of] probe at [width] and text [scale].
Future<MobileMarkdownStyles> _stylesAt(
  WidgetTester tester, {
  required double width,
  required double scale,
}) async {
  late MobileMarkdownStyles styles;
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(
        size: Size(width, 900),
        textScaler: TextScaler.linear(scale),
      ),
      child: Builder(
        builder: (context) {
          styles = MobileMarkdownStyles.of(context);
          return const SizedBox();
        },
      ),
    ),
  );
  return styles;
}

/// The code of lib/src/[path], its comment lines left out.
String _read(String path) =>
    File(p.join('lib', 'src', path))
        .readAsLinesSync()
        .where((line) => !line.trimLeft().startsWith('//'))
        .join('\n');

/// Fails with [needle] named, without printing the whole file.
void _has(String text, String needle) =>
    expect(text.contains(needle), isTrue, reason: 'contains "$needle"');

/// Fails with [needle] named, without printing the whole file.
void _lacks(String text, String needle) =>
    expect(text.contains(needle), isFalse, reason: 'lacks "$needle"');

void main() {
  holdFontFetches();

  group('AC2 heading styles', () {
    for (final (name, large, wide) in const <(String, bool, bool)>[
      (
        'headings 1 to 6 equal the read view values on iPhone 100%',
        false,
        false,
      ),
      ('headings 1 to 6 equal the read view values on iPad 100%', false, true),
      (
        'headings 1 to 6 equal the read view values on iPhone 200%',
        true,
        false,
      ),
      ('headings 1 to 6 equal the read view values on iPad 200%', true, true),
    ]) {
      testWidgets(name, (tester) async {
        final styles = MobileMarkdownStyles(large: large, wide: wide);
        final height = large ? 1.2 : 1.24;
        final sizes = <int, double>{
          1: 25,
          2: large ? 20 : 21,
          3: 19,
          4: 17,
          5: 17,
          6: 17,
        };
        for (final MapEntry(key: level, value: size) in sizes.entries) {
          expect(
            styles.heading(level),
            OmType.sans(size: size, height: height, weight: FontWeight.w600),
            reason: 'heading $level on $name',
          );
        }
      });
    }

    testWidgets('heading levels differ by size and share one weight', (
      tester,
    ) async {
      const styles = MobileMarkdownStyles(large: false);
      expect(styles.heading(1).fontSize, 25);
      expect(styles.heading(2).fontSize, 21);
      expect(styles.heading(3).fontSize, 19);
      expect(styles.heading(4).fontSize, 17);
      expect(styles.heading(2).fontWeight, FontWeight.w600);
      expect(styles.heading(2).height, 1.24);
      expect(styles.heading(2).letterSpacing, 0);
      expect(styles.heading(2).color, OmColors.fg0);
    });
  });

  group('AC1 body and paragraph', () {
    for (final (name, large, wide) in const <(String, bool, bool)>[
      (
        'the body style equals the read view value on iPhone 100%',
        false,
        false,
      ),
      ('the body style equals the read view value on iPad 100%', false, true),
      ('the body style equals the read view value on iPhone 200%', true, false),
      ('the body style equals the read view value on iPad 200%', true, true),
    ]) {
      testWidgets(name, (tester) async {
        final styles = MobileMarkdownStyles(large: large, wide: wide);
        expect(
          styles.body,
          OmType.sans(
            size: 17,
            height: _bodyHeight(large: large, wide: wide),
          ),
        );
      });
    }

    testWidgets('the styles of a context follow its text scale and width', (
      tester,
    ) async {
      final phone = await _stylesAt(tester, width: 390, scale: 1);
      expect((phone.large, phone.wide), (false, false));

      final pad = await _stylesAt(tester, width: 820, scale: 1);
      expect((pad.large, pad.wide), (false, true));

      final phoneLarge = await _stylesAt(tester, width: 390, scale: 2);
      expect((phoneLarge.large, phoneLarge.wide), (true, false));

      final padLarge = await _stylesAt(tester, width: 820, scale: 2);
      expect((padLarge.large, padLarge.wide), (true, true));
      expect(padLarge.body.height, 1.35, reason: 'large wins over wide');
    });

    testWidgets('the 200 percent layout starts at text scale 1.75', (
      tester,
    ) async {
      expect((await _stylesAt(tester, width: 390, scale: 1.74)).large, false);
      expect((await _stylesAt(tester, width: 390, scale: 1.75)).large, true);
    });

    testWidgets('the two column layout starts at width 700', (tester) async {
      expect((await _stylesAt(tester, width: 699, scale: 1)).wide, false);
      expect((await _stylesAt(tester, width: 700, scale: 1)).wide, true);
    });
  });

  group('AC3 inline span styles', () {
    testWidgets(
      'a resolved wikilink is accent and an unresolved one fg2 underlined',
      (tester) async {
        expect(
          MobileMarkdownStyles.span(ReadSpanKind.wikilink),
          const TextStyle(color: OmColors.accent),
        );
        expect(
          MobileMarkdownStyles.span(ReadSpanKind.wikilink, resolved: true),
          const TextStyle(color: OmColors.accent),
        );
        expect(
          MobileMarkdownStyles.span(ReadSpanKind.wikilink, resolved: false),
          const TextStyle(
            color: OmColors.fg2,
            decoration: TextDecoration.underline,
            decorationColor: OmColors.fg2,
          ),
        );
      },
    );

    testWidgets('an external link is info and underlined', (tester) async {
      expect(
        MobileMarkdownStyles.span(ReadSpanKind.link),
        const TextStyle(
          color: OmColors.info,
          decoration: TextDecoration.underline,
          decorationColor: OmColors.info,
        ),
      );
    });

    testWidgets('code is JetBrains Mono 15 fg1 on surface3', (tester) async {
      final code = MobileMarkdownStyles.span(ReadSpanKind.code)!;
      expect(
        code,
        OmType.mono(
          size: 15,
          color: OmColors.fg1,
        ).copyWith(backgroundColor: OmColors.surface3),
      );
      expect(code.fontFamily, contains('JetBrainsMono'));
    });

    testWidgets('bold italic bold italic and strike set only their own flags', (
      tester,
    ) async {
      expect(
        MobileMarkdownStyles.span(ReadSpanKind.bold),
        const TextStyle(fontWeight: FontWeight.w700),
      );
      expect(
        MobileMarkdownStyles.span(ReadSpanKind.italic),
        const TextStyle(fontStyle: FontStyle.italic),
      );
      expect(
        MobileMarkdownStyles.span(ReadSpanKind.boldItalic),
        const TextStyle(
          fontWeight: FontWeight.w700,
          fontStyle: FontStyle.italic,
        ),
      );
      expect(
        MobileMarkdownStyles.span(ReadSpanKind.strike),
        const TextStyle(decoration: TextDecoration.lineThrough),
      );
    });

    testWidgets('a tag is accent and plain text adds no style', (tester) async {
      expect(
        MobileMarkdownStyles.span(ReadSpanKind.tag),
        const TextStyle(color: OmColors.accent),
      );
      expect(MobileMarkdownStyles.span(ReadSpanKind.text), isNull);
    });
  });

  group('AC4 checkbox', () {
    testWidgets(
      'an unchecked checkbox is a 22 px circle with a 1.75 fg2 ring',
      (tester) async {
        await tester.pumpWidget(
          const Directionality(
            textDirection: TextDirection.ltr,
            child: Center(child: MarkdownCheckbox(done: false)),
          ),
        );

        expect(
          tester.getSize(find.byType(MarkdownCheckbox)),
          const Size(22, 22),
        );
        final box = tester.widget<DecoratedBox>(
          find.descendant(
            of: find.byType(MarkdownCheckbox),
            matching: find.byType(DecoratedBox),
          ),
        );
        final decoration = box.decoration as BoxDecoration;
        expect(decoration.shape, BoxShape.circle);
        expect(decoration.color, isNull);
        expect(decoration.border, Border.all(color: OmColors.fg2, width: 1.75));
        expect(
          find.descendant(
            of: find.byType(MarkdownCheckbox),
            matching: find.byType(Icon),
          ),
          findsNothing,
        );
      },
    );

    testWidgets(
      'a checked checkbox is an accentSoft circle with a 16 px accentFg check',
      (tester) async {
        await tester.pumpWidget(
          const Directionality(
            textDirection: TextDirection.ltr,
            child: Center(child: MarkdownCheckbox(done: true)),
          ),
        );

        expect(
          tester.getSize(find.byType(MarkdownCheckbox)),
          const Size(22, 22),
        );
        final box = tester.widget<DecoratedBox>(
          find.descendant(
            of: find.byType(MarkdownCheckbox),
            matching: find.byType(DecoratedBox),
          ),
        );
        final decoration = box.decoration as BoxDecoration;
        expect(decoration.shape, BoxShape.circle);
        expect(decoration.color, OmColors.accentSoft);
        expect(decoration.border, isNull);
        final icon = tester.widget<Icon>(
          find.descendant(
            of: find.byType(MarkdownCheckbox),
            matching: find.byType(Icon),
          ),
        );
        expect(icon.icon, LucideIcons.check);
        expect(icon.size, 16);
        expect(icon.color, OmColors.accentFg);
      },
    );
  });

  group('AC5 list, task, quote and code metrics', () {
    testWidgets('the task row is 44 high with a gap of 12 before its text', (
      tester,
    ) async {
      expect(MobileMarkdownStyles.taskRowHeight, 44);
      expect(MobileMarkdownStyles.taskGap, 12);
    });

    for (final (name, large, wide) in const <(String, bool, bool)>[
      ('task text is fg0 open and fg2 done on iPhone 100%', false, false),
      ('task text is fg0 open and fg2 done on iPad 100%', false, true),
      ('task text is fg0 open and fg2 done on iPhone 200%', true, false),
      ('task text is fg0 open and fg2 done on iPad 200%', true, true),
    ]) {
      testWidgets(name, (tester) async {
        final styles = MobileMarkdownStyles(large: large, wide: wide);
        final body = OmType.sans(
          size: 17,
          height: _bodyHeight(large: large, wide: wide),
        );
        expect(
          styles.taskText(done: false),
          body.copyWith(color: OmColors.fg0),
        );
        expect(styles.taskText(done: true), body.copyWith(color: OmColors.fg2));
      });
    }

    for (final (name, large, wide) in const <(String, bool, bool)>[
      (
        'marker and quote text styles equal the read view on iPhone 100%',
        false,
        false,
      ),
      (
        'marker and quote text styles equal the read view on iPad 100%',
        false,
        true,
      ),
      (
        'marker and quote text styles equal the read view on iPhone 200%',
        true,
        false,
      ),
      (
        'marker and quote text styles equal the read view on iPad 200%',
        true,
        true,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final styles = MobileMarkdownStyles(large: large, wide: wide);
        final body = OmType.sans(
          size: 17,
          height: _bodyHeight(large: large, wide: wide),
        );
        expect(styles.marker, body.copyWith(color: OmColors.fg2));
        expect(styles.quoteText, body.copyWith(color: OmColors.fg1));
      });
    }

    testWidgets('the bullet is a fg2 dot in a 12 px box with a gap of 10', (
      tester,
    ) async {
      expect(MobileMarkdownStyles.bulletGlyph, '•');
      expect(MobileMarkdownStyles.markerBoxWidth, 12);
      expect(const MobileMarkdownStyles(large: false).markerGap, 10);
      expect(
        const MobileMarkdownStyles(large: false, wide: true).markerGap,
        10,
      );
    });

    testWidgets('at 200 percent text the marker gap is 14', (tester) async {
      expect(const MobileMarkdownStyles(large: true).markerGap, 14);
      expect(const MobileMarkdownStyles(large: true, wide: true).markerGap, 14);
    });

    testWidgets('a numbered item shows its number and a dot', (tester) async {
      expect(MobileMarkdownStyles.numberedMarker(1), '1.');
      expect(MobileMarkdownStyles.numberedMarker(12), '12.');
    });

    testWidgets('a numbered item written with a leading zero keeps it', (
      tester,
    ) async {
      expect(MobileMarkdownStyles.numberedMarker('007'), '007.');
      expect(MobileMarkdownStyles.numberedMarker('03'), '03.');
    });

    testWidgets('a list item is inset 22 per two columns up to 4 levels', (
      tester,
    ) async {
      const cases = <int, double>{
        0: 0,
        1: 0,
        2: 22,
        3: 22,
        4: 44,
        5: 44,
        6: 66,
        7: 66,
        8: 88,
        9: 88,
        10: 88,
        40: 88,
      };
      for (final MapEntry(key: indent, value: inset) in cases.entries) {
        expect(
          MobileMarkdownStyles.listInset(indent),
          inset,
          reason: 'indent $indent',
        );
      }
    });

    testWidgets('a quote has a 3 px line3 bar and a 12 px inset', (
      tester,
    ) async {
      expect(MobileMarkdownStyles.quoteBarWidth, 3);
      expect(MobileMarkdownStyles.quoteInset, 12);
      expect(
        MobileMarkdownStyles.quoteDecoration,
        BoxDecoration(
          border: Border(left: BorderSide(color: OmColors.line3, width: 3)),
        ),
      );
    });

    testWidgets(
      'a code block is a surface3 r8 box with a line2 ring and 12 px',
      (tester) async {
        expect(MobileMarkdownStyles.codeBlockPadding, 12);
        expect(
          MobileMarkdownStyles.codeBlockDecoration,
          BoxDecoration(
            color: OmColors.surface3,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: OmColors.line2),
          ),
        );
      },
    );

    for (final (name, large, wide) in const <(String, bool, bool)>[
      (
        'code block text is mono 14 over 1.43 in fg1 on iPhone 100%',
        false,
        false,
      ),
      ('code block text is mono 14 over 1.43 in fg1 on iPad 100%', false, true),
      (
        'code block text is mono 14 over 1.43 in fg1 on iPhone 200%',
        true,
        false,
      ),
      ('code block text is mono 14 over 1.43 in fg1 on iPad 200%', true, true),
    ]) {
      testWidgets(name, (tester) async {
        final styles = MobileMarkdownStyles(large: large, wide: wide);
        expect(
          styles.codeBlockText,
          OmType.mono(size: 14, height: 1.43, color: OmColors.fg1),
        );
      });
    }
  });

  group('AC1 the read view draws with the shared styles', () {
    testWidgets('read_view.dart holds none of the moved style code', (
      tester,
    ) async {
      final src = _read(p.join('mobile', 'read', 'read_view.dart'));

      _has(src, 'markdown/markdown_styles.dart');
      _has(src, 'MobileMarkdownStyles');
      _has(src, 'MarkdownCheckbox(');
      _lacks(src, 'class _Checkbox');
      _lacks(src, '_headingStyle');
      _lacks(src, 'OmColors.info');
      _lacks(src, 'TextDecoration.lineThrough');
      _lacks(src, 'OmColors.accentSoft');
      _lacks(src, 'OmColors.line3');
    });
  });

  group('AC9 the new styles file is plain presentation', () {
    testWidgets('markdown_styles.dart imports no save, unsent or photos code', (
      tester,
    ) async {
      final src = _read(p.join('mobile', 'markdown', 'markdown_styles.dart'));

      _has(src, 'OmColors.');
      _has(src, 'OmType.');
      _lacks(src, 'pending_saves');
      _lacks(src, 'unsent');
      _lacks(src, 'photos');
      _lacks(src, 'Color(0x');
    });
  });
}

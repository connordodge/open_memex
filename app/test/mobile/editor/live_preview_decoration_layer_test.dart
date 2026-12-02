// WI #305 (Spec #299 Reqs 11, 20; ruling D16): the decoration layer widget
// on its own, over a bare TextField: it draws for the controller it was
// given last, redraws when that controller changes, and redraws when the
// system fonts change.
//
// Invented note text only.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/live_preview_decorations.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/wi305_list_decorations.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The controller the harness shows.
TextEditingController _current = TextEditingController();

void main() {
  holdFontFetches();

  group('AC1 the layer follows its controller', () {
    testWidgets(
      'the decoration layer draws for the controller it was given last and redraws when that controller changes and when the system fonts change',
      (tester) async {
        final first = TextEditingController(text: '- Alpha\n');
        final second = TextEditingController(text: '- Beta\n- Gamma\n');
        addTearDown(first.dispose);
        addTearDown(second.dispose);
        late void Function(TextEditingController) use;
        _current = first;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery(
              data: const MediaQueryData(size: Size(390, 600)),
              child: Localizations(
                locale: const Locale('en'),
                delegates: const [
                  DefaultWidgetsLocalizations.delegate,
                  DefaultMaterialLocalizations.delegate,
                ],
                child: Overlay.wrap(
                  child: Material(
                    child: StatefulBuilder(
                      builder: (context, setState) {
                        use = (c) => setState(() => _current = c);
                        return LivePreviewDecorations(
                          controller: _current,
                          canToggle: () => true,
                          child: TextField(
                            controller: _current,
                            expands: true,
                            maxLines: null,
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        expect(wi305Glyphs('\u2022'), findsNWidgets(1));

        use(second);
        await tester.pump();
        await tester.pump();
        expect(wi305Glyphs('\u2022'), findsNWidgets(2));

        // The new controller's edits reach the layer.
        second.text = '- Beta\n- Gamma\n- Delta\n';
        await tester.pump();
        await tester.pump();
        expect(wi305Glyphs('\u2022'), findsNWidgets(3));

        // A system font change lays the decorations out again: the layer's
        // state rebuilds its layout builder (a new widget) with nothing else
        // (no edit, no scroll, no new controller) to prompt it, and the
        // glyphs stay where they were.
        final before = wi305Rects(tester, wi305Glyphs('\u2022'));
        final builder = tester.widget(wi305Layer());
        await tester.pump();
        expect(
          identical(tester.widget(wi305Layer()), builder),
          isTrue,
          reason: 'nothing rebuilds the layer without a font change',
        );
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'flutter/system',
          const JSONMessageCodec().encodeMessage(<String, dynamic>{
            'type': 'fontsChange',
          }),
          (_) {},
        );
        await tester.pump();
        await tester.pump();
        expect(
          identical(tester.widget(wi305Layer()), builder),
          isFalse,
          reason: 'rebuilt on a font change',
        );
        expect(wi305Rects(tester, wi305Glyphs('\u2022')), before);
      },
      variant: _ios,
    );
  });
}

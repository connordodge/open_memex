// WI #377 (C7, Spec #349 R56-R59, TD11; boards P8, P9): the phone end of
// export. #374's map ⋯ rows call `exportMindMap` with the ⋯ button's rect;
// here the map menu slot stands in for #374 and calls it the same way, from
// #372's map screen. The sink is a recording fake (no share sheet): the rect
// reaches it unchanged (the iPad popover anchor), the file is named after
// the map, the map is laid out with the phone metrics, and a sink failure
// comes back as `failed` naming the file (C4 shows it).
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Key;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_layout.dart';
import 'package:open_memex_app/src/mind_map/mind_map_paint.dart';
import 'package:open_memex_app/src/mobile/mind_map/mobile_map_slots.dart';
import 'package:open_memex_app/src/state/mind_map_controller.dart';
import 'package:open_memex_app/src/state/mind_map_export.dart';
import 'package:open_memex_app/src/state/mind_map_export_sink.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';
import '../../support/wi377_export_fakes.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _more = 'mobile-map-more';

/// A map menu slot that exports the map as [format] with the ⋯ button's
/// rect, as #374's rows will, recording each outcome.
class _Wi377MenuExport {
  _Wi377MenuExport(this.format);

  final MapExportFormat format;
  Rect? origin;
  final List<MapExportOutcome> outcomes = [];
  int started = 0;

  Override get override =>
      mobileMapMenuSlotProvider.overrideWithValue((context, noteId, path) {
        if (path != null) return; // a node menu
        started++;
        unawaited(
          exportMindMap(
            context,
            noteId: noteId,
            format: format,
            origin: origin,
          ).then(outcomes.add),
        );
      });
}

Future<(MobileMapRig, Wi377FakeSink, _Wi377MenuExport)> _pump(
  WidgetTester tester,
  MapExportFormat format,
) async {
  final sink = Wi377FakeSink();
  final menu = _Wi377MenuExport(format);
  final rig = await pumpMobileMap(
    tester,
    overrides: [mapExportSinkProvider.overrideWithValue(sink), menu.override],
  );
  menu.origin = tester.getRect(find.byKey(const Key(_more)));
  return (rig, sink, menu);
}

/// Alternates real async with a frame until [done] (bounded).
Future<void> _until(
  WidgetTester tester,
  bool Function() done, {
  int max = 400,
}) async {
  for (var i = 0; i < max && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
}

/// The page or pixel size of the map the controller holds, laid out with
/// [metrics] (bounds plus the 48 px margin).
Size _logical(MobileMapRig rig, MindMapMetrics metrics) {
  final ms = rig.read(mindMapControllerProvider(mobileMapId));
  final b = layoutMindMap(
    ms.doc,
    ms.viewState.forDocument(ms.doc),
    metrics,
    mindMapTextMeasurer(metrics),
  ).bounds;
  return Size(b.width + 96, b.height + 96);
}

void main() {
  holdFontFetches();

  testWidgets(
    'phone export pdf passes the menu rect to the sink and returns exported',
    (tester) async {
      final (rig, sink, menu) = await _pump(tester, MapExportFormat.pdf);
      await rig.tapKey(_more);
      expect(menu.started, 1, reason: 'the map menu slot ran');
      await _until(tester, () => menu.outcomes.isNotEmpty);

      expect(sink.requests, hasLength(1));
      final req = sink.requests.single;
      expect(req.format, MapExportFormat.pdf);
      expect(req.fileName, 'Trip to Lisbon.pdf');
      expect(req.origin, menu.origin, reason: 'the ⋯ rect, unchanged');
      expect(req.origin, isNotNull);
      expect(String.fromCharCodes(req.bytes.take(5)), '%PDF-');
      expect(menu.outcomes.single, isA<MapExportExported>());
    },
    variant: _ios,
  );

  testWidgets('phone export pdf is laid out with the phone metrics', (
    tester,
  ) async {
    final (rig, sink, menu) = await _pump(tester, MapExportFormat.pdf);
    await rig.tapKey(_more);
    await _until(tester, () => menu.outcomes.isNotEmpty);
    final phone = _logical(rig, MindMapMetrics.phone);
    final desktop = _logical(rig, MindMapMetrics.desktop);
    expect(phone, isNot(desktop), reason: 'fixture: the metrics differ');
    expect(sink.requests, hasLength(1));
    final boxes = Wi377Pdf.parse(sink.requests.single.bytes).mediaBoxes;
    expect(boxes, isNotEmpty);
    expect(boxes.first.width, closeTo(phone.width, 0.5));
    expect(boxes.first.height, closeTo(phone.height, 0.5));
  }, variant: _ios);

  testWidgets('phone export png is a 2x png of the phone layout', (
    tester,
  ) async {
    final (rig, sink, menu) = await _pump(tester, MapExportFormat.png);
    await rig.tapKey(_more);
    await _until(tester, () => menu.outcomes.isNotEmpty);
    expect(sink.requests, hasLength(1));
    final req = sink.requests.single;
    expect(req.fileName, 'Trip to Lisbon.png');
    final (w, h) = pngIhdrSize(req.bytes);
    final (ew, eh) = wi377PixelSize(_logical(rig, MindMapMetrics.phone));
    expect(w, closeTo(ew, 1));
    expect(h, closeTo(eh, 1));
  }, variant: _ios);

  testWidgets('a phone sink failure returns failed naming the pdf', (
    tester,
  ) async {
    final (rig, sink, menu) = await _pump(tester, MapExportFormat.pdf);
    sink.respond = (_) =>
        throw PlatformException(code: 'share', message: 'No activity');
    await rig.tapKey(_more);
    await _until(tester, () => menu.outcomes.isNotEmpty);
    expect(tester.takeException(), isNull);
    expect(sink.requests, hasLength(1));
    final outcome = menu.outcomes.single;
    expect(outcome, isA<MapExportFailed>());
    expect((outcome as MapExportFailed).fileName, 'Trip to Lisbon.pdf');
  }, variant: _ios);

  testWidgets('a dismissed phone share returns cancelled', (tester) async {
    final (rig, sink, menu) = await _pump(tester, MapExportFormat.png);
    sink.respond = (_) => const MapExportOutcome.cancelled();
    await rig.tapKey(_more);
    await _until(tester, () => menu.outcomes.isNotEmpty);
    expect(sink.requests, hasLength(1));
    expect(menu.outcomes.single, isA<MapExportCancelled>());
  }, variant: _ios);
}

// The one mind map painter (Spec #349 R8, R11, R25, R26, R28, R38, R42, R45,
// R70; rulings D3, TD11; WI #357). Every map view (desktop A5, phone C2)
// and export (C7) paint through [paintMindMap]: "No second painter".
//
// Looks: design/348-mind-maps/packs/357.md and _common.md ("cards & elbows",
// decorations). Not painted here: the drag ghost, drop pill and slot bar
// (C5), the "+" handle (A6), menus and the edit field's caret and text.

import 'dart:math' as math;

import 'package:flutter/painting.dart';

import '../theme/colors.dart';
import '../theme/typography.dart';
import 'mind_map_document.dart';
import 'mind_map_layout.dart';

/// The painter's colours, from theme tokens only.
class MindMapPaintStyle {
  const MindMapPaintStyle({
    required this.background,
    required this.centralFill,
    required this.centralBorder,
    required this.mainFillBase,
    required this.nodeFill,
    required this.nodeBorder,
    required this.text,
    required this.nodeText,
    required this.meta,
    required this.placeholder,
    required this.accent,
    required this.accentGlow,
    required this.shadow,
    required this.info,
    required this.infoBg,
    required this.agent,
    required this.badgeFill,
    required this.branchHues,
    this.textScaler = TextScaler.noScaling,
  });

  /// The app theme's style.
  static final standard = MindMapPaintStyle(
    background: OmColors.surface0,
    centralFill: OmColors.surface4,
    centralBorder: OmColors.lineStrong,
    mainFillBase: OmColors.surface2,
    nodeFill: OmColors.surface3,
    nodeBorder: OmColors.line3,
    text: OmColors.fg0,
    nodeText: OmColors.fg1,
    meta: OmColors.fg2,
    placeholder: OmColors.fg3,
    accent: OmColors.accent,
    accentGlow: OmColors.accentGlow,
    shadow: OmColors.dialogShadow,
    info: OmColors.info,
    infoBg: OmColors.infoBg,
    agent: OmColors.agent,
    badgeFill: OmColors.surface5,
    branchHues: OmColors.branchHues,
  );

  /// The map canvas behind the cards.
  final Color background;
  final Color centralFill;
  final Color centralBorder;

  /// A main-branch card is its hue at 16% over this.
  final Color mainFillBase;
  final Color nodeFill;
  final Color nodeBorder;

  /// Central and main-branch text, find outlines.
  final Color text;

  /// Node text.
  final Color nodeText;

  /// Done-task text, the note marker, the open task box, the editing border.
  final Color meta;

  /// An empty node's placeholder.
  final Color placeholder;
  final Color accent;
  final Color accentGlow;
  final Color shadow;
  final Color info;
  final Color infoBg;
  final Color agent;
  final Color badgeFill;

  /// The branch hues a node's colour index points into.
  final List<Color> branchHues;

  /// The text scale the layout was measured at (R91): the views pass
  /// `MediaQuery.textScalerOf`, export the same scaler its layout used.
  final TextScaler textScaler;

  /// The editing "paper": [text] at 20% over [mainFillBase] (pack
  /// _common.md, a derived colour with no token).
  Color get paper =>
      Color.alphaBlend(text.withValues(alpha: 0.2), mainFillBase);

  /// The empty central node's placeholder while it is edited: [text] at 67%
  /// over [paper] (pack _common.md, `#B8B7B1`, a derived colour).
  Color get editingPlaceholder =>
      Color.alphaBlend(text.withValues(alpha: 0.67), paper);

  /// This style with [scaler] as its [textScaler].
  MindMapPaintStyle withTextScaler(TextScaler scaler) => MindMapPaintStyle(
    background: background,
    centralFill: centralFill,
    centralBorder: centralBorder,
    mainFillBase: mainFillBase,
    nodeFill: nodeFill,
    nodeBorder: nodeBorder,
    text: text,
    nodeText: nodeText,
    meta: meta,
    placeholder: placeholder,
    accent: accent,
    accentGlow: accentGlow,
    shadow: shadow,
    info: info,
    infoBg: infoBg,
    agent: agent,
    badgeFill: badgeFill,
    branchHues: branchHues,
    textScaler: scaler,
  );
}

/// View-only looks, behind flags so export (which passes [none]) never
/// shows them (D3, TD11). Nodes are named by index key (`c`, `0.2.1`).
class MindMapDecorations {
  const MindMapDecorations({
    this.selected,
    this.alsoSelected = const {},
    this.editing,
    this.findMatches = const {},
    this.currentMatch,
    this.matchRanges = const {},
    this.dimmed,
    this.glow = const {},
  });

  /// No decoration: what export paints.
  static const none = MindMapDecorations();

  /// The selected node: 2 px accent ring with glow, card lifted 2 px (R25).
  final String? selected;

  /// The other nodes of a multi-selection: drawn as [selected] is.
  final Set<String> alsoSelected;

  /// Whether the node [key] is drawn selected.
  bool isSelected(String key) => key == selected || alsoSelected.contains(key);

  /// The node being edited: paper fill, 1 px border, no ring (R26).
  final String? editing;

  /// Find's other matches: a dashed neutral outline (R42; C6 supplies).
  final Set<String> findMatches;

  /// Find's current match: a solid neutral outline, its text on a chip.
  final String? currentMatch;

  /// The matched text range of a match, by node key; absent means the
  /// whole text.
  final Map<String, TextRange> matchRanges;

  /// The root of a dragged branch: it and its subtree, connectors included,
  /// dim in place (R70; C5 supplies).
  final String? dimmed;

  /// Nodes glowing after a live update (D3-16; A5 supplies).
  final Set<String> glow;
}

/// The opacity of a dragged branch, its connectors included (R70).
const mindMapDimmedOpacity = 0.35;

/// How far the selected card is drawn above its slot (R25).
const mindMapSelectedLift = 2.0;

/// How far the find outline sits outside a card (pack _common.md).
const _findOffset = 4.0;

/// Text line height, as a multiple of the font size, for every role.
const _lineHeight = 1.2;

/// The text style of [role] in [color] (pack _common.md: Newsreader
/// 500/22 central, Inter Tight 600/15 main, Inter Tight 400/14 node).
TextStyle mindMapTextStyle(
  MindMapMetrics metrics,
  MindMapRole role,
  Color color,
) {
  final m = metrics.of(role);
  return switch (m.font) {
    MindMapFont.serif => OmType.serif(
      size: m.fontSize,
      weight: m.fontWeight,
      color: color,
      height: _lineHeight,
      letterSpacing: m.letterSpacing,
    ),
    MindMapFont.sans => OmType.sans(
      size: m.fontSize,
      weight: m.fontWeight,
      color: color,
      height: _lineHeight,
      letterSpacing: m.letterSpacing,
    ),
    MindMapFont.mono => OmType.mono(
      size: m.fontSize,
      weight: m.fontWeight,
      color: color,
      height: _lineHeight,
      letterSpacing: m.letterSpacing,
    ),
  };
}

/// The measurer the map views and export use: each role's text style from
/// [metrics], scaled by [textScaler] (R91).
MindMapMeasurer mindMapTextMeasurer(
  MindMapMetrics metrics, {
  TextScaler textScaler = TextScaler.noScaling,
}) => MindMapMeasurer((text, role) {
  final painter = _painter(
    TextSpan(
      text: text,
      style: mindMapTextStyle(metrics, role, const Color(0xFF000000)),
    ),
    textScaler,
  );
  final size = painter.size;
  painter.dispose();
  return size;
});

TextPainter _painter(InlineSpan span, TextScaler scaler) => TextPainter(
  text: span,
  textDirection: TextDirection.ltr,
  textScaler: scaler,
  maxLines: 1,
)..layout();

/// Paints [layout] onto [canvas] in map coordinates: connectors under the
/// cards, the selected card last (it is lifted and casts a shadow).
void paintMindMap(
  Canvas canvas,
  MindMapLayout layout,
  MindMapPaintStyle style, {
  MindMapDecorations decorations = MindMapDecorations.none,
}) {
  final painter = _MapPainter(canvas, layout, style, decorations);
  for (final card in layout.nodes.values) {
    if (card.connector.length == 4) painter.connector(card);
  }
  for (final card in layout.nodes.values) {
    if (!decorations.isSelected(card.key)) painter.card(card);
  }
  for (final card in layout.nodes.values) {
    if (card.key != decorations.selected &&
        decorations.alsoSelected.contains(card.key)) {
      painter.card(card);
    }
  }
  final selected = layout.nodes[decorations.selected];
  if (selected != null) painter.card(selected);
}

class _MapPainter {
  _MapPainter(this.canvas, this.layout, this.style, this.decorations);

  final Canvas canvas;
  final MindMapLayout layout;
  final MindMapPaintStyle style;
  final MindMapDecorations decorations;

  MindMapMetrics get metrics => layout.metrics;

  Color _hue(MindMapNodeLayout card) =>
      style.branchHues[card.colorIndex % style.branchHues.length];

  /// The card's opacity: its fade-in during a reflow, times the dimming of a
  /// dragged branch.
  double _opacity(MindMapNodeLayout card) {
    final dimmed = decorations.dimmed;
    final inDimmed =
        dimmed != null &&
        (card.key == dimmed ||
            dimmed == 'c' ||
            card.key.startsWith('$dimmed.'));
    return card.opacity * (inDimmed ? mindMapDimmedOpacity : 1);
  }

  void connector(MindMapNodeLayout card) {
    final opacity = _opacity(card);
    if (opacity <= 0 || card.colorIndex < 0) return;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = card.depth == 1 ? metrics.mainStroke : metrics.stroke
      ..color = _hue(card).withValues(alpha: 0.75 * opacity);
    canvas.drawPath(_elbow(card.connector, metrics.elbowRadius), paint);
  }

  void card(MindMapNodeLayout card) {
    final opacity = _opacity(card);
    if (opacity <= 0) return;
    final layered = opacity < 1;
    final selected = decorations.isSelected(card.key);
    final editing = card.key == decorations.editing;
    final ring = selected && !editing;
    final rect = ring
        ? card.rect.translate(0, -mindMapSelectedLift)
        : card.rect;
    if (layered) {
      canvas.saveLayer(
        rect.inflate(40),
        Paint()..color = Color.fromRGBO(0, 0, 0, opacity),
      );
    }
    final radius = metrics.of(card.role).radius;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    if (ring) {
      canvas.drawRRect(
        rrect.shift(const Offset(0, 8)),
        Paint()
          ..color = style.shadow
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, _sigma(18)),
      );
      canvas.drawRRect(rrect.inflate(4), Paint()..color = style.accentGlow);
    }
    final glow = decorations.glow.contains(card.key);
    if (glow) {
      canvas.drawRRect(
        rrect.inflate(4),
        Paint()..color = style.agent.withValues(alpha: 0.18),
      );
    }
    canvas.drawRRect(rrect, Paint()..color = _fill(card, editing));
    final (borderColor, borderWidth) = switch (card) {
      _ when ring => (style.accent, 2.0),
      _ when editing => (style.meta, metrics.borderWidth),
      _ when glow => (style.agent, 2.0),
      _ => (_border(card), metrics.borderWidth),
    };
    // An inside border, as the boards draw it.
    canvas.drawRRect(
      rrect.deflate(borderWidth / 2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = borderWidth
        ..color = borderColor,
    );
    _findOutline(card, rect, radius);
    _content(card, rect, editing);
    if (layered) canvas.restore();
  }

  Color _fill(MindMapNodeLayout card, bool editing) {
    if (editing) return style.paper;
    return switch (card.role) {
      MindMapRole.central => style.centralFill,
      MindMapRole.mainBranch => Color.alphaBlend(
        _hue(card).withValues(alpha: 0.16),
        style.mainFillBase,
      ),
      MindMapRole.node => style.nodeFill,
    };
  }

  Color _border(MindMapNodeLayout card) => switch (card.role) {
    MindMapRole.central => style.centralBorder,
    MindMapRole.mainBranch => _hue(card).withValues(alpha: 0.55),
    MindMapRole.node => style.nodeBorder,
  };

  /// Find's outline 4 px outside the card (R42): solid 2 px on the current
  /// match, dashed 1 px on the others, never a branch hue.
  void _findOutline(MindMapNodeLayout card, Rect rect, double radius) {
    final current = card.key == decorations.currentMatch;
    if (!current && !decorations.findMatches.contains(card.key)) return;
    final outline = RRect.fromRectAndRadius(
      rect.inflate(_findOffset),
      Radius.circular(radius + _findOffset),
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = current ? 2 : 1
      ..color = style.text;
    if (current) {
      canvas.drawRRect(outline, paint);
      return;
    }
    final dashed = Path();
    for (final metric in (Path()..addRRect(outline)).computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += 4.5) {
        dashed.addPath(metric.extractPath(d, d + 2.5), Offset.zero);
      }
    }
    canvas.drawPath(dashed, paint);
  }

  /// The card's content left to right: task box, text (link runs as chips),
  /// note marker, fold badge.
  void _content(MindMapNodeLayout card, Rect rect, bool editing) {
    final node = card.node;
    final role = card.role;
    final cy = rect.center.dy;
    var x = rect.left + metrics.of(role).padX;
    if (node.task != MindMapTask.none) {
      final size = metrics.taskIconSize;
      final done = node.task == MindMapTask.done;
      _icon(
        Offset(x, cy - size / 2),
        size,
        done ? style.accent : style.meta,
        done ? _squareCheck : _square,
      );
      x += size + metrics.taskGap;
    }
    final empty = mindMapIsEmpty(node);
    final done = node.task == MindMapTask.done;
    final base = switch (role) {
      MindMapRole.central when empty && editing => style.editingPlaceholder,
      _ when empty => style.placeholder,
      _ when done => style.meta,
      _ when editing => style.text,
      MindMapRole.node => style.nodeText,
      _ => style.text,
    };
    final runs = empty
        ? [
            MindMapRun(
              kind: MindMapRunKind.plain,
              text: mindMapPlaceholder(role),
            ),
          ]
        : node.displayRuns.isEmpty
        ? [MindMapRun(kind: MindMapRunKind.plain, text: node.text)]
        : node.displayRuns;
    final match = _matchRange(card, mindMapDisplayText(node, role).length);
    var offset = 0;
    for (final run in runs) {
      final link = run.kind == MindMapRunKind.link;
      final local = match == null
          ? null
          : TextRange(
              start: (match.start - offset).clamp(0, run.text.length),
              end: (match.end - offset).clamp(0, run.text.length),
            );
      final color = link ? style.info : base;
      final textStyle = mindMapTextStyle(metrics, role, color).copyWith(
        decoration: done ? TextDecoration.lineThrough : null,
        decorationColor: color,
      );
      final span = _span(run.text, textStyle, local);
      final painter = _painter(span, style.textScaler);
      var textX = x;
      if (link) {
        final chip = Rect.fromLTWH(
          x,
          cy - metrics.chipHeight / 2,
          metrics.chipWidth(painter.width),
          metrics.chipHeight,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(chip, const Radius.circular(5)),
          Paint()..color = style.infoBg,
        );
        final glyph = metrics.markerIconSize;
        _icon(
          Offset(x + MindMapMetrics.chipInset, cy - glyph / 2),
          glyph,
          style.info,
          _fileText,
        );
        textX = x + 2 * MindMapMetrics.chipInset + glyph;
      }
      final textTop = cy - painter.height / 2;
      if (local != null && !local.isCollapsed) {
        for (final box in painter.getBoxesForSelection(
          TextSelection(baseOffset: local.start, extentOffset: local.end),
        )) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              box.toRect().shift(Offset(textX, textTop)).inflate(2),
              const Radius.circular(3),
            ),
            Paint()..color = style.text,
          );
        }
      }
      painter.paint(canvas, Offset(textX, textTop));
      x = link ? x + metrics.chipWidth(painter.width) : textX + painter.width;
      offset += run.text.length;
      painter.dispose();
    }
    if (node.hasNote) {
      x += metrics.markerGap;
      final size = metrics.markerIconSize;
      _icon(Offset(x, cy - size / 2), size, style.meta, _alignLeft);
      x += size;
    }
    if (card.hiddenCount > 0) {
      x += MindMapMetrics.badgeGap;
      final badge = Rect.fromLTWH(
        x,
        cy - metrics.badgeHeight / 2,
        metrics.badgeWidth(card.hiddenCount),
        metrics.badgeHeight,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(badge, Radius.circular(metrics.badgeRadius)),
        Paint()..color = style.badgeFill,
      );
      final painter = _painter(
        TextSpan(
          text: '+${card.hiddenCount}',
          style: OmType.mono(
            size: metrics.badgeFontSize,
            color: style.text,
            height: _lineHeight,
          ),
        ),
        style.textScaler,
      );
      painter.paint(
        canvas,
        badge.center - Offset(painter.width / 2, painter.height / 2),
      );
      painter.dispose();
    }
  }

  /// The find chip's range in the card's text: the current match only.
  TextRange? _matchRange(MindMapNodeLayout card, int length) {
    if (card.key != decorations.currentMatch) return null;
    final range = decorations.matchRanges[card.key];
    if (range == null || !range.isValid) {
      return TextRange(start: 0, end: length);
    }
    return range;
  }

  /// [text] in [base], the [match] range on the find chip in the background
  /// colour.
  TextSpan _span(String text, TextStyle base, TextRange? match) {
    if (match == null || match.isCollapsed) {
      return TextSpan(text: text, style: base);
    }
    return TextSpan(
      style: base,
      children: [
        TextSpan(text: match.textBefore(text)),
        TextSpan(
          text: match.textInside(text),
          style: base.copyWith(
            color: style.background,
            decorationColor: style.background,
          ),
        ),
        TextSpan(text: match.textAfter(text)),
      ],
    );
  }

  /// Draws a Lucide glyph ([draw] on a 24-unit grid, stroke 2) at [at],
  /// [size] square.
  void _icon(
    Offset at,
    double size,
    Color color,
    void Function(Path path) draw,
  ) {
    final scale = size / 24;
    final path = Path();
    draw(path);
    canvas.save();
    canvas.translate(at.dx, at.dy);
    canvas.scale(scale);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );
    canvas.restore();
  }
}

/// The elbow through [points] (start, two corners, end) with rounded
/// corners: radius at most [radius] and half the vertical run; a straight
/// line when the ends are level.
Path _elbow(List<Offset> points, double radius) {
  final [start, a, b, end] = points;
  final path = Path()..moveTo(start.dx, start.dy);
  final rise = end.dy - start.dy;
  if (rise.abs() < 0.01) return path..lineTo(end.dx, end.dy);
  final r = math.min(radius, math.min(rise.abs() / 2, (a.dx - start.dx).abs()));
  final dx = (end.dx - start.dx).sign;
  final dy = rise.sign;
  path
    ..lineTo(a.dx - dx * r, a.dy)
    ..conicTo(a.dx, a.dy, a.dx, a.dy + dy * r, math.sqrt1_2)
    ..lineTo(b.dx, b.dy - dy * r)
    ..conicTo(b.dx, b.dy, b.dx + dx * r, b.dy, math.sqrt1_2)
    ..lineTo(end.dx, end.dy);
  return path;
}

/// A box shadow's blur radius as a Gaussian sigma.
double _sigma(double blur) => blur * 0.57735 + 0.5;

// Lucide glyphs on their 24-unit grid.

void _square(Path p) => p.addRRect(
  RRect.fromRectAndRadius(
    const Rect.fromLTWH(3, 3, 18, 18),
    const Radius.circular(2),
  ),
);

void _squareCheck(Path p) {
  _square(p);
  p
    ..moveTo(9, 12)
    ..lineTo(11, 14)
    ..lineTo(15, 10);
}

void _alignLeft(Path p) => p
  ..moveTo(21, 6)
  ..lineTo(3, 6)
  ..moveTo(15, 12)
  ..lineTo(3, 12)
  ..moveTo(17, 18)
  ..lineTo(3, 18);

void _fileText(Path p) => p
  ..moveTo(15, 2)
  ..lineTo(6, 2)
  ..arcToPoint(
    const Offset(4, 4),
    radius: const Radius.circular(2),
    clockwise: false,
  )
  ..lineTo(4, 20)
  ..arcToPoint(
    const Offset(6, 22),
    radius: const Radius.circular(2),
    clockwise: false,
  )
  ..lineTo(18, 22)
  ..arcToPoint(
    const Offset(20, 20),
    radius: const Radius.circular(2),
    clockwise: false,
  )
  ..lineTo(20, 7)
  ..close()
  ..moveTo(14, 2)
  ..lineTo(14, 6)
  ..arcToPoint(
    const Offset(16, 8),
    radius: const Radius.circular(2),
    clockwise: false,
  )
  ..lineTo(20, 8)
  ..moveTo(10, 9)
  ..lineTo(8, 9)
  ..moveTo(16, 13)
  ..lineTo(8, 13)
  ..moveTo(16, 17)
  ..lineTo(8, 17);

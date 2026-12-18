import 'package:material_ui/material_ui.dart';

/// Open Memex color system. Mirrors `colors_and_type.css` from the design
/// handoff. A dark editorial-tech surface with one terminal-green accent
/// and a lavender for AI activity.
class OmColors {
  OmColors._();

  // Surface (warm-cool dark grays).
  static const surface0 = Color(0xFF07090B); // page void
  static const surface1 = Color(0xFF0B0E11); // app bg
  static const surface2 = Color(0xFF11151A); // panel bg
  static const surface3 = Color(0xFF181D23); // card bg
  static const surface4 = Color(0xFF20262E); // hover/raised
  static const surface5 = Color(0xFF2A313A); // pressed/border-strong

  // Foreground.
  static const fg0 = Color(0xFFF4F1EA); // bone — primary
  static const fg1 = Color(0xFFD6D3CC); // secondary
  static const fg2 = Color(0xFF9B9A94); // tertiary / metadata
  static const fg3 = Color(0xFF6B6C68); // placeholder / disabled-on
  static const fg4 = Color(0xFF3F433F); // hairlines on dark

  // Heading text (#221, design A + D: a lightness ramp H1 > H2 and H3 fg0 >
  // H4-H6 fg2).
  /// H1 shown text: pure white, one step above fg0 (#221).
  static const heading1 = Color(0xFFFFFFFF);

  // Borders & strokes (the spec uses opacity over a near-white; we
  // approximate with composited grays so they read on every surface).
  static final line1 = const Color(0xFFFFFCF0).withAlpha(15);
  static final line2 = const Color(0xFFFFFCF0).withAlpha(25);
  static final line3 = const Color(0xFFFFFCF0).withAlpha(40);
  static final lineStrong = const Color(0xFFFFFCF0).withAlpha(70);

  // Accent (terminal green).
  static const accent = Color(0xFF7CFFB2);
  static const accentSoft = Color(0xFF4FCF8A);
  static const accentDeep = Color(0xFF1F6E43);
  static const accentFg = Color(0xFF061410);
  static final accentGlow = const Color(0xFF7CFFB2).withAlpha(46);
  static final successBg = const Color(0xFF7CFFB2).withAlpha(26);

  /// The Command palette's mark highlight (pack 76): accent at 15 %
  /// (alpha 38). Not [successBg] (alpha 26).
  static final accentMark = const Color(0xFF7CFFB2).withAlpha(38);

  // Semantic.
  static const info = Color(0xFF7AA2FF);
  static const warn = Color(0xFFFFD27A);
  static const danger = Color(0xFFFF7A8A);
  static final infoBg = const Color(0xFF7AA2FF).withAlpha(26);
  static final warnBg = const Color(0xFFFFD27A).withAlpha(26);
  static final dangerBg = const Color(0xFFFF7A8A).withAlpha(26);

  // Find in note (#61 F3, pack 83). Not [warnBg] (10%).
  /// An other match's fill: [warn] at 0x33 (20%).
  static const findMatch = Color(0x33FFD27A);

  /// An other match's 1 px inside border and a hidden match's outline:
  /// [warn] at 0x80 (50%).
  static const findMatchLine = Color(0x80FFD27A);

  // Mind map branch hues (#357, Spec #349 R38): main branches take them in
  // body order, then repeat; descendants inherit their main branch's hue.
  // Distinct names: never repurpose [info] or [warn].
  /// Sky `#7AA2FF`.
  static const branchSky = Color(0xFF7AA2FF);

  /// Amber `#FFD27A`.
  static const branchAmber = Color(0xFFFFD27A);

  /// Coral `#FF9F80`.
  static const branchCoral = Color(0xFFFF9F80);

  /// Orchid `#F0A0D8`.
  static const branchOrchid = Color(0xFFF0A0D8);

  /// Cyan `#62BFF0`.
  static const branchCyan = Color(0xFF62BFF0);

  /// The five branch hues in order (a branch's colour index points here).
  static const branchHues = <Color>[
    branchSky,
    branchAmber,
    branchCoral,
    branchOrchid,
    branchCyan,
  ];

  // Agent (AI activity).
  static const agent = Color(0xFFB9A6FF);
  static final agentBg = const Color(0xFFB9A6FF).withAlpha(26);

  // Selection.
  static final selectionBg = const Color(0xFF7CFFB2).withAlpha(56);

  /// The editor's selection fill (D13, pack #159).
  static final selection = const Color(0xFF7CFFB2).withAlpha(56);

  // Dialog shadow (packs 100, 103: black at 60%).
  static const dialogShadow = Color(0x99000000);

  // Vault picker rows and menus (pack 361 lead rulings).
  /// The open picker row's border: accent at 0x4D.
  static final accentLine30 = accent.withAlpha(77);

  /// The OPEN tag's border: accent at 0x45.
  static final accentLine = accent.withAlpha(69);

  /// A danger outline: danger at 0x45.
  static final dangerLine = danger.withAlpha(69);

  /// The vault menu's shadow (black at 55%).
  static const menuShadow = Color(0x8C000000);

  /// The scrim under a phone popover menu (pack 373 P1c: black at 35%).
  static const menuScrim = Color(0x59000000);

  /// The Find in map bar's shadow (pack 376: black at 50%).
  static const findBarShadow = Color(0x80000000);

  /// The canvas undo toast's shadow (pack 369: black at 45%).
  static const toastShadow = Color(0x73000000);

  // Agents sheet (pack #406).
  /// OmCopyButton's Copied fill: opaque #1C2D29.
  static const copiedBg = Color(0xFF1C2D29);

  /// The Tools tab's WRITES tag fill: opaque #222431.
  static const writesTagBg = Color(0xFF222431);
}

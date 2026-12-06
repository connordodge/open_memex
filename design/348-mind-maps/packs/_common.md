# Mind maps: shared design numbers (every pack links here)

Source: `design/348-mind-maps.sketch`, page "Mind maps · B", read headlessly with `sketch-spec.py`. Boards are 1x unless stated.
**D1 and every D3 cell draw the map zoomed** (D1 is 90%, the D3 cells 71–100%). All numbers below are divided back to **100%**.
D2, D3 cells 08/09/11, FB boards' overlays, and every phone board are already 100%.

## Palette → `OmColors` (`app/lib/src/theme/colors.dart`)
| Board colour | Hex | App token |
|---|---|---|
| canvas bg / app bg / panel / card / raised / pressed | `#07090B` `#0B0E11` `#11151A` `#181D23` `#20262E` `#2A313A` | surface0 … surface5 |
| text primary / secondary / meta / disabled | `#F4F1EA` `#D6D3CC` `#9B9A94` `#6B6C68` | fg0 fg1 fg2 fg3 |
| hairlines | `#FFFCF00F` `#FFFCF019` `#FFFCF028` `#FFFCF046` | line1 line2 line3 lineStrong |
| accent, soft, text-on-accent, glow (alpha 18%) | `#7CFFB2` `#4FCF8A` `#061410` `#7CFFB22E` | accent accentSoft accentFg accentGlow |
| danger, bg (10%), line (27%) | `#FF7A8A` `#FF7A8A1A` `#FF7A8A45` | danger dangerBg dangerLine |
| info, bg | `#7AA2FF` `#7AA2FF1F` | info infoBg (board alpha 12%, token is 10%: keep the token) |
| agent, bg | `#B9A6FF` `#B9A6FF1A` | agent agentBg |
| card shadow black 60% | `#00000099` | dialogShadow |
| **new** branch hues | Sky `#7AA2FF`, Amber `#FFD27A`, Coral `#FF9F80`, Orchid `#F0A0D8`, Cyan `#62BFF0` | add as tokens (#357) |
| **derived, no token** editing "paper" fill | `#3E4144` (= fg0 at 20% over surface2) | build as `Color.alphaBlend` |
| **derived** editing placeholder | `#B8B7B1` (= fg0 at 67% over paper) | `Color.alphaBlend` |

Fonts: Inter Tight (UI, cards), JetBrains Mono (meta, badges, status bar, eyebrows; eyebrows have letter-spacing 1), Newsreader 500 (central node and page titles), Menlo (only the ⌘ glyph in key caps). Phone boards render Inter Tight too.

## Map cards at 100%
| Role | H | Pad-x | Radius | Fill | Border | Text |
|---|---|---|---|---|---|---|
| central | 54 | 26.8 desktop, 24.8 phone (text starts there; width = text + 2×pad) | 12 | surface4 | 1 lineStrong | Newsreader 500/22, ls −0.3, fg0 |
| main branch | desktop 38, phone 40 | 13 | 9 | hue 16% over surface2 (Sky `#222C3F`, Amber `#373329`, Coral `#372B2A`, Orchid `#352B38`, Cyan `#1E303C`) | 1 hue 55% (`…8C`) | Inter Tight 600/15, fg0 |
| node | desktop 32, phone 34 | 13 | 8 | surface3 | 1 line3 | Inter Tight 400/14, fg1 |
Card width = pad + content + pad. Text is measured per role at the current text scale (the measurer seam). Cards are the padded boxes `mind-map-node-<path>`.

Content rules inside a node card: task box 15×15 (Lucide `square` open, `square-check` done, accent) at x=13, text at x=35 (7 gap); done text fg2 + strikethrough. Note marker: 13 px `align-left` glyph (fg2) 6 px after the text, trailing pad 13 (card = text+45). Link chip: chip box h21, r5, infoBg, inset 5, 13 px `file-text` glyph (the board's chip glyph; the Link… key itself is the chain `link`) + 5 gap + text (info, 14); the card is 13 + chip + 27 wide. Fold badge `+N`: h15, r7.5, fill surface5, JetBrains Mono 10.5 fg0, text inset 6, 7 after the text, card trailing pad ≈14. Empty node: faint placeholder (fg3), board has none; use `Central idea` style at fg3.

## Layout spacing
| | Desktop | Phone |
|---|---|---|
| sibling pitch (leaf cards) | 44 (gap 12) | 44 (gap 10) |
| gap between sibling subtrees, depth ≥ 2 | 12 | 10 |
| gap between main-branch subtrees | 24 | 20 |
| central → main gap | 48 | 40 |
| parent → child gap, depth ≥ 1 | 44 | 36 |
Subtree height = max(card height, Σ child subtree heights + gaps). A parent is vertically centred on its children block. Left side mirrors. Selected cards are drawn 2 px higher but keep their slot.

## Connectors
Elbow from parent's outer-edge midpoint to child's inner-edge midpoint: horizontal to the gap's midpoint (24 / 22 desktop, 20 / 18 phone), vertical, horizontal; corner radius **10** (min with half the vertical run); equal y = straight line. Stroke round caps. Hue = main branch hue at 75% (`…BF`); width **2** for central→main, **1.5** deeper.

## Decorations (painter flags)
- selected: border 2 accent (replaces the 1 line), shadow `0 8 18 #00000099` + spread-4 `accentGlow`, card lifted 2 up.
- editing: fill paper `#3E4144`, border 1 fg2 `#9B9A94`, text fg0, caret 1.5×(line h) accent, no ring. Duplicate title: border 2 danger.
- find: other match = dashed outline (1 px `fg0`, dash 2.5/2, 4 px outside the card, radius card+4); current = solid **2 px** `fg0`, same offset, text on a `fg0` chip (r3, text `#07090B`). Board draws 2 px where R42/#357 say 2.5.
- dimmed (drag source and its branch, connectors included): opacity **0.35**.
- glow (live update): 2 px agent ring + spread-4 agent 18% glow (D3-16).
- ghost (drag): h36, r8, surface4, 1 lineStrong, shadow `0 14 30 #00000099`, Inter Tight 14 fg0, pad 13, `+N` badge if folded.
- drag pill: h30 desktop / h34 phone, r14 / r16, surface4, 1 line3 (danger: `dangerLine`), shadow `0 8 20 #00000073`, 14 px glyph at pad 13, 7 gap, text Inter Tight 400 12.5 desktop / 13.5 phone; named nodes in 600.

## Contrast (computed, WCAG relative luminance, composited backgrounds)
fg0/surface3 15.0 · fg1/surface3 11.3 · fg2/surface3 6.0 · fg0/central 13.5 · fg0/main tints 11.2–12.4 · fg0/+N 11.6 · info chip 5.55 · fg0/paper 9.1 · placeholder/paper 5.1 · `#07090B`/fg0 chip 17.7 · fg2/surface1 6.9 · fg2/surface4 5.4 · fg2/surface5 4.66 · accent/surface1 15.5 · danger/surface4 6.1 · danger/dangerBg 6.4–6.8 · agent/agentBg 7.9 · accentFg/accent 15.1.
**Fails 4.5:1: fg3 `#6B6C68` disabled labels**, 2.9 on surface4 and 3.7 on surface1 (P3 Redo, P3b Move down/Switch side, P6 Sibling, P7 + Sibling, P8 Redo/Centre on selection, P8 Redo). They are disabled controls (WCAG-exempt), the board uses the existing `fg3` token, and each carries a fg2 reason where one exists. Left as drawn; flagged to the lead.

## Icon names
Lucide names in every pack are **inferred from the drawn path shapes** (the Sketch boards carry no icon names). Confirmed by shape: `network` (map), `align-left` (Text badge, note marker, Edit as text), `bot` (live-update chip), `chevrons-down-up` (fold), `link` (chain), `square` / `square-check` (task), `file-text`, `file-plus`, `move`, `image`, `trash-2`, `undo-2`/`redo-2`, `search`. The rest (`corner-down-right`, `arrow-down`, `fullscreen`, `share`) are the closest Lucide matches; swap if the real glyph differs.

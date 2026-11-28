// WI #325 (A4): the Backups sheet's building blocks (design pack 325): the
// status card, the settings group and its rows, the destination rows and
// button, and the hosted command row. The shared primitives (press target,
// buttons, switch, keep stepper, radio, menu) live in
// `backup_sheet_primitives.dart` (WI #206, D26).
part of 'backups_sheet.dart';

TextStyle get _paragraphStyle =>
    OmType.sans(size: 13, height: 1.55, color: OmColors.fg1);
TextStyle get _titleStyle =>
    OmType.sans(size: 17, weight: FontWeight.w600, height: 1.3);
TextStyle get _labelStyle =>
    OmType.sans(size: 13, height: 1.55, color: OmColors.fg0);
TextStyle get _monoSubStyle =>
    OmType.mono(size: 11, height: 1.5, color: OmColors.fg2);
TextStyle get _buttonLabelStyle =>
    OmType.sans(size: 13, weight: FontWeight.w500);

Widget _paragraph(String text) => Text(text, style: _paragraphStyle);
Widget _fileName(String text) =>
    Text(text, style: OmType.mono(size: 12, height: 1.25, color: OmColors.fg1));

/// [text]'s one-line width in [style] at the current text scale.
double _textWidth(BuildContext context, String text, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

/// The status card's one action.
class _CardAction {
  const _CardAction({
    required this.key,
    required this.label,
    required this.onPressed,
    this.icon,
  });

  final Key key;
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
}

/// The card at the top of the sheet ("hero"): the icon disc, the status text
/// column (`backups-status`) and the one action that matters now. When the
/// title and the button do not fit on one line the button drops under the
/// text, inset past the disc (B4-2).
class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.tone,
    required this.icon,
    required this.title,
    this.body = const [],
    this.action,
    this.alertBorder = false,
  });

  final Tone tone;
  final IconData icon;
  final String title;
  final List<Widget> body;
  final _CardAction? action;

  /// A warning card draws its border in the warning colour (B3-5).
  final bool alertBorder;

  @override
  Widget build(BuildContext context) {
    final border = switch (tone) {
      Tone.error => dangerLine,
      Tone.warn when alertBorder => warnLine,
      _ => OmColors.line2,
    };
    final text = KeyedSubtree(
      key: backupsStatusKey,
      child: Semantics(
        container: true,
        liveRegion: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, style: _titleStyle),
            if (body.isNotEmpty) const SizedBox(height: 4),
            ...body,
          ],
        ),
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: OmColors.surface3,
        border: Border.all(color: border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final head = Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Disc(tone: tone, icon: icon),
                const SizedBox(width: 14),
                Expanded(child: text),
              ],
            );
            final action = this.action;
            if (action == null) return head;
            final button = SheetButton(
              key: action.key,
              label: action.label,
              icon: action.icon,
              onPressed: action.onPressed,
            );
            final buttonWidth =
                _textWidth(context, action.label, _buttonLabelStyle) +
                (action.icon == null ? 26 : 47);
            final titleWidth = _textWidth(context, title, _titleStyle);
            if (50 + titleWidth + 14 + buttonWidth <= constraints.maxWidth) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: head),
                  const SizedBox(width: 14),
                  button,
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                head,
                const SizedBox(height: 12),
                Padding(
                  padding: const EdgeInsets.only(left: 50),
                  child: button,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The settings group: a bordered box with a hairline between rows.
class _Group extends StatelessWidget {
  const _Group({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: OmColors.line2),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Container(height: 1, color: OmColors.line1),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// One settings row: label and sub on the left, the control on the right.
/// When label plus control do not fit, the control drops under the label,
/// end-aligned (B4-2). Rows are content height, never fixed.
class _SettingRow extends StatelessWidget {
  const _SettingRow({
    required this.label,
    required this.sub,
    required this.control,
    required this.controlWidth,
    this.subMono = false,
  });

  final String label;
  final String sub;
  final Widget control;

  /// [control]'s width at the current text scale.
  final double controlWidth;
  final bool subMono;

  @override
  Widget build(BuildContext context) {
    final subStyle = subMono ? _monoSubStyle : smallStyle;
    final labels = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: _labelStyle),
        Text(sub, style: subStyle),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 14),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final labelWidth = math.max(
            _textWidth(context, label, _labelStyle),
            _textWidth(context, sub, subStyle),
          );
          if (labelWidth + 12 + controlWidth <= constraints.maxWidth) {
            return Row(
              children: [
                Expanded(child: labels),
                const SizedBox(width: 12),
                control,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              labels,
              SizedBox(height: MediaQuery.textScalerOf(context).scale(8)),
              Align(alignment: Alignment.centerRight, child: control),
            ],
          );
        },
      ),
    );
  }
}

/// A hosted vault's read-only setting: the label left, the server's value
/// right (B3). The value wraps under its own column.
class _ReadOnlyRow extends StatelessWidget {
  const _ReadOnlyRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 14),
      child: Row(
        children: [
          Text(label, style: _labelStyle),
          const SizedBox(width: 12),
          Expanded(
            child: Text(value, textAlign: TextAlign.end, style: smallStyle),
          ),
        ],
      ),
    );
  }
}

/// One row of the picking list: the whole row is the tap target.
class _OptionRow extends StatelessWidget {
  const _OptionRow({
    super.key,
    required this.name,
    required this.path,
    required this.selected,
    required this.onTap,
  });

  final String name;
  final String path;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      label: '$name, $path',
      checked: selected,
      onPressed: onTap,
      radius: 0,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        color: selected ? OmColors.surface4 : Colors.transparent,
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 12),
        child: Row(
          children: [
            Radio(selected: selected),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(name, style: OmType.sans(size: 13, height: 1.3)),
                  Text(
                    path,
                    style: OmType.mono(
                      size: 11,
                      height: 1.3,
                      color: OmColors.fg2,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The destination dropdown button (B2-9).
class _DestinationButton extends StatelessWidget {
  const _DestinationButton({
    required this.label,
    required this.provider,
    required this.onPressed,
  });

  /// Its width at the current text scale (paddings, icons and gaps around
  /// the label).
  static double widthFor(BuildContext context, String label) =>
      _textWidth(context, label, _style) + 63;

  static TextStyle get _style => OmType.sans(size: 12.5);

  final String label;
  final bool provider;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      key: _menuKey,
      label: '$_destinationLabel: $label',
      onPressed: onPressed,
      child: Container(
        constraints: const BoxConstraints(minHeight: 30),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: OmColors.surface3,
          border: Border.all(color: OmColors.line2),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              provider ? LucideIcons.cloud : LucideIcons.folder,
              size: 12,
              color: OmColors.fg0,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _style,
              ),
            ),
            const SizedBox(width: 8),
            const Icon(LucideIcons.chevronDown, size: 12, color: OmColors.fg1),
          ],
        ),
      ),
    );
  }
}

/// Hosted "not configured": the copyable `memex serve` command.
class _CommandRow extends StatelessWidget {
  const _CommandRow();

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 38),
      padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
      decoration: BoxDecoration(
        color: OmColors.surface0,
        border: Border.all(color: OmColors.line2),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        children: [
          Expanded(
            // Wraps rather than clips: `--backup-dir <dir>` is the point.
            child: Text(
              _hostedCommand,
              softWrap: true,
              style: OmType.mono(size: 12, color: OmColors.fg1),
            ),
          ),
          const SizedBox(width: 8),
          IconBtn(
            key: _copyCommandKey,
            icon: LucideIcons.copy,
            iconSize: 12,
            label: 'copy the command',
            onTap: () =>
                Clipboard.setData(const ClipboardData(text: _hostedCommand)),
          ),
        ],
      ),
    );
  }
}

/// Hosted footer: "full guide: docs/backups.md" with its copy button, and
/// "close".
class _GuideFooter extends StatelessWidget {
  const _GuideFooter();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Row(
            children: [
              Text(_fullGuide, style: smallStyle),
              Flexible(
                child: Text(
                  _docsPath,
                  key: _guideLinkKey,
                  style: OmType.sans(
                    size: 12,
                    color: OmColors.info,
                  ).copyWith(decoration: TextDecoration.underline),
                ),
              ),
              const SizedBox(width: 4),
              IconBtn(
                icon: LucideIcons.copy,
                iconSize: 12,
                label: 'copy $_docsPath',
                onTap: () =>
                    Clipboard.setData(const ClipboardData(text: _docsPath)),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        SheetButton(
          key: _closeButtonKey,
          kind: OmButtonKind.ghost,
          label: 'close',
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

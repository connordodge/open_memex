// WI #213 (U1a, design pack 213, boards A1, A2, A4, A5): the Backups sheet's
// building blocks: the status card and its button, the group header with its
// "add destination", the group box, and the server group's states (not
// configured, too old, can't reach). The shared primitives (press target,
// icon button, spinner, small text) live in `backup_sheet_primitives.dart`
// (WI #206, D26). Destination rows are U1b's `DestinationRow`.
part of 'backups_sheet.dart';

TextStyle get _cardTitleStyle =>
    OmType.sans(size: 17, weight: FontWeight.w600, height: 1.3);
TextStyle get _cardSubStyle =>
    OmType.sans(size: 12.5, height: 1.55, color: OmColors.fg2);
TextStyle get _cardButtonStyle =>
    OmType.sans(size: 13, weight: FontWeight.w500, height: 1);
TextStyle get _hintStyle => OmType.sans(size: 12.5, color: OmColors.fg2);
TextStyle get _noteStyle =>
    OmType.sans(size: 12, height: 1.5, color: OmColors.fg2);
TextStyle get _footnoteStyle =>
    OmType.sans(size: 12, height: 1.55, color: OmColors.fg2);
TextStyle get _linkStyle => OmType.sans(
  size: 12,
  height: 1.55,
  color: OmColors.info,
).copyWith(decoration: TextDecoration.underline);

/// The warn line of the new widgets (lead ruling: no new token; the Sketch's
/// #FFD27A45).
final _warnLine69 = OmColors.warn.withAlpha(69);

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

/// Swallows held-key repeats of Enter and Space above a button, so a held
/// key presses it once (a [KeyRepeatEvent] never activates it).
class _NoKeyRepeat extends StatelessWidget {
  const _NoKeyRepeat({required this.child});

  final Widget child;

  static KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    return key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter ||
            key == LogicalKeyboardKey.space
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    includeSemantics: false,
    onKeyEvent: _onKey,
    child: child,
  );
}

/// How the card's button looks (board A5 · 1).
enum _ButtonLook {
  /// accent fill, accentFg text.
  primary,

  /// "backing up…": accentDeep fill, fg0 text, disabled.
  busy,

  /// nas away: surface4 fill, fg2 text, disabled.
  disabled,
}

/// The card's one button: 29 high at 1x (radius 5, pad [8,12], sans 13).
class _CardButton extends StatelessWidget {
  const _CardButton({
    super.key,
    required this.label,
    required this.look,
    required this.onPressed,
  });

  final String label;
  final _ButtonLook look;
  final VoidCallback? onPressed;

  /// Its width at the current text scale.
  static double widthFor(BuildContext context, String label) =>
      _textWidth(context, label, _cardButtonStyle) + 24;

  @override
  Widget build(BuildContext context) {
    final (fill, fg) = switch (look) {
      _ButtonLook.primary => (OmColors.accent, OmColors.accentFg),
      _ButtonLook.busy => (OmColors.accentDeep, OmColors.fg0),
      _ButtonLook.disabled => (OmColors.surface4, OmColors.fg2),
    };
    return _NoKeyRepeat(
      child: Pressable(
        label: label,
        onPressed: onPressed,
        radius: 5,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(5),
          ),
          child: Text(
            label,
            maxLines: 1,
            softWrap: false,
            style: _cardButtonStyle.copyWith(color: fg),
          ),
        ),
      ),
    );
  }
}

/// What the card shows: its look, its text and its one action.
class _CardSpec {
  const _CardSpec({
    required this.border,
    required this.badgeFill,
    required this.icon,
    required this.iconColor,
    required this.title,
    this.sub,
    this.spinning = false,
    this.button,
    this.reason,
  });

  final Color border;
  final Color badgeFill;
  final IconData icon;
  final Color iconColor;
  final bool spinning;
  final String title;
  final String? sub;
  final _CardButton? button;

  /// The text beside a disabled button ("nas isn't answering", R42).
  final String? reason;
}

/// The status card on top of the sheet (`backups-card`, board A5 · 1): the
/// badge, the title and sub (the sheet's one live region) and the button.
/// The button drops under the text, inset past the badge, when the text is
/// scaled up (board A4 · 1) or when the title and the button do not fit on
/// one line.
class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.spec});

  final _CardSpec spec;

  @override
  Widget build(BuildContext context) {
    final sub = spec.sub;
    final text = Semantics(
      container: true,
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(spec.title, style: _cardTitleStyle),
          if (sub != null) ...[
            const SizedBox(height: 3),
            Text(sub, style: _cardSubStyle),
          ],
        ],
      ),
    );
    final badge = Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(shape: BoxShape.circle, color: spec.badgeFill),
      child: spec.spinning
          ? Spinner(icon: spec.icon, color: spec.iconColor)
          : Icon(spec.icon, size: 18, color: spec.iconColor),
    );
    final head = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        badge,
        const SizedBox(width: 14),
        Expanded(child: text),
      ],
    );
    return KeyedSubtree(
      key: backupsCardKey,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: OmColors.surface3,
          border: Border.all(color: spec.border),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final button = spec.button;
              if (button == null) return head;
              final reason = spec.reason;
              final reasonText = reason == null
                  ? null
                  : Text(reason, key: backupsNowReasonKey, style: _hintStyle);
              var actionWidth = _CardButton.widthFor(context, button.label);
              if (reason != null) {
                actionWidth += _textWidth(context, reason, _hintStyle) + 10;
              }
              final titleWidth = _textWidth(
                context,
                spec.title,
                _cardTitleStyle,
              );
              final scaled = MediaQuery.textScalerOf(context).scale(1) > 1;
              if (!scaled &&
                  50 + titleWidth + 14 + actionWidth <= constraints.maxWidth) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: head),
                    const SizedBox(width: 14),
                    if (reasonText != null) ...[
                      Padding(
                        // On the button's line, centred on it.
                        padding: const EdgeInsets.only(top: 6),
                        child: reasonText,
                      ),
                      const SizedBox(width: 10),
                    ],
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
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (reasonText != null) ...[
                          Flexible(child: reasonText),
                          const SizedBox(width: 10),
                        ],
                        button,
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// A group's "add destination" (no ellipsis): 26 high, 1 px `line3`, radius
/// 5, plus glyph and label in `fg1`, or `fg2` when disabled.
class _AddButton extends StatelessWidget {
  const _AddButton({super.key, required this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final color = onPressed == null ? OmColors.fg2 : OmColors.fg1;
    return Pressable(
      label: _addDestination,
      onPressed: onPressed,
      radius: 5,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 9),
        decoration: BoxDecoration(
          border: Border.all(color: OmColors.line3),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(LucideIcons.plus, size: 14, color: color),
            const SizedBox(width: 5),
            Text(
              _addDestination,
              maxLines: 1,
              softWrap: false,
              style: OmType.sans(size: 12.5, height: 1.28, color: color),
            ),
          ],
        ),
      ),
    );
  }
}

/// A group's header: "ON NAS · 2" (the count in `fg1`), an optional tag,
/// and on the right the add button, the limit label or "as of 08:55".
class _GroupHeader extends StatelessWidget {
  const _GroupHeader({
    required this.label,
    this.count,
    this.tag,
    this.trailing = const [],
  });

  final String label;
  final int? count;
  final String? tag;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final count = this.count;
    final tag = this.tag;
    final style = OmType.eyebrow();
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: trailing.isEmpty ? 17 : 26),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text.rich(
                  TextSpan(
                    text: count == null ? label : '$label · ',
                    style: style,
                    children: [
                      if (count != null)
                        TextSpan(
                          text: '$count',
                          style: style.copyWith(color: OmColors.fg1),
                        ),
                    ],
                  ),
                ),
                if (tag != null) _Tag(tag),
              ],
            ),
          ),
          ...trailing,
        ],
      ),
    );
  }
}

/// "READ-ONLY": mono 10.5, 1 px `line3`, radius 4.
class _Tag extends StatelessWidget {
  const _Tag(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 5),
    decoration: BoxDecoration(
      border: Border.all(color: OmColors.line3),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      text,
      style: OmType.mono(
        size: 10.5,
        height: 1,
        letterSpacing: 0.6,
        color: OmColors.fg2,
      ),
    ),
  );
}

/// The group's box: `surface3`, 1 px `line2`, radius 8, a `line1` hairline
/// between children.
class _GroupBox extends StatelessWidget {
  const _GroupBox({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: OmColors.surface3,
      border: Border.all(color: OmColors.line2),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Padding(
      // Inside the border, so a child never paints over it.
      padding: const EdgeInsets.all(1),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Container(height: 1, color: OmColors.line1),
            children[i],
          ],
        ],
      ),
    ),
  );
}

/// One section of the sheet: the header, the optional note, then the group.
class _Section extends StatelessWidget {
  const _Section({
    required super.key,
    required this.header,
    required this.body,
    this.note,
  });

  final Widget header;
  final String? note;
  final Widget body;

  @override
  Widget build(BuildContext context) {
    final note = this.note;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        if (note != null) ...[
          const SizedBox(height: 6),
          Text(note, style: _noteStyle),
        ],
        const SizedBox(height: 8),
        body,
      ],
    );
  }
}

/// A group body with no rows: "no destinations yet." (board A1 · 3).
class _EmptyField extends StatelessWidget {
  const _EmptyField();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
    child: Text(_noDestinationsYet, style: _hintStyle),
  );
}

/// The server group's state box in place of its rows
/// (`backups-server-state`).
class _ServerState extends StatelessWidget {
  const _ServerState({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => KeyedSubtree(
    key: backupsServerStateKey,
    child: _GroupBox(children: children),
  );
}

/// R45, board A2 · 3: the server runs without `--backup-dir`.
class _NotConfigured extends StatelessWidget {
  const _NotConfigured({required this.server, required this.vault});

  final String server;
  final String vault;

  @override
  Widget build(BuildContext context) => _ServerState(
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _notConfiguredBody(server, vault),
              style: OmType.sans(size: 13, height: 1.55, color: OmColors.fg1),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
              constraints: const BoxConstraints(minHeight: 40),
              decoration: BoxDecoration(
                color: OmColors.surface1,
                border: Border.all(color: OmColors.line2),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                children: [
                  Expanded(
                    // Wraps rather than clips: `--backup-dir` is the point.
                    child: Text(
                      _serveCommand,
                      softWrap: true,
                      style: OmType.mono(size: 12, color: OmColors.fg0),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconBtn(
                    icon: LucideIcons.copy,
                    iconSize: 14,
                    label: _copyCommand,
                    onTap: () => Clipboard.setData(
                      const ClipboardData(text: _serveCommand),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Text.rich(
              TextSpan(
                text: '$_notConfiguredFoot$_fullGuide',
                style: _hintStyle,
                children: [
                  TextSpan(
                    text: _docsPath,
                    style: _hintStyle.copyWith(
                      color: OmColors.info,
                      decoration: TextDecoration.underline,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

/// R46, board A2 · 4: the server predates the destinations API: #315's
/// read-only status and the update strip.
class _TooOld extends StatelessWidget {
  const _TooOld({
    required this.server,
    required this.vault,
    required this.status,
    required this.failure,
    required this.now,
  });

  final String server;
  final String vault;
  final BackupStatus? status;

  /// The legacy status's last attempt failed: shown in place of the last
  /// good backup.
  final DestinationFailure? failure;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final status = this.status;
    final failure = this.failure;
    final at = status?.lastFileCreatedAt ?? status?.lastSuccessAt;
    final last = failure != null
        ? _tooOldFailed(failure.at, now)
        : at == null
        ? null
        : backupWhen(at, now);
    return _ServerState(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Icon(
                      LucideIcons.server,
                      size: 16,
                      color: OmColors.fg1,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _tooOldTitle(server),
                          style: OmType.sans(size: 14, height: 1.4),
                        ),
                        Text(
                          _tooOldMeta(vault, status?.keep ?? backupKeepDefault),
                          style: _hintStyle,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (failure != null) ...[
                          const Icon(
                            LucideIcons.triangleAlert,
                            size: 14,
                            color: OmColors.danger,
                          ),
                          const SizedBox(width: 6),
                        ] else if (last != null) ...[
                          const Icon(
                            LucideIcons.check,
                            size: 14,
                            color: OmColors.accent,
                          ),
                          const SizedBox(width: 6),
                        ],
                        Flexible(
                          child: Text(
                            last ?? _neverTitle,
                            style: OmType.sans(
                              size: 12.5,
                              height: 1.4,
                              color: OmColors.fg1,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  vertical: 8,
                  horizontal: 10,
                ),
                decoration: BoxDecoration(
                  color: OmColors.warnBg,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 2),
                      child: Icon(
                        LucideIcons.info,
                        size: 14,
                        color: OmColors.warn,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _tooOldStrip(server),
                        style: OmType.sans(
                          size: 12.5,
                          height: 1.4,
                          color: OmColors.fg1,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// R42, no board (lead ruling: #315's can't-reach rendering): the server
/// doesn't answer and nothing is known of its backups yet.
class _CantReach extends StatelessWidget {
  const _CantReach({required this.server});

  final String server;

  @override
  Widget build(BuildContext context) => _ServerState(
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 2),
              child: Icon(LucideIcons.wifiOff, size: 16, color: OmColors.warn),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    hostedUnreachableMessage(server),
                    style: OmType.sans(size: 14, height: 1.4),
                  ),
                  Text(_unreachableBody(server), style: _hintStyle),
                ],
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

/// No board (#315's checking state): the server hasn't answered yet, so
/// nothing is claimed about its backups and nothing can be added.
class _Checking extends StatelessWidget {
  const _Checking({required this.server});

  final String server;

  @override
  Widget build(BuildContext context) => _ServerState(
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 2),
              child: Icon(LucideIcons.server, size: 16, color: OmColors.fg1),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _checkingTitle(server),
                    style: OmType.sans(size: 14, height: 1.4),
                  ),
                  Text(_unreachableBody(server), style: _hintStyle),
                ],
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

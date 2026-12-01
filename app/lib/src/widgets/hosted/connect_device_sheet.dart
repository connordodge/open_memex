import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../connect_code.dart';
import '../../state/clock.dart';
import '../../state/settings.dart';
import '../../state/token_store.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../dialog_button.dart' show keyboardButtonShortcuts;
import 'qr_code_view.dart';

/// Shows "connect a phone or iPad…" (boards A6.2, A6.3) for the saved
/// [server]: its URL in an editable field and, on "show connect code", the
/// connect code as a QR for 2 minutes.
///
/// The field starts as the saved URL in [normalizeServerUrl] form (an IPv6
/// host keeps its brackets), and
/// editing it changes only the URL the code carries, never the saved
/// server. The code is never copied, written or shown as text; it hides
/// after 2 minutes ([clockProvider]), on "hide", when the field is edited
/// and when the sheet closes ("done", ×, Escape). Every open starts hidden.
Future<void> showConnectDeviceSheet(
  BuildContext context, {
  required SavedServer server,
}) => showDialog<void>(
  context: context,
  barrierColor: OmColors.surface0.withAlpha(184),
  builder: (_) => _ConnectDeviceSheet(server: server),
);

/// How long a shown code stays up.
const _showFor = Duration(minutes: 2);

const _sheetWidth = 560.0;
const _qrSize = 200.0;
const _progressWidth = 256.0;
const _schemeError = 'enter a url starting with http:// or https://';
const _tooLongError = 'this url is too long for a connect code.';

/// [url] in [normalizeServerUrl] form, except that an IPv6 host keeps its
/// brackets: [normalizeServerUrl] drops them, which leaves a URL that no
/// longer parses (`http://[::1]:7878` would become `http://::1:7878`).
String _sheetServerUrl(String url) {
  final normalized = normalizeServerUrl(url);
  final uri = Uri.tryParse(url.trim());
  if (uri == null || !uri.hasScheme || !uri.host.contains(':')) {
    return normalized;
  }
  final host = uri.host.toLowerCase();
  return normalized.replaceFirst('://$host', '://[$host]');
}

/// The QR's semantics label: fixed, so it never names the URL or token.
const _qrLabel = 'connect code';

class _ConnectDeviceSheet extends ConsumerStatefulWidget {
  const _ConnectDeviceSheet({required this.server});

  final SavedServer server;

  @override
  ConsumerState<_ConnectDeviceSheet> createState() =>
      _ConnectDeviceSheetState();
}

class _ConnectDeviceSheetState extends ConsumerState<_ConnectDeviceSheet> {
  late final _url = TextEditingController(
    text: _sheetServerUrl(widget.server.url),
  );

  /// The shown QR (built once per shown code), or null while hidden.
  Widget? _qr;

  /// The countdown timer while a code is shown.
  Timer? _timer;
  DateTime? _shownAt;

  /// Whole seconds left on the countdown.
  int _remaining = _showFor.inSeconds;

  /// A "show connect code" press is reading the token.
  bool _busy = false;

  /// Bumped whenever the code hides, so a token read started before then
  /// shows nothing when it finishes.
  int _generation = 0;

  bool _closing = false;

  /// The line under the field instead of the hint, or null.
  String? _error;

  /// The error is about the URL (the field draws its error ring).
  bool _urlInvalid = false;

  @override
  void dispose() {
    _generation++;
    _timer?.cancel();
    _url.dispose();
    super.dispose();
  }

  Future<void> _show() async {
    if (_busy || _qr != null) return;
    final raw = _url.text.trim();
    if (ConnectCode.serverError(raw) != null) {
      setState(() {
        _error = _schemeError;
        _urlInvalid = true;
      });
      return;
    }
    _busy = true;
    final generation = _generation;
    String? token;
    try {
      token = await ref.read(tokenStoreProvider).read(widget.server.id);
    } on Object {
      token = null;
    }
    if (!mounted || generation != _generation) return;
    _busy = false;
    if (token == null || token.isEmpty) {
      setState(() {
        _error =
            'no access token is saved for ${widget.server.name}. '
            'edit the server to add it.';
        _urlInvalid = false;
      });
      return;
    }
    final data = ConnectCode(
      server: _sheetServerUrl(raw),
      name: widget.server.name,
      token: token,
    ).encode();
    // What a phone would reject (D7 (2)), e.g. a code over 1 KB, shows
    // nothing. The URL already passed [ConnectCode.serverError], so only
    // its length can be the problem; any other reject keeps the url copy.
    final parsed = ConnectCode.parse(data);
    if (parsed is! ConnectCode) {
      setState(() {
        _error = parsed == ConnectCodeError.tooLong
            ? _tooLongError
            : _schemeError;
        _urlInvalid = true;
      });
      return;
    }
    final clock = ref.read(clockProvider);
    setState(() {
      _error = null;
      _urlInvalid = false;
      _qr = QrCodeView(data: data, size: _qrSize);
      _shownAt = clock.now();
      _remaining = _showFor.inSeconds;
      _timer = clock.periodic(const Duration(seconds: 1), _tick);
    });
  }

  void _tick(Timer timer) {
    final shownAt = _shownAt;
    if (!mounted || shownAt == null) return;
    // Ticks count up even if the wall clock goes back; a wall clock that
    // jumps ahead (the Mac slept) hides the code sooner, never later.
    final wall = ref.read(clockProvider).now().difference(shownAt).inSeconds;
    final elapsed = math.max(timer.tick, wall);
    final remaining = math.max(0, _showFor.inSeconds - elapsed);
    if (remaining == 0) {
      setState(_hide);
    } else {
      setState(() => _remaining = remaining);
    }
  }

  /// Drops the shown code and its timer, and any token read in flight.
  void _hide() {
    _generation++;
    _busy = false;
    _timer?.cancel();
    _timer = null;
    _shownAt = null;
    _qr = null;
  }

  void _onUrlChanged(String _) {
    setState(() {
      if (_qr != null || _busy) _hide();
      _error = null;
      _urlInvalid = false;
    });
  }

  void _close() {
    if (_closing) return;
    _closing = true;
    _hide();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final server = widget.server;
    final qr = _qr;
    final error = _error;
    return Center(
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          key: const Key('connect-device-sheet'),
          width: _sheetWidth,
          padding: const EdgeInsets.all(24),
          // The rings are drawn inside the box and take no layout space,
          // as on the boards (A6.2/A6.3: a 512-wide panel in 560 - 2x24).
          foregroundDecoration: BoxDecoration(
            border: Border.all(color: OmColors.line3),
            borderRadius: BorderRadius.circular(12),
          ),
          decoration: BoxDecoration(
            color: OmColors.surface2,
            borderRadius: BorderRadius.circular(12),
            boxShadow: const [
              BoxShadow(
                color: OmColors.dialogShadow,
                offset: Offset(0, 24),
                blurRadius: 60,
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 28,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'connect a phone or iPad… · ${server.name}'
                            .toUpperCase(),
                        style: _eyebrowStyle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    _CloseButton(onPressed: _close),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'scan the connect code with the Open Memex mobile app, or '
                'with the iPhone camera. it opens every vault on '
                '${server.name}.',
                style: OmType.sans(size: 14, height: 1.5, color: OmColors.fg1),
              ),
              const SizedBox(height: 18),
              SizedBox(
                height: 15,
                child: Text(
                  'server url',
                  style: OmType.mono(
                    size: 12,
                    height: 1.2,
                    color: OmColors.fg2,
                  ),
                ),
              ),
              const SizedBox(height: 7),
              _UrlField(
                controller: _url,
                invalid: _urlInvalid,
                onChanged: _onUrlChanged,
              ),
              const SizedBox(height: 7),
              if (error == null)
                Text(
                  "to reach it away from home, use the server's Tailscale "
                  'address.',
                  style: _hintStyle(OmColors.fg2),
                )
              else
                Text(
                  error,
                  key: Key(
                    _urlInvalid
                        ? 'connect-device-url-error'
                        : 'connect-device-token-error',
                  ),
                  style: _hintStyle(OmColors.danger),
                ),
              const SizedBox(height: 20),
              _CodePanel(
                child: qr == null
                    ? _LockedPanel(onShow: () => unawaited(_show()))
                    : _ShownPanel(
                        qr: qr,
                        remaining: _remaining,
                        onHide: () => setState(_hide),
                      ),
              ),
              if (qr != null) ...[
                const SizedBox(height: 16),
                _Warning(serverName: server.name),
              ],
              const SizedBox(height: 20),
              Align(
                alignment: Alignment.centerRight,
                child: _SheetButton(
                  key: const Key('connect-device-done'),
                  label: 'done',
                  onPressed: _close,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final _eyebrowStyle = OmType.mono(
  size: 11,
  weight: FontWeight.w500,
  letterSpacing: 1.6,
  color: OmColors.fg2,
  height: 1.45,
);

TextStyle _hintStyle(Color color) =>
    OmType.mono(size: 12, height: 1.5, color: color);

/// The 36 px "server url" field (pack 251): `surface3`, radius 7, a `line3`
/// ring, a 3 px `accentGlow` plus 1 px `accentSoft` ring while focused, and
/// a 1.5 px `danger` ring when [invalid].
class _UrlField extends StatefulWidget {
  const _UrlField({
    required this.controller,
    required this.invalid,
    required this.onChanged,
  });

  final TextEditingController controller;
  final bool invalid;
  final ValueChanged<String> onChanged;

  @override
  State<_UrlField> createState() => _UrlFieldState();
}

class _UrlFieldState extends State<_UrlField> {
  final _focus = FocusNode(debugLabel: 'connect-device-url');

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  void _onFocus() => setState(() {});

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final focused = _focus.hasFocus;
    final invalid = widget.invalid;
    return SizedBox(
      key: const Key('connect-device-url-field'),
      height: 36,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: OmColors.surface3,
          border: invalid
              ? Border.all(color: OmColors.danger, width: 1.5)
              : Border.all(
                  color: focused ? OmColors.accentSoft : OmColors.line3,
                ),
          borderRadius: BorderRadius.circular(7),
          boxShadow: focused && !invalid
              ? [BoxShadow(color: OmColors.accentGlow, spreadRadius: 3)]
              : null,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Center(
            child: TextField(
              controller: widget.controller,
              focusNode: _focus,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.url,
              style: OmType.mono(size: 13, height: 1.2, color: OmColors.fg0),
              cursorColor: OmColors.accent,
              cursorWidth: 1,
              onChanged: widget.onChanged,
              decoration: const InputDecoration.collapsed(hintText: null),
            ),
          ),
        ),
      ),
    );
  }
}

/// The 512x236 code panel: `surface1`, radius 10, a `line2` ring, pad 18.
class _CodePanel extends StatelessWidget {
  const _CodePanel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    height: 236,
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: OmColors.surface1,
      borderRadius: BorderRadius.circular(10),
    ),
    foregroundDecoration: BoxDecoration(
      border: Border.all(color: OmColors.line2),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Center(child: child),
  );
}

/// A6.2: the lock, what the code carries, and "show connect code".
class _LockedPanel extends StatelessWidget {
  const _LockedPanel({required this.onShow});

  final VoidCallback onShow;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      const Icon(LucideIcons.lock, size: 28, color: OmColors.fg2),
      const SizedBox(height: 12),
      SizedBox(
        width: 341,
        child: Text(
          "the code carries this server's access token. it hides after 2 "
          'minutes or when you close this sheet.',
          textAlign: TextAlign.center,
          style: OmType.sans(size: 14, height: 1.43, color: OmColors.fg2),
        ),
      ),
      // The board's 12 gap plus the button's 4 top margin.
      const SizedBox(height: 16),
      _SheetButton(
        key: const Key('connect-device-show'),
        icon: LucideIcons.qrCode,
        label: 'show connect code',
        primary: true,
        onPressed: onShow,
      ),
    ],
  );
}

/// A6.3: the QR next to "HIDES IN", the countdown, its bar and "hide".
class _ShownPanel extends StatelessWidget {
  const _ShownPanel({
    required this.qr,
    required this.remaining,
    required this.onHide,
  });

  final Widget qr;
  final int remaining;
  final VoidCallback onHide;

  @override
  Widget build(BuildContext context) {
    final secs = remaining.clamp(0, _showFor.inSeconds);
    final countdown = '${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')}';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          key: const Key('connect-device-qr'),
          container: true,
          image: true,
          label: _qrLabel,
          excludeSemantics: true,
          child: qr,
        ),
        const SizedBox(width: 20),
        SizedBox(
          width: _progressWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('HIDES IN', style: _eyebrowStyle),
              const SizedBox(height: 4),
              Text(
                countdown,
                key: const Key('connect-device-countdown'),
                style: OmType.mono(size: 28, height: 1.21, color: OmColors.fg0),
              ),
              const SizedBox(height: 8),
              _ProgressBar(fraction: secs / _showFor.inSeconds),
              const SizedBox(height: 14),
              _SheetButton(
                key: const Key('connect-device-hide'),
                icon: LucideIcons.eyeOff,
                label: 'hide',
                onPressed: onHide,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The 256x3 bar: a `surface4` track, the `accent` fill [fraction] of it.
class _ProgressBar extends StatelessWidget {
  const _ProgressBar({required this.fraction});

  final double fraction;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('connect-device-progress'),
    width: _progressWidth,
    height: 3,
    alignment: Alignment.centerLeft,
    decoration: BoxDecoration(
      color: OmColors.surface4,
      borderRadius: BorderRadius.circular(1.5),
    ),
    child: Container(
      key: const Key('connect-device-progress-fill'),
      width: _progressWidth * fraction.clamp(0.0, 1.0),
      height: 3,
      decoration: BoxDecoration(
        color: OmColors.accent,
        borderRadius: BorderRadius.circular(1.5),
      ),
    ),
  );
}

/// The warning strip under a shown code: `warnBg`, a `warn` ring at alpha
/// 64, radius 8.
class _Warning extends StatelessWidget {
  const _Warning({required this.serverName});

  final String serverName;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
    decoration: BoxDecoration(
      color: OmColors.warnBg,
      borderRadius: BorderRadius.circular(8),
    ),
    foregroundDecoration: BoxDecoration(
      border: Border.all(color: OmColors.warn.withAlpha(64)),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 2),
          child: Icon(
            LucideIcons.triangleAlert,
            size: 16,
            color: OmColors.warn,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            'anyone who scans this can read and change every vault on '
            '$serverName.',
            style: OmType.sans(size: 14, height: 1.43, color: OmColors.fg0),
          ),
        ),
      ],
    ),
  );
}

/// The header's 28x28 close button: `x` 16 `fg2`, radius 6.
class _CloseButton extends StatelessWidget {
  const _CloseButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => _Pressable(
    key: const Key('connect-device-close'),
    semanticLabel: 'close',
    tooltip: 'close',
    onPressed: onPressed,
    builder: (hover, focused) => Container(
      width: 28,
      height: 28,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: hover || focused ? OmColors.surface4 : null,
        border: focused ? Border.all(color: OmColors.accentSoft) : null,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Icon(
        LucideIcons.x,
        size: 16,
        color: hover || focused ? OmColors.fg0 : OmColors.fg2,
      ),
    ),
  );
}

/// A 34 px sheet button (pack 251): primary (`accent`, pad 14) or ghost
/// (pad 12), radius 7, an optional 16 px icon 8 before an Inter Tight 14
/// label.
class _SheetButton extends StatelessWidget {
  const _SheetButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.primary = false,
  });

  final String label;
  final VoidCallback onPressed;
  final IconData? icon;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final fg = primary ? OmColors.accentFg : OmColors.fg0;
    final icon = this.icon;
    return _Pressable(
      semanticLabel: label,
      onPressed: onPressed,
      builder: (hover, focused) => Container(
        height: 34,
        padding: EdgeInsets.symmetric(horizontal: primary ? 14 : 12),
        decoration: BoxDecoration(
          color: primary
              ? (hover ? const Color(0xFF94FFC1) : OmColors.accent)
              : (hover || focused ? OmColors.surface3 : null),
          border: focused
              ? Border.all(
                  color: primary ? OmColors.accentFg : OmColors.accent,
                  width: 2,
                  strokeAlign: BorderSide.strokeAlignInside,
                )
              : null,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 16, color: fg),
              const SizedBox(width: 8),
            ],
            Text(
              label,
              style: OmType.sans(
                size: 14,
                height: 1.2,
                weight: primary ? FontWeight.w500 : FontWeight.w400,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A keyboard and pointer button: Tab reaches it, Enter and Space press it
/// once per key press, a click presses it, and it reads as a button
/// labelled [semanticLabel]. [builder] draws it, told whether it is hovered
/// and whether the focus highlight is on it.
class _Pressable extends StatefulWidget {
  const _Pressable({
    super.key,
    required this.semanticLabel,
    required this.onPressed,
    required this.builder,
    this.tooltip,
  });

  final String semanticLabel;
  final VoidCallback onPressed;
  final Widget Function(bool hover, bool focused) builder;
  final String? tooltip;

  @override
  State<_Pressable> createState() => _PressableState();
}

class _PressableState extends State<_Pressable> {
  bool _hover = false;
  bool _focused = false;

  late final Map<Type, Action<Intent>> _actions = {
    ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: _press),
    ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
      onInvoke: _press,
    ),
  };

  Object? _press(Intent _) {
    widget.onPressed();
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final button = FocusableActionDetector(
      shortcuts: keyboardButtonShortcuts,
      actions: _actions,
      mouseCursor: SystemMouseCursors.click,
      onShowHoverHighlight: (v) => setState(() => _hover = v),
      onShowFocusHighlight: (v) => setState(() => _focused = v),
      child: Semantics(
        button: true,
        label: widget.semanticLabel,
        onTap: widget.onPressed,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: widget.builder(_hover, _focused),
        ),
      ),
    );
    final tooltip = widget.tooltip;
    return tooltip == null ? button : Tooltip(message: tooltip, child: button);
  }
}

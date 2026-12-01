import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../connect_code.dart';
import '../../state/ios_links_channel.dart';
import '../../state/mobile/qr_scanner.dart';
import '../../state/server_connect.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import 'connect_widgets.dart';
import 'manual_entry.dart';
import 'vault_list.dart';

/// "This isn't an Open Memex connect code." (Spec #248 Req 9).
const notConnectCodeText = "This isn't an Open Memex connect code.";

/// What the camera is doing.
enum _Camera { starting, running, denied }

/// Scan connect code (board A3.2, Spec #248 Req 8-10). A valid connect code
/// probes its server: connected, the server is saved under the code's name
/// and its vaults show; a failed probe opens Enter manually filled in with
/// the error. A QR that is not a connect code shows a notice and the camera
/// keeps scanning. With camera access off it offers Settings and Enter
/// manually (ruling Q11).
class ScanScreen extends ConsumerStatefulWidget {
  const ScanScreen({super.key});

  @override
  ConsumerState<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends ConsumerState<ScanScreen> {
  late final QrScanner _scanner = ref.read(qrScannerProvider)();
  StreamSubscription<String>? _detections;
  ModalRoute<Object?>? _route;

  _Camera _camera = _Camera.starting;

  /// The wrong-QR notice shows (until the next scan result or Cancel).
  bool _notice = false;

  /// A scanned code is being probed, or its vault list is open.
  bool _busy = false;

  /// Cancel, Enter manually or a failed probe left the screen: a late probe
  /// answer changes nothing.
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    _detections = _scanner.detections.listen(_onDetect);
    // Starting the camera never runs during build.
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void dispose() {
    _closed = true;
    unawaited(_detections?.cancel());
    unawaited(_scanner.stop());
    super.dispose();
  }

  Future<void> _start() async {
    if (!mounted || _closed) return;
    final access = await _scanner.start();
    if (!mounted || _closed) {
      unawaited(_scanner.stop());
      return;
    }
    setState(() {
      _camera = access == QrCameraAccess.granted
          ? _Camera.running
          : _Camera.denied;
    });
  }

  void _onDetect(String raw) {
    if (!mounted || _closed || _busy || _camera == _Camera.denied) return;
    if (!(_route?.isCurrent ?? true)) return;
    switch (ConnectCode.parse(raw)) {
      case ConnectCode code:
        unawaited(_connect(code));
      case ConnectCodeError():
        if (!_notice) setState(() => _notice = true);
    }
  }

  Future<void> _connect(ConnectCode code) async {
    _busy = true;
    setState(() => _notice = false);
    final outcome = await ref
        .read(serverConnectProvider)
        .probeAndSave(
          url: code.server,
          token: code.token,
          name: code.name,
          cancelled: () => _closed,
        );
    if (!mounted || _closed) return;
    switch (outcome) {
      case ConnectSaved(:final server):
        await _scanner.stop();
        if (!mounted || _closed) return;
        await Navigator.of(context)
            .push(connectRoute<void>(VaultListScreen(server: server)));
        // Back from the vault list: scan again. A vault that opened popped
        // this screen too.
        if (!mounted || _closed || !(_route?.isCurrent ?? false)) return;
        setState(() {
          _busy = false;
          _camera = _Camera.starting;
        });
        await _start();
      case ConnectProbeFailed(:final probe):
        _leave();
        replaceConnect(
          context,
          ManualEntryScreen(
            url: code.server,
            token: code.token,
            codeName: code.name,
            failure: probe,
          ),
        );
      case ConnectBadUrl() || ConnectUrlTaken() || ConnectCancelled():
        setState(() => _busy = false);
    }
  }

  /// Leaves the screen: a running probe is cancelled and the camera stops.
  void _leave() {
    _closed = true;
    unawaited(_scanner.stop());
  }

  void _cancel() {
    if (!(_route?.isCurrent ?? true)) return;
    _leave();
    Navigator.of(context).pop();
  }

  void _manual() {
    if (!(_route?.isCurrent ?? true)) return;
    _leave();
    replaceConnect(context, const ManualEntryScreen());
  }

  /// Open Settings was pressed and native has not answered yet: a second
  /// press in the meantime asks nothing.
  bool _openingSettings = false;

  Future<void> _openSettings() async {
    if (_openingSettings) return;
    _openingSettings = true;
    try {
      await ref.read(iosLinksChannelProvider).openSettings();
    } finally {
      _openingSettings = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final denied = _camera == _Camera.denied;
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final bottom = (58 - bottomInset).clamp(16.0, 58.0);
    return Scaffold(
      key: const Key('mobile-scan-screen'),
      backgroundColor: denied ? OmColors.surface1 : OmColors.surface2,
      body: Stack(
        children: [
          if (!denied)
            Positioned.fill(
              child: ExcludeSemantics(child: _scanner.buildPreview(context)),
            ),
          SafeArea(
            child: Column(
              children: [
                ConnectNavBar(
                  leading: ConnectNavButton(
                    key: const Key('mobile-scan-cancel'),
                    label: 'Cancel',
                    color: OmColors.fg0,
                    onTap: _cancel,
                  ),
                  title: 'Scan connect code',
                  trailing: const SizedBox(width: 44),
                ),
                Expanded(child: denied ? _deniedBody() : _scanBody()),
                Padding(
                  padding: EdgeInsets.fromLTRB(28, 12, 28, bottom),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (denied) ...[
                        ConnectButton(
                          key: const Key('mobile-scan-open-settings'),
                          label: 'Open Settings',
                          primary: true,
                          onTap: _openSettings,
                        ),
                        const SizedBox(height: 12),
                      ],
                      ConnectButton(
                        key: const Key('mobile-scan-manual'),
                        label: 'Enter manually',
                        icon: LucideIcons.keyboard,
                        fillAlpha: denied ? 255 : 230,
                        onTap: _manual,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _scanBody() => Column(
    children: [
      const SizedBox(height: 56),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: _notice
            ? const ConnectBanner(
                key: Key('mobile-scan-notice'),
                text: notConnectCodeText,
              )
            : ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 310),
                child: Text(
                  'Point the camera at the connect code on your Mac.',
                  textAlign: TextAlign.center,
                  style: OmType.sans(size: 17, height: 1.41),
                ),
              ),
      ),
      Expanded(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 240, maxHeight: 240),
            child: AspectRatio(
              aspectRatio: 1,
              child: ExcludeSemantics(
                child: CustomPaint(
                  painter: const _ViewfinderPainter(),
                  child: _busy
                      ? const Center(
                          child: SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: OmColors.accent,
                            ),
                          ),
                        )
                      : null,
                ),
              ),
            ),
          ),
        ),
      ),
    ],
  );

  Widget _deniedBody() => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(40, 164, 40, 24),
    child: Column(
      children: [
        const ExcludeSemantics(
          child: Icon(LucideIcons.camera, size: 28, color: OmColors.fg2),
        ),
        const SizedBox(height: 12),
        Text(
          'Camera access is off for Open Memex.',
          textAlign: TextAlign.center,
          style: OmType.sans(size: 17, height: 1.41),
        ),
      ],
    ),
  );
}

/// The viewfinder's four corner brackets: 30×30 L shapes of 5 px `accent`
/// strokes, no fill (pack 252, A3.2).
class _ViewfinderPainter extends CustomPainter {
  const _ViewfinderPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = OmColors.accent;
    const arm = 30.0;
    const stroke = 5.0;
    final w = size.width;
    final h = size.height;
    for (final (x, y, dx, dy) in [
      (0.0, 0.0, 1.0, 1.0),
      (w, 0.0, -1.0, 1.0),
      (0.0, h, 1.0, -1.0),
      (w, h, -1.0, -1.0),
    ]) {
      canvas
        ..drawRect(
          Rect.fromPoints(Offset(x, y), Offset(x + dx * arm, y + dy * stroke)),
          paint,
        )
        ..drawRect(
          Rect.fromPoints(Offset(x, y), Offset(x + dx * stroke, y + dy * arm)),
          paint,
        );
    }
  }

  @override
  bool shouldRepaint(_ViewfinderPainter oldDelegate) => false;
}

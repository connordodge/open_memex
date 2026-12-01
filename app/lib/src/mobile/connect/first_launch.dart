import 'dart:math' as math;

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/colors.dart';
import '../../theme/typography.dart';
import 'connect_widgets.dart';
import 'manual_entry.dart';
import 'scan_screen.dart';

/// First launch (board A3.1, Spec #248 Req 7): no saved server yet. "Scan
/// connect code" opens the scan screen, "Enter manually" opens Enter
/// manually.
class FirstLaunchScreen extends StatelessWidget {
  const FirstLaunchScreen({super.key});

  /// The width of the button group and the footer (pack 252: 334).
  static const _groupWidth = 334.0;

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    return Scaffold(
      backgroundColor: OmColors.surface1,
      body: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = math.min(_groupWidth, constraints.maxWidth - 56);
            final side = math.max(0.0, (constraints.maxWidth - width) / 2);
            return Padding(
              padding: EdgeInsets.symmetric(horizontal: side),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.only(top: 96, bottom: 24),
                      child: _top(),
                    ),
                  ),
                  // The buttons and the footer stay pinned to the bottom; at
                  // large text sizes they scroll within most of the screen,
                  // so the buttons are always on screen.
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: constraints.maxHeight * 0.65,
                    ),
                    child: SingleChildScrollView(
                      padding: EdgeInsets.only(
                        bottom: math.max(24, 58 - bottomInset) + bottomInset,
                      ),
                      child: _bottom(context),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _top() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Center(child: ConnectAppMark()),
      const SizedBox(height: 28),
      Text(
        'Open Memex',
        textAlign: TextAlign.center,
        style: OmType.serif(size: 34, height: 1.18, letterSpacing: -0.4),
      ),
      const SizedBox(height: 8),
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: Text(
            'Open a hosted vault from your vault server.',
            textAlign: TextAlign.center,
            style: OmType.sans(size: 17, height: 1.41, color: OmColors.fg1),
          ),
        ),
      ),
    ],
  );

  Widget _bottom(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ConnectButton(
        key: const Key('mobile-first-scan'),
        label: 'Scan connect code',
        icon: LucideIcons.qrCode,
        primary: true,
        onTap: () => pushConnect(context, const ScanScreen()),
      ),
      const SizedBox(height: 12),
      ConnectButton(
        key: const Key('mobile-first-manual'),
        label: 'Enter manually',
        icon: LucideIcons.keyboard,
        onTap: () => pushConnect(context, const ManualEntryScreen()),
      ),
      const SizedBox(height: 18),
      Text.rich(
        TextSpan(
          style: OmType.sans(size: 14, height: 1.43, color: OmColors.fg2),
          children: [
            const TextSpan(
              text: 'On your Mac, open the vault picker and choose ',
            ),
            TextSpan(
              text: '“connect a phone or iPad…”',
              style: OmType.sans(size: 14, height: 1.43, color: OmColors.fg0),
            ),
            const TextSpan(text: " on your server's row."),
          ],
        ),
      ),
    ],
  );
}

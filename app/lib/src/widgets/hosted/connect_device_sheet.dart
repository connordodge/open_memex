import 'package:flutter/widgets.dart';

import '../../state/settings.dart';

/// Shows "connect a phone or iPad…" (boards A6.2, A6.3) for the saved
/// [server]: its URL in an editable field and, on "show connect code", the
/// connect code as a QR for 2 minutes.
Future<void> showConnectDeviceSheet(
  BuildContext context, {
  required SavedServer server,
}) => Future.value();

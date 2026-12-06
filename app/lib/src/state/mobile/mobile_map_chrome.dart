// The phone map's chrome state (WI #372, Spec #349 R61, P2): the tab bar
// hides while a node is selected (#372) or dragged (#375).
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether the phone map hides the shell's bottom tab bar. The shell reads
/// it on its tab bar line.
final mobileMapChromeHiddenProvider = StateProvider<bool>((ref) => false);

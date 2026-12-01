import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The search route's slot (Req 22; B2 fills it): what every nav bar's
/// search button opens. The filler changes this default in place, one
/// line, so tests can still override it.
final mobileSearchSlotProvider = Provider<WidgetBuilder>(
  (ref) =>
      (_) => const SizedBox.shrink(),
);

/// The nav bar's vault chip slot (A7 fills it). Null: the nav bar shows the
/// open vault's name there. The filler changes this default in place, one
/// line.
final mobileVaultChipSlotProvider = Provider<WidgetBuilder?>((ref) => null);

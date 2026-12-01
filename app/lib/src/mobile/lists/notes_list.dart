import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What the Notes tab's "+" does (ruling Q1): B6 wires it to New note
/// (A2.6), one line. [context] is the "+" button's.
typedef MobileNewNote = void Function(BuildContext context);

/// The Notes list's `onNewNote` slot (ruling Q1). Null (unwired): the Notes
/// nav bar has no "+".
final mobileNewNoteSlotProvider = Provider<MobileNewNote?>((ref) => null);

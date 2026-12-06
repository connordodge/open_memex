// WI #259 (B2, pack 259): the parts the Mobile lists share: a list row,
// the empty and "Not loaded" states, and the async list body. WI #371 (C1,
// pack 371): the Notes and Maps tabs' shared sort control and a note's icon
// by its role.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../mind_map/mind_map_document.dart' show mindMapRole;
import '../../state/hosted_connection_state.dart';
import '../../state/hosted_identity.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../vault_access/vault_scoped.dart';

/// The map icon (pack 371, `361.md`: Lucide `network`): the Maps tab, its
/// rows and empty state, and a mind map's row on every phone surface that
/// lists notes (R69, R76).
const mobileMapIcon = LucideIcons.network;

/// A note row's icon (R69, R76): [mobileMapIcon] for a [role] of
/// `mind-map`, else `calendar` when [daily] (search marks its daily rows),
/// else `fileText`.
IconData mobileNoteIcon(String? role, {bool daily = false}) {
  if (role == mindMapRole) return mobileMapIcon;
  return daily ? LucideIcons.calendar : LucideIcons.fileText;
}

/// A row title: Inter Tight 17/1.29 `fg0`.
TextStyle mobileRowTitleStyle() =>
    OmType.sans(size: 17, height: 1.29, color: OmColors.fg0);

/// A row subtitle or preview: Inter Tight 14/1.36 `fg2`.
TextStyle mobileRowSubtitleStyle() =>
    OmType.sans(size: 14, height: 1.36, color: OmColors.fg2);

/// A row's count: JetBrains Mono 14 `fg2`.
TextStyle mobileCountStyle() =>
    OmType.mono(size: 14, height: 1.29, color: OmColors.fg2);

/// An empty state or a centred message (Q7): Inter Tight 17/1.41 `fg2`.
TextStyle mobileMessageStyle() =>
    OmType.sans(size: 17, height: 1.41, color: OmColors.fg2);

/// The trailing `chevronRight` of a row: 16 `fg2` (28 in the 200%
/// layouts).
class MobileRowChevron extends StatelessWidget {
  const MobileRowChevron({super.key, this.size = 16});

  final double size;

  @override
  Widget build(BuildContext context) =>
      Icon(LucideIcons.chevronRight, size: size, color: OmColors.fg2);
}

/// One list row: at least [minHeight] tall including its 1 px `line1`
/// divider (none without [divider]), padded [padding], one VoiceOver button
/// labelled [semanticsLabel] that runs [onTap].
class MobileListRow extends StatelessWidget {
  const MobileListRow({
    super.key,
    required this.semanticsLabel,
    required this.onTap,
    required this.child,
    this.minHeight = 52,
    this.padding = const EdgeInsets.symmetric(horizontal: 20, vertical: 7),
    this.expanded,
    this.divider = true,
  });

  final String semanticsLabel;
  final VoidCallback onTap;
  final Widget child;
  final double minHeight;
  final EdgeInsets padding;

  /// A folder row's expanded state for VoiceOver; null for other rows.
  final bool? expanded;
  final bool divider;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    expanded: expanded,
    label: semanticsLabel,
    excludeSemantics: true,
    onTap: onTap,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        constraints: BoxConstraints(minHeight: minHeight),
        padding: padding,
        decoration: BoxDecoration(
          border: divider
              ? Border(bottom: BorderSide(color: OmColors.line1))
              : null,
        ),
        alignment: Alignment.centerLeft,
        child: child,
      ),
    ),
  );
}

/// A centred message filling the content area (an empty state, search's
/// offline or no-results copy): [text] in [mobileMessageStyle], sentence
/// case, then [below] if any. Scrolls when the area is too short.
class MobileCentredMessage extends StatelessWidget {
  const MobileCentredMessage(this.text, {super.key, this.below});

  final String text;
  final Widget? below;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => SingleChildScrollView(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: constraints.maxHeight,
          minWidth: constraints.maxWidth,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  text,
                  textAlign: TextAlign.center,
                  style: mobileMessageStyle(),
                ),
                ?below,
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// `Not loaded — <server> isn't reachable` with "Retry" under it (Req 46a,
/// Key `mobile-list-not-loaded`): what a list shows when it never loaded.
///
/// Retry (Key `mobile-list-retry`) re-probes the open vault's server once
/// per press, never while its probe is in flight. When the server answers
/// the shell bumps the vault revision (B1) and the list reads again; when
/// the server was not known to be unreachable (so no bump follows), a
/// probe that answers calls [onReload] instead. With no hosted client to
/// probe with, a press calls [onReload].
class MobileListNotLoaded extends ConsumerStatefulWidget {
  const MobileListNotLoaded({super.key, required this.onReload});

  final VoidCallback onReload;

  @override
  ConsumerState<MobileListNotLoaded> createState() =>
      _MobileListNotLoadedState();
}

class _MobileListNotLoadedState extends ConsumerState<MobileListNotLoaded> {
  bool _probing = false;

  Future<void> _retry() async {
    if (_probing) return;
    final vault = ref.read(currentVaultProvider);
    if (vault is! HostedVaultRef) {
      widget.onReload();
      return;
    }
    final client = ref.read(hostedClientForServerProvider(vault.serverId));
    if (client == null) {
      // Nothing to probe with: read the list again instead.
      widget.onReload();
      return;
    }
    final before = ref.read(hostedConnectionStatusProvider(vault.serverId));
    _probing = true;
    try {
      await client.probeServer();
    } catch (_) {
      // The probe records its outcome in the connection status.
      return;
    } finally {
      _probing = false;
    }
    if (mounted && before != HostedConnectionStatus.unreachable) {
      widget.onReload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final vault = ref.watch(currentVaultProvider);
    final server = vault is HostedVaultRef
        ? ref.watch(hostedServerNameProvider(vault.serverId))
        : 'the server';
    return KeyedSubtree(
      key: const Key('mobile-list-not-loaded'),
      child: MobileCentredMessage(
        "Not loaded — $server isn't reachable",
        below: Padding(
          padding: const EdgeInsets.only(top: 12),
          child: _RetryButton(onTap: () => unawaited(_retry())),
        ),
      ),
    );
  }
}

/// The list "Retry" button: 44 high, r12, `surface3` ringed at alpha 31,
/// padded h20, Inter Tight 500 17 `fg0`.
class _RetryButton extends StatelessWidget {
  const _RetryButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    key: const Key('mobile-list-retry'),
    container: true,
    button: true,
    label: 'Retry',
    excludeSemantics: true,
    onTap: onTap,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
        decoration: BoxDecoration(
          color: OmColors.surface3,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFFFFCF0).withAlpha(31)),
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Text(
            'Retry',
            maxLines: 1,
            style: OmType.sans(
              size: 17,
              height: 1.2,
              weight: FontWeight.w500,
              color: OmColors.fg0,
            ),
          ),
        ),
      ),
    ),
  );
}

/// A list's body from its vault read [value]: [builder] with the open
/// vault's data (kept while a later read fails: the list stays under the
/// banner), else [MobileListNotLoaded] when the read failed with nothing
/// loaded, else nothing while the first read runs. [onReload] reads it
/// again.
class MobileAsyncList<T> extends ConsumerWidget {
  const MobileAsyncList({
    super.key,
    required this.value,
    required this.onReload,
    required this.builder,
  });

  final AsyncValue<VaultScoped<T>> value;
  final VoidCallback onReload;
  final Widget Function(BuildContext context, T data) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = currentVaultData(value, ref.watch(currentVaultProvider));
    if (data != null) return builder(context, data.value);
    if (value.hasError) return MobileListNotLoaded(onReload: onReload);
    return const SizedBox.shrink();
  }
}

/// The Notes and Maps lists' order: the server's "Recently edited", or
/// "A–Z".
enum MobileNotesSort { recentlyEdited, az }

/// The lists' shared sort control (WI #371: the Notes and Maps tabs), keyed
/// by its list (`mobile-notes-sort`, `mobile-maps-sort`): "Recently edited" |
/// "A–Z", drawn 34 high (`surface3`, r8, padded 2; pack 371) inside a 44 pt
/// target; each segment is a VoiceOver button marked selected when chosen.
class MobileSortControl extends StatelessWidget {
  const MobileSortControl({
    super.key,
    required this.sort,
    required this.onChanged,
  });

  final MobileNotesSort sort;
  final ValueChanged<MobileNotesSort> onChanged;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 44),
    child: Stack(
      children: [
        Positioned.fill(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: OmColors.surface3,
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (value, label) in const [
                  (MobileNotesSort.recentlyEdited, 'Recently edited'),
                  (MobileNotesSort.az, 'A–Z'),
                ])
                  Expanded(
                    child: _SortSegment(
                      label: label,
                      selected: sort == value,
                      onTap: () => onChanged(value),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

/// One segment: a 44 pt target holding the 30 high pill (`surface5`, r6,
/// `fg0` when selected; else `fg1` on the control's fill), Inter Tight 500
/// 14/1.2.
class _SortSegment extends StatelessWidget {
  const _SortSegment({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    selected: selected,
    label: label,
    excludeSemantics: true,
    onTap: onTap,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Container(
            constraints: const BoxConstraints(minHeight: 30),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: selected ? OmColors.surface5 : null,
              borderRadius: BorderRadius.circular(6),
            ),
            alignment: Alignment.center,
            child: Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: OmType.sans(
                size: 14,
                height: 1.2,
                weight: FontWeight.w500,
                color: selected ? OmColors.fg0 : OmColors.fg1,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

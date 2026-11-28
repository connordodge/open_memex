// WI #217 (Spec #197 R67; design pack 217, board A4 · 4): the notice the
// hosted Connect tab shows above the token label when the vault server is
// older than the agent-token route.
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../state/url_opener.dart';
import '../../../theme/colors.dart';
import '../../../theme/typography.dart';

/// The notice's title, sans 13 fg0.
const olderServerNoticeTitle =
    'Update the vault server to give agents their own token.';

const _body =
    'Until then these snippets carry your access token. After the update, '
    'copy them again and rotate the access token: ';
const _docsLabel = 'docs/hosted-vault.md';

/// A `warnBg` box (1 px `warn` at alpha 69, radius 6, padding 10 / 12) with
/// a 16 px `triangleAlert` in `warn`, 10 px from [olderServerNoticeTitle]
/// over its body (sans 12.5 fg1). The body's `docs/hosted-vault.md` is an
/// `info` underlined link that opens [docsUrl] through `urlOpenerProvider`.
class ConnectOlderServerNotice extends ConsumerStatefulWidget {
  const ConnectOlderServerNotice({super.key, required this.docsUrl});

  final String docsUrl;

  @override
  ConsumerState<ConnectOlderServerNotice> createState() =>
      _ConnectOlderServerNoticeState();
}

class _ConnectOlderServerNoticeState
    extends ConsumerState<ConnectOlderServerNotice> {
  late final _link = TapGestureRecognizer()..onTap = _open;

  void _open() => unawaited(ref.read(urlOpenerProvider).open(widget.docsUrl));

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: OmColors.warnBg,
          border: Border.all(color: OmColors.warn.withAlpha(69)),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 1),
              child: Icon(
                LucideIcons.triangleAlert,
                size: 16,
                color: OmColors.warn,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    olderServerNoticeTitle,
                    style: OmType.sans(
                      size: 13,
                      height: 1.45,
                      color: OmColors.fg0,
                    ),
                  ),
                  Text.rich(
                    TextSpan(
                      text: _body,
                      children: [
                        TextSpan(
                          text: _docsLabel,
                          recognizer: _link,
                          mouseCursor: SystemMouseCursors.click,
                          style: const TextStyle(
                            color: OmColors.info,
                            decoration: TextDecoration.underline,
                            decorationColor: OmColors.info,
                          ),
                        ),
                      ],
                    ),
                    style: OmType.sans(
                      size: 12.5,
                      height: 1.5,
                      color: OmColors.fg1,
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

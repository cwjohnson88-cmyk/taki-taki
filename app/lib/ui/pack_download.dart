/// Asking for, and showing, a language-audio download.
///
/// The app ships with no language audio (see [PackAudioStore]). A language's
/// clips arrive here: silently for the user's OWN language on first run, and by
/// explicit consent for anyone else's — a download is the user's data and their
/// money on a roaming SIM, so it is never started behind their back.
library;

import 'package:flutter/material.dart';

import '../i18n/i18n.dart';
import '../pipeline/adapters/pack_audio_store.dart';
import '../pipeline/pipeline_events.dart' show LangCode;
import '../taki.dart';

String _mb(int? bytes) =>
    bytes == null ? '' : '${(bytes / 1048576).toStringAsFixed(1)} MB';

/// Make sure [code]'s audio is on the device.
///
/// With [ask] true (the default) the user is shown the size and can decline.
/// With it false the download just starts — only correct for the user's own
/// language during onboarding, which they implicitly asked for by choosing it.
///
/// Returns true when the pack is present afterwards. Never throws: a refused or
/// failed download simply means the app synthesizes those clips at runtime, so
/// every caller can ignore the result.
Future<bool> ensurePackWithUi(
  BuildContext context,
  LangCode code, {
  bool ask = true,
}) async {
  if (!PackAudioStore.enabled) return false;
  if (await PackAudioStore.instance.isInstalled(code)) return true;
  // Already compiled into the app (a travel/offline build)? Then there is
  // nothing to fetch — don't offer to download bytes the user already has.
  if (await PackAudioStore.instance.hasBundledAudio(code)) return true;
  if (!context.mounted) return false;

  final int? bytes = await PackAudioStore.instance.downloadBytes(code);
  // Not in the manifest = not published for this language. Nothing to offer.
  if (bytes == null) return false;
  if (!context.mounted) return false;

  final String label = languageLabel(code);
  if (ask) {
    final bool ok = await showDialog<bool>(
          context: context,
          builder: (BuildContext ctx) => AlertDialog(
            backgroundColor: T.surface,
            title: Text(trv('pack_downloadTitle', <String, String>{'lang': label}),
                style: TextStyle(
                    fontFamily: 'Sora',
                    fontWeight: FontWeight.w800,
                    color: T.text)),
            content: Text(
                trv('pack_downloadBody', <String, String>{'size': _mb(bytes)}),
                style: TextStyle(color: T.subtext)),
            actions: <Widget>[
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(tr('common_notNow'))),
              FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(tr('pack_download'))),
            ],
          ),
        ) ??
        false;
    if (!ok || !context.mounted) return false;
  }

  return _runWithProgress(context, code, label);
}

/// Modal, non-dismissible progress. Non-dismissible on purpose: popping the
/// route mid-extract would leave the dialog's state orphaned, and the download
/// is seconds, not minutes.
Future<bool> _runWithProgress(
    BuildContext context, LangCode code, String label) async {
  final ValueNotifier<double> pct = ValueNotifier<double>(0);
  final NavigatorState nav = Navigator.of(context, rootNavigator: true);
  // Held so we can wait for the route to be GONE before disposing [pct] — the
  // ValueListenableBuilder is still attached during the pop animation, and
  // disposing a notifier out from under a live listener throws.
  final Future<void> dialogClosed = showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (BuildContext ctx) => AlertDialog(
      backgroundColor: T.surface,
      content: Row(
        children: <Widget>[
          SizedBox(
            width: 28,
            height: 28,
            child: ValueListenableBuilder<double>(
              valueListenable: pct,
              // Indeterminate until the server reports a length, so the ring
              // never sits frozen at 0% on a chunked response.
              builder: (_, double v, __) => CircularProgressIndicator(
                  strokeWidth: 3, value: v > 0 ? v : null),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Text(trv('pack_downloading', <String, String>{'lang': label}),
                style: TextStyle(color: T.text)),
          ),
        ],
      ),
    ),
  );

  final bool ok = await PackAudioStore.instance.ensure(
    code,
    onProgress: (PackProgress p) {
      if (!p.done) pct.value = p.fraction;
    },
  );

  if (nav.mounted) nav.pop();
  await dialogClosed;
  pct.dispose();
  return ok;
}

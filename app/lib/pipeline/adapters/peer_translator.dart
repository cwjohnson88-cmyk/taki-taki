/// Translate by asking the phone you're connected to — the Buddy-Pass.
///
/// THE PROBLEM THIS SOLVES: you subscribe, you meet someone, they install the
/// app. They get their own free languages, but only the OFFLINE quality. To
/// actually talk properly they'd need to buy in, in the middle of meeting you.
///
/// THE SHAPE WE DID NOT BUILD: a gift pass carried on a QR code. A pass minted
/// on your phone cannot be signed — no private key can ship inside an app — so
/// the code is forgeable by anyone who sees its format, and every forged pass
/// spends the operator's cloud budget. There is no local fix; it needs a server
/// to sign, which this product deliberately does not have.
///
/// SO: nothing is granted and nothing is transferred. Your friend's phone sends
/// its text over the link you already have; YOUR phone translates it on YOUR
/// subscription and sends the answer back. There is no token, therefore nothing
/// to forge. It works only while you're together — which is exactly the moment
/// it's for.
///
/// The request is TEXT, never audio: recognition stays on the speaker's own
/// device (their mic, their language), so this is minutes of translation, not a
/// streamed microphone — and "text is the privacy firewall" (CLAUDE.md §3)
/// still holds, because only text crosses the link.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../pipeline_events.dart';
import '../translator.dart';

/// Wire keys for the ask/answer pair. Short because every frame carries them.
abstract final class PeerMt {
  /// Request: `{tq:1, id, o:<text>, sl, tl}`
  static const String request = 'tq';

  /// Answer: `{ta:1, id, t:<translated>}` — `t` absent/empty means "I couldn't".
  static const String answer = 'ta';

  /// Handshake flag: `{hs:1, …, share:1}` — "I can translate for you".
  static const String shares = 'share';
}

class PeerTranslator implements Translator {
  PeerTranslator({
    required this.send,
    this.timeout = const Duration(seconds: 8),
  });

  /// Puts one JSON frame on the wire to the connected peer.
  final Future<void> Function(String json) send;

  /// A peer might be walking out of range, backgrounded, or simply slow. The
  /// caller falls back to its own offline engine when this expires — a late
  /// answer is worse than a quick mediocre one in live conversation.
  final Duration timeout;

  int _nextId = 1;
  final Map<int, Completer<String>> _pending = <int, Completer<String>>{};

  /// Feed every inbound peer message here. Returns true if it was consumed.
  bool handleMessage(Map<String, dynamic> m) {
    if (m[PeerMt.answer] != 1) return false;
    final int? id = (m['id'] as num?)?.toInt();
    if (id == null) return true;
    final Completer<String>? c = _pending.remove(id);
    if (c != null && !c.isCompleted) c.complete((m['t'] as String?) ?? '');
    return true;
  }

  /// Fail every outstanding request — call on disconnect so nothing hangs until
  /// its timeout after the peer is already gone.
  void abortAll() {
    for (final Completer<String> c in _pending.values) {
      if (!c.isCompleted) c.complete('');
    }
    _pending.clear();
  }

  @override
  Stream<MtEvent> translate(
      String text, LangCode sourceLang, LangCode targetLang) async* {
    final int id = _nextId++;
    final Completer<String> c = Completer<String>();
    _pending[id] = c;
    try {
      await send(jsonEncode(<String, dynamic>{
        PeerMt.request: 1,
        'id': id,
        'o': text,
        'sl': sourceLang,
        'tl': targetLang,
      }));
      final String t = await c.future.timeout(timeout, onTimeout: () {
        debugPrint('[buddy] peer did not answer in time');
        return '';
      });
      if (t.isEmpty) {
        // Empty is a REFUSAL, not an answer. Throwing lets the hybrid fall
        // through to the local engine exactly as it does for a dead cloud —
        // yielding an empty MtFinal would render as a blank message instead.
        throw StateError('peer could not translate');
      }
      yield MtFinal(t);
    } finally {
      _pending.remove(id);
    }
  }
}

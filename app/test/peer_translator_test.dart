/// Buddy-Pass wire protocol.
///
/// The failure modes matter more than the happy path: this runs live, between
/// two phones, one of which may walk away mid-sentence. Every failure has to
/// end up back on the local engine quickly rather than hanging the conversation.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:translation_app/pipeline/adapters/peer_translator.dart';
import 'package:translation_app/pipeline/pipeline_events.dart';

void main() {
  late List<Map<String, dynamic>> sent;
  late PeerTranslator t;

  setUp(() {
    sent = <Map<String, dynamic>>[];
    t = PeerTranslator(
      send: (String json) async =>
          sent.add(jsonDecode(json) as Map<String, dynamic>),
      timeout: const Duration(milliseconds: 300),
    );
  });

  Future<String> ask(String text, {void Function()? afterSend}) async {
    final Future<String> f = t
        .translate(text, 'en', 'th')
        .where((MtEvent e) => e is MtFinal)
        .cast<MtFinal>()
        .map((MtFinal e) => e.text)
        .first;
    await Future<void>.delayed(Duration.zero); // let the request go out
    afterSend?.call();
    return f;
  }

  test('sends a well-formed request and returns the peer answer', () async {
    final Future<String> got = ask('hello', afterSend: () {
      expect(sent.single[PeerMt.request], 1);
      expect(sent.single['o'], 'hello');
      expect(sent.single['sl'], 'en');
      expect(sent.single['tl'], 'th');
      t.handleMessage(<String, dynamic>{
        PeerMt.answer: 1,
        'id': sent.single['id'],
        't': 'สวัสดี',
      });
    });
    expect(await got, 'สวัสดี');
  });

  test('answers are matched by id, so replies may arrive out of order',
      () async {
    final Future<String> a = t
        .translate('one', 'en', 'th')
        .cast<MtFinal>()
        .map((MtFinal e) => e.text)
        .first;
    final Future<String> b = t
        .translate('two', 'en', 'th')
        .cast<MtFinal>()
        .map((MtFinal e) => e.text)
        .first;
    await Future<void>.delayed(Duration.zero);
    expect(sent.length, 2);
    // Reply to the SECOND first.
    t.handleMessage(
        <String, dynamic>{PeerMt.answer: 1, 'id': sent[1]['id'], 't': 'B'});
    t.handleMessage(
        <String, dynamic>{PeerMt.answer: 1, 'id': sent[0]['id'], 't': 'A'});
    expect(await a, 'A');
    expect(await b, 'B');
  });

  test('an empty answer THROWS so the caller falls back locally', () async {
    // Empty means "I can't" — yielding it would render a blank message.
    expect(
      ask('hello', afterSend: () {
        t.handleMessage(<String, dynamic>{
          PeerMt.answer: 1,
          'id': sent.single['id'],
          't': '',
        });
      }),
      throwsA(isA<StateError>()),
    );
  });

  test('a silent peer times out rather than hanging the conversation',
      () async {
    expect(ask('hello'), throwsA(isA<StateError>()));
    await Future<void>.delayed(const Duration(milliseconds: 400));
  });

  test('abortAll releases everything when the peer disconnects', () async {
    final Future<String> f = ask('hello', afterSend: t.abortAll);
    expect(f, throwsA(isA<StateError>()));
  });

  test('unrelated messages are not consumed', () {
    expect(t.handleMessage(<String, dynamic>{'hs': 1}), isFalse);
    expect(t.handleMessage(<String, dynamic>{'talk': 1}), isFalse);
    expect(t.handleMessage(<String, dynamic>{PeerMt.answer: 1, 'id': 99}),
        isTrue,
        reason: 'an answer for an unknown id is still ours to swallow');
  });
}

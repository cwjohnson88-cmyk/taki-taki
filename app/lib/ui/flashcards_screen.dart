/// Flashcards — the learning content of a language pack: alphabet, numbers, word
/// decks, classifiers, tones, and culture notes. Tap a card to hear it (TTS).
/// Loads the bundled pack for the chosen language. See docs/language-pack-spec.md.
library;

import 'package:flutter/material.dart';

import '../app_prefs.dart';
import '../brand.dart';
import '../languages.dart';
import '../net/net_status.dart';
import '../packs/language_pack.dart';
import '../pipeline/adapters/google_cloud_tts.dart';
import '../pipeline/adapters/hybrid_synthesizer.dart';
import '../pipeline/adapters/offline_synthesizer.dart';
import '../pipeline/synthesizer.dart';

class FlashcardsScreen extends StatefulWidget {
  const FlashcardsScreen({super.key, required this.prefs, required this.lang});
  final AppPrefs prefs;
  final String lang; // pack/target language code (e.g. 'th')

  @override
  State<FlashcardsScreen> createState() => _FlashcardsScreenState();
}

enum _Section {
  alphabet,
  numbers,
  words,
  expressions,
  classifiers,
  grammar,
  tones,
  culture
}

class _FlashcardsScreenState extends State<FlashcardsScreen> {
  LanguagePack? _pack;
  bool _loading = true;
  _Section _section = _Section.alphabet;

  late final Synthesizer _tts = HybridSynthesizer(
    GoogleCloudTts(() => widget.prefs.googleApiKey,
        gain: () => widget.prefs.volumeBoost),
    OfflineSynthesizer(),
    () => widget.prefs.googleApiKey.isNotEmpty && NetStatus.instance.isOnline,
  );

  @override
  void initState() {
    super.initState();
    LanguagePack.loadBundled(widget.lang).then((LanguagePack? p) {
      if (mounted) {
        setState(() {
          _pack = p;
          _loading = false;
        });
      }
    });
  }

  @override
  void dispose() {
    _tts.stop();
    super.dispose();
  }

  void _say(String text) {
    if (text.trim().isEmpty) return;
    _tts.stop();
    _tts
        .speak(text, widget.lang, voiceGender: widget.prefs.ownerGender)
        .listen((_) {}, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    final LanguagePack? p = _pack;
    return KFrame(
      title: p == null ? 'Flashcards' : '${p.name} cards',
      onBack: () => Navigator.of(context).pop(),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: K.gold))
          : p == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Text(
                      'No flashcard pack installed for ${languageName(widget.lang)} yet.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          color: K.navyMuted, fontSize: 16, height: 1.5),
                    ),
                  ),
                )
              : Column(
                  children: [
                    _sectionBar(p),
                    Expanded(child: _body(p)),
                  ],
                ),
    );
  }

  Widget _sectionBar(LanguagePack p) {
    // Only show sections that have content; the pronunciation tab is labelled
    // per-pack ("Tones" for Thai, "Sounds" for Spanish, etc.).
    final List<MapEntry<_Section, String>> labels = <MapEntry<_Section, String>>[
      if (p.alphabet.isNotEmpty) const MapEntry(_Section.alphabet, 'Alphabet'),
      if (p.numbers.isNotEmpty) const MapEntry(_Section.numbers, 'Numbers'),
      if (p.vocab.isNotEmpty) const MapEntry(_Section.words, 'Words'),
      if (p.expressions.isNotEmpty)
        const MapEntry(_Section.expressions, 'Expressions'),
      if (p.classifiers.isNotEmpty)
        const MapEntry(_Section.classifiers, 'Classifiers'),
      if (p.grammar.isNotEmpty) MapEntry(_Section.grammar, p.grammarLabel),
      if (p.pronunciation.isNotEmpty) MapEntry(_Section.tones, p.pronLabel),
      if (p.culture.isNotEmpty) const MapEntry(_Section.culture, 'Culture'),
    ];
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        children: labels.map((e) {
          final bool active = _section == e.key;
          return Padding(
            padding: const EdgeInsets.only(right: 8, top: 8, bottom: 8),
            child: InkWell(
              onTap: () => setState(() => _section = e.key),
              borderRadius: BorderRadius.circular(K.rPill),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: active ? K.gold : Colors.transparent,
                  borderRadius: BorderRadius.circular(K.rPill),
                  border: Border.all(color: K.gold, width: K.boxBorder),
                ),
                child: Text(e.value,
                    style: TextStyle(
                        color: active ? K.navy : K.cream,
                        fontSize: 15,
                        fontWeight: FontWeight.w700)),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _body(LanguagePack p) {
    switch (_section) {
      case _Section.alphabet:
        return GridView.count(
          crossAxisCount: 3,
          padding: const EdgeInsets.all(12),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 0.92,
          children: p.alphabet
              .map((a) => _tapCard(
                    // Speak the WHOLE letter name (e.g. ก ไก่ -> "gɔɔ gài").
                    onTap: () => _say(a.name),
                    child: Stack(
                      children: [
                        if (a.sound.isNotEmpty)
                          Positioned(
                            top: 6,
                            right: 6,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: K.gold,
                                borderRadius: BorderRadius.circular(K.rPill),
                              ),
                              child: Text(a.sound,
                                  style: const TextStyle(
                                      color: K.navy,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800)),
                            ),
                          ),
                        Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(a.glyph,
                                  style: const TextStyle(
                                      color: K.navy,
                                      fontSize: 38,
                                      fontWeight: FontWeight.w700)),
                              const SizedBox(height: 2),
                              Text(a.pron,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      color: K.blue, fontSize: 12)),
                              Text(a.exMeaning,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      color: K.creamMuted, fontSize: 11)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ))
              .toList(),
        );
      case _Section.numbers:
        return _list(p.numbers
            .map((n) => _rowCard(
                  big: '${n.value}',
                  target: n.word,
                  pron: n.pron,
                  onTap: () => _say(n.word),
                ))
            .toList());
      case _Section.words:
        final List<Widget> items = <Widget>[];
        p.vocabByDeck.forEach((String deck, List<VocabCard> cards) {
          items.add(_deckHeader(deck));
          items.addAll(cards.map((v) => _rowCard(
                target: v.target,
                en: v.en,
                pron: v.pron,
                onTap: () => _say(v.target),
              )));
        });
        return _list(items);
      case _Section.expressions:
        return _list(p.expressions
            .map((x) => _rowCard(
                  target: x.target,
                  en: x.en,
                  pron: x.pron,
                  onTap: () => _say(x.target),
                ))
            .toList());
      case _Section.grammar:
        return _list(p.grammar
            .map((g) => _rowCard(
                  target: g.topic,
                  en: g.detail,
                  sub: g.ex.isEmpty
                      ? null
                      : (g.exPron.isEmpty ? g.ex : '${g.ex}  (${g.exPron})'),
                  onTap: () => _say(g.ex.isEmpty ? g.topic : g.ex),
                ))
            .toList());
      case _Section.classifiers:
        return _list(p.classifiers
            .map((c) => _rowCard(
                  big: c.classifier,
                  en: c.use,
                  pron: c.pron,
                  sub: c.ex.isEmpty ? null : '${c.ex}  (${c.exEn})',
                  onTap: () => _say(c.ex.isEmpty ? c.classifier : c.ex),
                ))
            .toList());
      case _Section.tones:
        return _list(p.pronunciation
            .map((t) => _rowCard(
                  target: t.sound,
                  en: t.desc,
                  sub: t.ex.isEmpty ? null : '${t.ex}  (${t.exPron})',
                  onTap: () => _say(t.ex),
                ))
            .toList());
      case _Section.culture:
        return _list(p.culture
            .map((c) => Container(
                  margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: K.cream,
                    borderRadius: BorderRadius.circular(K.rBox),
                    border: Border.all(color: K.gold, width: K.boxBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(c.topic,
                          style: const TextStyle(
                              color: K.navy,
                              fontSize: 16,
                              fontWeight: FontWeight.w700)),
                      const SizedBox(height: 4),
                      Text(c.tip,
                          style: const TextStyle(
                              color: K.navyMuted, fontSize: 14, height: 1.35)),
                    ],
                  ),
                ))
            .toList());
    }
  }

  Widget _list(List<Widget> children) => ListView(
        padding: const EdgeInsets.fromLTRB(0, 4, 0, 16),
        children: children,
      );

  Widget _deckHeader(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
        child: Text(text.toUpperCase(),
            style: const TextStyle(
                color: K.gold, fontSize: 13, fontWeight: FontWeight.w700)),
      );

  Widget _tapCard({required Widget child, required VoidCallback onTap}) =>
      InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(K.rBox),
        child: Container(
          decoration: BoxDecoration(
            color: K.cream,
            borderRadius: BorderRadius.circular(K.rBox),
            border: Border.all(color: K.gold, width: K.boxBorder),
          ),
          child: child,
        ),
      );

  Widget _rowCard({
    String? big,
    String? target,
    String? en,
    String? pron,
    String? sub,
    required VoidCallback onTap,
  }) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: _tapCard(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(13),
          child: Row(
            children: [
              if (big != null) ...[
                SizedBox(
                  width: 54,
                  child: Text(big,
                      style: const TextStyle(
                          color: K.navy,
                          fontSize: 26,
                          fontWeight: FontWeight.w700)),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (target != null)
                      Text(target,
                          style: const TextStyle(
                              color: K.navy,
                              fontSize: 19,
                              fontWeight: FontWeight.w600)),
                    if (pron != null && pron.isNotEmpty)
                      Text(pron,
                          style: const TextStyle(color: K.blue, fontSize: 13)),
                    if (en != null && en.isNotEmpty)
                      Text(en,
                          style: const TextStyle(
                              color: K.creamMuted, fontSize: 13)),
                    if (sub != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(sub,
                            style: const TextStyle(
                                color: K.navyMuted, fontSize: 13)),
                      ),
                  ],
                ),
              ),
              const Icon(Icons.volume_up, color: K.gold, size: 24),
            ],
          ),
        ),
      ),
    );
  }
}

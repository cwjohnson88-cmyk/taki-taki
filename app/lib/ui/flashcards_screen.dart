/// Flashcards — the learning content of a language pack: alphabet, numbers, word
/// decks, expressions, questions, grammar, tones/sounds and culture notes. Tap a
/// card to hear it (TTS). Loads the bundled pack. See docs/language-pack-spec.md.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../app_prefs.dart';
import '../brand.dart';
import '../languages.dart';
import '../packs/language_pack.dart';
import '../pipeline/adapters/google_cloud_tts.dart';
import '../pipeline/adapters/hybrid_synthesizer.dart';
import '../pipeline/adapters/offline_synthesizer.dart';
import '../pipeline/preparable.dart';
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
  questions,
  classifiers,
  grammar,
  tones,
  culture
}

class _FlashcardsScreenState extends State<FlashcardsScreen> {
  LanguagePack? _pack;
  bool _loading = true;
  bool _nonLatin = false; // strip Latin glosses from speech for non-Latin scripts
  _Section _section = _Section.alphabet;
  String? _playingKey; // which card is currently lit / playing
  StreamSubscription<dynamic>? _sub;

  Timer? _clearTimer;

  late final GoogleCloudTts _cloud = GoogleCloudTts(
      () => widget.prefs.googleApiKey,
      gain: () => widget.prefs.volumeBoost);

  // Gate on key only (not connectivity): the cloud adapter serves cached clips
  // offline and throws fast on an uncached-offline miss so the device voice can
  // take over. So online OR offline-but-cached = full cloud quality.
  late final Synthesizer _tts = HybridSynthesizer(
    _cloud,
    OfflineSynthesizer(),
    () => widget.prefs.googleApiKey.isNotEmpty,
  );

  @override
  void initState() {
    super.initState();
    LanguagePack.loadBundled(widget.lang).then((LanguagePack? p) {
      if (!mounted) return;
      setState(() {
        _pack = p;
        _nonLatin = p != null && p.script.toLowerCase() != 'latin';
        _loading = false;
      });
      if (p != null) {
        // Warm the cloud voice list so the FIRST tap doesn't pay the voices HTTP.
        if (_tts is Preparable) {
          (_tts as Preparable).prepare(<String>[widget.lang]);
        }
        // Cache the WHOLE pack on-device (background, one-time) so every card
        // plays instantly and fully offline afterwards. Skips already-cached.
        _cloud.prefetch(_allSpokenTexts(p), widget.lang,
            voiceGender: widget.prefs.ownerGender);
      }
    });
  }

  @override
  void dispose() {
    _clearTimer?.cancel();
    _sub?.cancel();
    _tts.stop();
    super.dispose();
  }

  /// Clean text for speech: drop "(english glosses)", never read a "/" (speak the
  /// words with a short pause), and for non-Latin scripts drop stray Latin so e.g.
  /// Russian Sounds and Spanish gender read only the target word.
  String _clean(String s, {bool stripLatin = true}) {
    s = s.replaceAll(RegExp(r'\([^)]*\)'), ' '); // parenthetical glosses
    s = s.replaceAll(RegExp(r'\s*[/|]\s*'), ', '); // slash -> pause, not "slash"
    // Drop stray Latin (English glosses) for non-Latin scripts — but NOT for
    // alphabet names, which must be spoken verbatim (a Latin look-alike letter
    // name would otherwise be stripped to silence).
    if (_nonLatin && stripLatin) s = s.replaceAll(RegExp(r'[A-Za-z]+'), ' ');
    s = s.replaceAll(RegExp(r'(,\s*)+,'), ', '); // collapse repeated commas
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    s = s.replaceAll(RegExp(r'^[\s,]+|[\s,]+$'), '');
    return s;
  }

  Future<void> _say(String key, String raw, {bool stripLatin = true}) async {
    final String text = _clean(raw, stripLatin: stripLatin);
    debugPrint('[TTSLOG] === TAP key=$key raw="$raw" clean="$text" ===');
    if (text.isEmpty) {
      debugPrint('[TTSLOG] cleaned text EMPTY -> nothing to say');
      return;
    }
    // Fully tear down the previous clip BEFORE starting the next, so a quick tap
    // (or a very short clip like a single letter) can't be cut off by a stop that
    // lands mid-play.
    await _sub?.cancel();
    _sub = null;
    await _tts.stop();
    debugPrint('[TTSLOG] stopped previous, starting speak');
    if (!mounted) return;
    setState(() => _playingKey = key);
    void clear() {
      _clearTimer?.cancel();
      if (mounted && _playingKey == key) setState(() => _playingKey = null);
    }

    // SoundPool doesn't always emit a completion event, so clear the highlight on
    // a timer too (the audio still plays; this just un-highlights the card).
    _clearTimer?.cancel();
    _clearTimer = Timer(const Duration(seconds: 6), clear);
    _sub = _tts
        .speak(text, widget.lang, voiceGender: widget.prefs.ownerGender)
        .listen((_) {}, onError: (_) => clear(), onDone: clear);
  }

  /// Every distinct phrase the cards can speak — used to pre-cache the pack so it
  /// works offline. Mirrors the onTap text of each section (cleaned the same way).
  List<String> _allSpokenTexts(LanguagePack p) {
    final Set<String> out = <String>{};
    void add(String raw, {bool stripLatin = true}) {
      final String c = _clean(raw, stripLatin: stripLatin);
      if (c.isNotEmpty) out.add(c);
    }

    for (final AlphabetCard a in p.alphabet) {
      add(a.name, stripLatin: false);
    }
    for (final NumberCard n in p.numbers) {
      add(n.word);
    }
    for (final VocabCard v in p.vocab) {
      add(v.target);
    }
    for (final ExpressionCard x in p.expressions) {
      add(x.target);
    }
    for (final ExpressionCard x in p.questions) {
      add(x.target);
    }
    for (final GrammarNote g in p.grammar) {
      add(g.ex.isEmpty ? g.topic : g.ex);
    }
    for (final ClassifierCard c in p.classifiers) {
      add(c.ex.isEmpty ? c.classifier : c.ex);
    }
    for (final ToneNote t in p.pronunciation) {
      add(t.ex.isEmpty ? t.sound : t.ex);
    }
    return out.toList();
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
    // Only show sections that have content; pronunciation/grammar tabs are
    // labelled per-pack ("Tones"/"Sounds", "Gender"/"Grammar").
    final List<MapEntry<_Section, String>> labels = <MapEntry<_Section, String>>[
      if (p.alphabet.isNotEmpty) const MapEntry(_Section.alphabet, 'Alphabet'),
      if (p.numbers.isNotEmpty) const MapEntry(_Section.numbers, 'Numbers'),
      if (p.vocab.isNotEmpty) const MapEntry(_Section.words, 'Words'),
      if (p.expressions.isNotEmpty)
        const MapEntry(_Section.expressions, 'Expressions'),
      if (p.questions.isNotEmpty)
        const MapEntry(_Section.questions, 'Questions'),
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
          children: p.alphabet.asMap().entries.map((e) {
            final AlphabetCard a = e.value;
            final String key = 'a${e.key}';
            return _tapCard(
              selected: _playingKey == key,
              // Speak ONLY the letter's name/sound — never the example word it
              // represents. (Thai letter names traditionally include their word,
              // e.g. ก ไก่ — that's correct; Latin/Cyrillic names are bare.)
              // stripLatin:false so a name is spoken verbatim, never silenced.
              onTap: () => _say(key, a.name, stripLatin: false),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Center(
                  // scaleDown so the glyph+sound+name+meaning never overflow the
                  // cell (no Flutter "bottom overflowed" stripe).
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(a.glyph,
                            style: const TextStyle(
                                color: K.navy,
                                fontSize: 34,
                                fontWeight: FontWeight.w700)),
                        if (a.sound.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(a.sound,
                                style: const TextStyle(
                                    color: K.gold,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800)),
                          ),
                        Text(a.pron,
                            style:
                                const TextStyle(color: K.blue, fontSize: 12)),
                        Text(a.exMeaning,
                            style: const TextStyle(
                                color: K.creamMuted, fontSize: 11)),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        );
      case _Section.numbers:
        return _list(p.numbers.asMap().entries.map((e) {
          final NumberCard n = e.value;
          final String key = 'n${e.key}';
          return _rowCard(
            big: '${n.value}',
            bigWidth: 96, // wide enough that 1000000 stays on ONE line
            target: n.word,
            pron: n.pron,
            selected: _playingKey == key,
            onTap: () => _say(key, n.word),
          );
        }).toList());
      case _Section.words:
        final List<Widget> items = <Widget>[];
        int i = 0;
        p.vocabByDeck.forEach((String deck, List<VocabCard> cards) {
          items.add(_deckHeader(deck));
          for (final VocabCard v in cards) {
            final String key = 'w${i++}';
            items.add(_rowCard(
              target: v.target,
              en: v.en,
              pron: v.pron,
              selected: _playingKey == key,
              onTap: () => _say(key, v.target),
            ));
          }
        });
        return _list(items);
      case _Section.expressions:
        return _list(p.expressions.asMap().entries.map((e) {
          final ExpressionCard x = e.value;
          final String key = 'x${e.key}';
          return _rowCard(
            target: x.target,
            en: x.en,
            pron: x.pron,
            selected: _playingKey == key,
            onTap: () => _say(key, x.target),
          );
        }).toList());
      case _Section.questions:
        return _list(p.questions.asMap().entries.map((e) {
          final ExpressionCard x = e.value;
          final String key = 'q${e.key}';
          return _rowCard(
            target: x.target,
            en: x.en,
            pron: x.pron,
            selected: _playingKey == key,
            onTap: () => _say(key, x.target),
          );
        }).toList());
      case _Section.grammar:
        return _list(p.grammar.asMap().entries.map((e) {
          final GrammarNote g = e.value;
          final String key = 'g${e.key}';
          return _rowCard(
            target: g.topic,
            en: g.detail,
            sub: g.ex.isEmpty
                ? null
                : (g.exPron.isEmpty ? g.ex : '${g.ex}  (${g.exPron})'),
            selected: _playingKey == key,
            onTap: () => _say(key, g.ex.isEmpty ? g.topic : g.ex),
          );
        }).toList());
      case _Section.classifiers:
        return _list(p.classifiers.asMap().entries.map((e) {
          final ClassifierCard c = e.value;
          final String key = 'c${e.key}';
          return _rowCard(
            big: c.classifier,
            en: c.use,
            pron: c.pron,
            sub: c.ex.isEmpty ? null : '${c.ex}  (${c.exEn})',
            selected: _playingKey == key,
            onTap: () => _say(key, c.ex.isEmpty ? c.classifier : c.ex),
          );
        }).toList());
      case _Section.tones:
        return _list(p.pronunciation.asMap().entries.map((e) {
          final ToneNote t = e.value;
          final String key = 't${e.key}';
          return _rowCard(
            target: t.sound,
            en: t.desc,
            sub: t.ex.isEmpty ? null : '${t.ex}  (${t.exPron})',
            selected: _playingKey == key,
            // Speak only the example word (cleaned), never the English desc.
            onTap: () => _say(key, t.ex.isEmpty ? t.sound : t.ex),
          );
        }).toList());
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

  Widget _tapCard({
    required Widget child,
    required VoidCallback onTap,
    bool selected = false,
  }) =>
      InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(K.rBox),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            // Light up while pressed / playing.
            color: selected ? Color.lerp(K.cream, K.gold, 0.45) : K.cream,
            borderRadius: BorderRadius.circular(K.rBox),
            border: Border.all(
                color: K.gold, width: selected ? K.boxBorder + 1.5 : K.boxBorder),
          ),
          child: child,
        ),
      );

  Widget _rowCard({
    String? big,
    double bigWidth = 54,
    String? target,
    String? en,
    String? pron,
    String? sub,
    bool selected = false,
    required VoidCallback onTap,
  }) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: _tapCard(
        selected: selected,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(13),
          child: Row(
            children: [
              if (big != null) ...[
                SizedBox(
                  width: bigWidth,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(big,
                          maxLines: 1,
                          softWrap: false,
                          style: const TextStyle(
                              color: K.navy,
                              fontSize: 26,
                              fontWeight: FontWeight.w700)),
                    ),
                  ),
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
              Icon(selected ? Icons.volume_up : Icons.volume_up_outlined,
                  color: K.gold, size: 24),
            ],
          ),
        ),
      ),
    );
  }
}

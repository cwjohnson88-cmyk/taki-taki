/// Flashcards — the learning content of a language pack: alphabet, numbers, word
/// decks, expressions, questions, grammar, tones/sounds and culture notes. Tap a
/// card to hear it (TTS). Red function color. Loads the bundled pack.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../app_prefs.dart';
import '../i18n/i18n.dart';
import '../packs/language_pack.dart';
import '../pipeline/adapters/google_cloud_tts.dart';
import '../pipeline/adapters/hybrid_synthesizer.dart';
import '../pipeline/adapters/offline_synthesizer.dart';
import '../pipeline/synthesizer.dart';
import '../taki.dart';
import 'number_lab.dart';
import 'taki_ui.dart';
import 'thai_tone_chart.dart';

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
  toneChart,
  culture
}

class _FlashcardsScreenState extends State<FlashcardsScreen> {
  static final Color _c = takiFn('flashcards').base; // red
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
    if (_nonLatin && stripLatin) s = s.replaceAll(RegExp(r'[A-Za-z]+'), ' ');
    s = s.replaceAll(RegExp(r'(,\s*)+,'), ', '); // collapse repeated commas
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    s = s.replaceAll(RegExp(r'^[\s,]+|[\s,]+$'), '');
    return s;
  }

  /// Speak arbitrary text in the target language (Number-lab converter/calc).
  /// The cloud voice reads digits in the target locale, so "42" is spoken as the
  /// language's word for it.
  Future<void> _speakRaw(String text) async {
    final String t = text.trim();
    if (t.isEmpty || !(_pack?.audio ?? true)) return;
    await _tts.stop();
    await _tts
        .speak(t, widget.lang, voiceGender: widget.prefs.ownerGender)
        .drain<void>();
  }

  Future<void> _say(String key, String raw, {bool stripLatin = true}) async {
    final String text = _clean(raw, stripLatin: stripLatin);
    if (text.isEmpty) return;
    // No-audio pack (e.g. Khmer): just flash the highlight so the tap feels
    // responsive, but don't fire a doomed TTS request.
    if (!(_pack?.audio ?? true)) {
      setState(() => _playingKey = key);
      _clearTimer?.cancel();
      _clearTimer = Timer(const Duration(milliseconds: 600), () {
        if (mounted && _playingKey == key) setState(() => _playingKey = null);
      });
      return;
    }
    await _sub?.cancel();
    _sub = null;
    await _tts.stop();
    if (!mounted) return;
    setState(() => _playingKey = key);
    void clear() {
      _clearTimer?.cancel();
      if (mounted && _playingKey == key) setState(() => _playingKey = null);
    }

    _clearTimer?.cancel();
    _clearTimer = Timer(const Duration(seconds: 6), clear);
    _sub = _tts
        .speak(text, widget.lang, voiceGender: widget.prefs.ownerGender)
        .listen((_) {}, onError: (_) => clear(), onDone: clear);
  }

  @override
  Widget build(BuildContext context) {
    final LanguagePack? p = _pack;
    return TakiFrame(
      color: _c,
      title: p == null
          ? tr('fn_flashcards')
          : trv('fc_packCards', {'name': languageLabel(widget.lang)}),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: _c))
          : p == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Text(
                      trv('fc_noPack', {'lang': languageLabel(widget.lang)}),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          color: T.subtext, fontSize: 16, height: 1.5),
                    ),
                  ),
                )
              : Column(
                  children: [
                    if (widget.lang.startsWith('th')) _thaiFontToggle(),
                    _sectionBar(p),
                    Expanded(child: _body(p)),
                  ],
                ),
    );
  }

  /// Thai only: switch the whole app's Thai letters between the traditional
  /// looped/scholastic style (default — official signage) and a modern
  /// loopless style. Each option previews itself in its own font so the
  /// difference is visible; the choice is a global pref (see AppPrefs).
  Widget _thaiFontToggle() {
    return ValueListenableBuilder<String>(
      valueListenable: widget.prefs.thaiScript,
      builder: (BuildContext context, String script, _) {
        Widget opt(String value, String font, String label) {
          final bool active = script == value;
          return Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Material(
                color: active ? _c : T.surface,
                borderRadius: BorderRadius.circular(T.rPill),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => widget.prefs.setThaiScript(value),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(T.rPill),
                      border: active ? null : Border.all(color: _c, width: 1.5),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // Preview the actual style: ก ข ฃ in the option's font.
                        Text('ก ข ฃ',
                            style: TextStyle(
                                fontFamily: font,
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                color: active ? Colors.white : T.fg(_c))),
                        const SizedBox(width: 8),
                        Text(label,
                            style: TextStyle(
                                fontFamily: 'Manrope',
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: active ? Colors.white : T.fg(_c))),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        return Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
          child: Row(
            children: [
              opt('looped', 'NotoSansThaiLooped', tr('fc_thaiLooped')),
              opt('modern', 'NotoSansThai', tr('fc_thaiModern')),
            ],
          ),
        );
      },
    );
  }

  /// The headline glyph on an alphabet card. For Thai we show BOTH scripts at
  /// once so a learner binds the two shapes together and recognizes either on
  /// real-world signs: the SELECTED style (Looped/Modern pref) is dominant —
  /// big and white as the main letter — while the other shrinks to a small gray
  /// companion at its lower right, like a Latin uppercase paired with its
  /// lowercase. Tapping the toggle flips which one is dominant, live. The pref
  /// still governs every other surface app-wide.
  Widget _alphaGlyph(String glyph) {
    if (!widget.lang.startsWith('th')) {
      return Text(glyph,
          style: TextStyle(
              color: T.text, fontSize: 34, fontWeight: FontWeight.w700));
    }
    return ValueListenableBuilder<String>(
      valueListenable: widget.prefs.thaiScript,
      builder: (BuildContext context, String script, _) {
        final bool modernDominant = script == 'modern';
        Widget form(String font, bool dominant) => Text(glyph,
            style: TextStyle(
                fontFamily: font,
                color: dominant ? T.text : T.subtext,
                fontSize: dominant ? 34 : 21,
                fontWeight: dominant ? FontWeight.w700 : FontWeight.w600));
        final Widget looped = form('NotoSansThaiLooped', !modernDominant);
        final Widget modern = form('NotoSansThai', modernDominant);
        // Dominant form leads (main, big); the other trails smaller at lower right.
        return Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: modernDominant
              ? <Widget>[modern, const SizedBox(width: 5), looped]
              : <Widget>[looped, const SizedBox(width: 5), modern],
        );
      },
    );
  }

  /// Scripts that have their OWN set of digit glyphs (0-9) distinct from the
  /// Western/Arabic numerals. A number card shows the native form so learners
  /// recognize digits on real signage, menus, and prices.
  static const Map<String, String> _numeralSets = <String, String>{
    'thai': '๐๑๒๓๔๕๖๗๘๙',
    'arabic': '٠١٢٣٤٥٦٧٨٩', // Arabic-Indic
    'devanagari': '०१२३४५६७८९',
    'khmer': '០១២៣៤៥៦៧៨៩',
    'bengali': '০১২৩৪৫৬৭৮৯',
  };

  /// The native-script rendering of [value] (e.g. 10 → ๑๐ for Thai), or null
  /// when the pack's script uses plain Western digits (no separate column).
  ///
  /// Layout: numbers of up to four digits sit LEFT-aligned on the shared column
  /// (single digits line up). Numbers of five+ digits are RIGHT-aligned so their
  /// last digit lands on the last digit of a four-digit number (1000) — they
  /// grow leftward, toward the word. For Thai it follows the looped/modern pref.
  Widget? _nativeNumeral(int value) {
    final String? set = _numeralSets[(_pack?.script ?? '').toLowerCase()];
    if (set == null) return null;
    String toNative(int v) {
      final StringBuffer sb = StringBuffer();
      for (final String ch in v.toString().split('')) {
        final int? d = int.tryParse(ch);
        sb.write(d == null ? ch : set[d]);
      }
      return sb.toString();
    }

    final String s = toNative(value);
    final String ref = toNative(1000); // 4-digit reference (1000's right edge)
    TextStyle style(String? family) => TextStyle(
        fontFamily: family,
        color: T.text,
        fontSize: 26,
        fontWeight: FontWeight.w700);
    // A Stack sized (via an invisible 4-digit sizer) to one 4-digit-number wide,
    // pinned to the shared column. The numeral is Positioned: ≤4-digit at the
    // column's left edge; 5+ digit shifted LEFT by (its width − the 4-digit
    // width) so its final digit lands on a 4-digit number's final digit, growing
    // toward the word. Clip.none lets it paint past the box without an error.
    Widget cell(String? family) {
      final TextStyle st = style(family);
      double left = 0;
      if (s.length > ref.length) {
        final TextPainter tpRef = TextPainter(
            text: TextSpan(text: ref, style: st),
            textDirection: TextDirection.ltr)
          ..layout();
        final TextPainter tpS = TextPainter(
            text: TextSpan(text: s, style: st),
            textDirection: TextDirection.ltr)
          ..layout();
        left = tpRef.width - tpS.width; // negative → onto 1000's final digit
        tpRef.dispose();
        tpS.dispose();
      }
      return Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.centerLeft,
        children: <Widget>[
          Opacity(
              opacity: 0,
              child: Text(ref, style: st, maxLines: 1, softWrap: false)),
          Positioned(
            left: left,
            top: 0,
            bottom: 0,
            child: Center(
                child: Text(s, style: st, maxLines: 1, softWrap: false)),
          ),
        ],
      );
    }

    if (widget.lang.startsWith('th')) {
      return ValueListenableBuilder<String>(
        valueListenable: widget.prefs.thaiScript,
        builder: (BuildContext context, String script, _) =>
            cell(script == 'modern' ? 'NotoSansThai' : 'NotoSansThaiLooped'),
      );
    }
    return cell(null);
  }

  Widget _sectionBar(LanguagePack p) {
    final List<MapEntry<_Section, String>> labels = <MapEntry<_Section, String>>[
      if (p.alphabet.isNotEmpty) MapEntry(_Section.alphabet, tr('fc_alphabet')),
      if (p.numbers.isNotEmpty) MapEntry(_Section.numbers, tr('fc_numbers')),
      if (p.vocab.isNotEmpty) MapEntry(_Section.words, tr('fc_words')),
      if (p.expressions.isNotEmpty)
        MapEntry(_Section.expressions, tr('fc_expressions')),
      if (p.questions.isNotEmpty)
        MapEntry(_Section.questions, tr('fc_questions')),
      if (p.classifiers.isNotEmpty)
        MapEntry(_Section.classifiers, tr('fc_classifiers')),
      if (p.grammar.isNotEmpty) MapEntry(_Section.grammar, p.grammarLabel),
      if (p.pronunciation.isNotEmpty) MapEntry(_Section.tones, p.pronLabel),
      // Thai only: the tone-rules reference chart.
      if (widget.lang.startsWith('th'))
        MapEntry(_Section.toneChart, tr('fc_toneChart')),
      if (p.culture.isNotEmpty) MapEntry(_Section.culture, tr('fc_culture')),
    ];
    // SingleChildScrollView + Row (not a height-boxed ListView) so each pill
    // sizes to its own natural content height — a fixed-height cross axis
    // would force-clip descenders (e.g. the "p" in "Alphabet") once the
    // translated label's line box is taller than the box, which varies by
    // language/font and isn't safe to pin to a magic pixel number.
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
      child: Row(
        children: labels
            .map((e) => TakiTabPill(
                  label: e.value,
                  active: _section == e.key,
                  color: _c,
                  onTap: () => setState(() => _section = e.key),
                ))
            .toList(),
      ),
    );
  }

  Widget _body(LanguagePack p) {
    switch (_section) {
      case _Section.alphabet:
        return GridView.count(
          crossAxisCount: 3,
          padding: const EdgeInsets.all(14),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 0.92,
          children: p.alphabet.asMap().entries.map((e) {
            final AlphabetCard a = e.value;
            final String key = 'a${e.key}';
            return _tapCard(
              selected: _playingKey == key,
              onTap: () =>
                  _say(key, a.say.isNotEmpty ? a.say : a.name, stripLatin: false),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _alphaGlyph(a.glyph),
                        if (a.sound.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(a.sound,
                                style: TextStyle(
                                    color: T.fg(_c),
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800)),
                          ),
                        Text(a.pron,
                            style: TextStyle(
                                color: T.subtext, fontSize: 12)),
                        if (a.exMeaning.isNotEmpty)
                          Text(gloss(a.gl, a.exMeaning, I18n.lang),
                              style: TextStyle(
                                  color: T.subtext, fontSize: 11)),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        );
      case _Section.numbers:
        final List<Widget> items = <Widget>[
          NumberLab(
            lang: widget.lang,
            prefs: widget.prefs,
            numeralSet: _numeralSets[p.script.toLowerCase()],
            accent: _c,
            speak: _speakRaw,
          ),
          ...p.numbers.asMap().entries.map((e) {
            final NumberCard n = e.value;
            final String key = 'n${e.key}';
            return _rowCard(
              big: '${n.value}',
              bigWidth: 96,
              target: n.word,
              pron: n.pron,
              trailing: _nativeNumeral(n.value),
              selected: _playingKey == key,
              onTap: () => _say(key, n.word),
            );
          }),
        ];
        return _list(items);
      case _Section.words:
        final List<Widget> items = <Widget>[];
        int i = 0;
        p.vocabByDeck.forEach((String deck, List<VocabCard> cards) {
          items.add(_deckHeader(gloss(p.deckGl[deck], deck, I18n.lang)));
          for (final VocabCard v in cards) {
            final String key = 'w${i++}';
            items.add(_rowCard(
              target: v.target,
              en: gloss(v.gl, v.en, I18n.lang),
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
            en: gloss(x.gl, x.en, I18n.lang),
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
            en: gloss(x.gl, x.en, I18n.lang),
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
            target: gloss(g.gl, g.topic, I18n.lang),
            en: gloss(g.gl2, g.detail, I18n.lang),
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
            en: gloss(c.gl, c.use, I18n.lang),
            pron: c.pron,
            sub: c.ex.isEmpty ? null : '${c.ex}  (${gloss(c.gl2, c.exEn, I18n.lang)})',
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
            en: gloss(t.gl, t.desc, I18n.lang),
            sub: t.ex.isEmpty ? null : '${t.ex}  (${t.exPron})',
            selected: _playingKey == key,
            onTap: () => _say(key, t.ex.isEmpty ? t.sound : t.ex),
          );
        }).toList());
      case _Section.toneChart:
        return ThaiToneChart(accent: _c);
      case _Section.culture:
        return _list(p.culture
            .map((c) => Container(
                  margin: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: T.surface,
                    borderRadius: BorderRadius.circular(T.rCard),
                    border: Border.all(color: _c, width: 1.5),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(gloss(c.gl, c.topic, I18n.lang),
                          style: TextStyle(
                              color: T.text,
                              fontSize: 16,
                              fontWeight: FontWeight.w700)),
                      const SizedBox(height: 4),
                      Text(gloss(c.gl2, c.tip, I18n.lang),
                          style: TextStyle(
                              color: T.subtext, fontSize: 14, height: 1.35)),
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
            style: TextStyle(
                color: T.fg(_c),
                fontSize: 13,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.4)),
      );

  Widget _tapCard({
    required Widget child,
    required VoidCallback onTap,
    bool selected = false,
  }) =>
      InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(T.rCard),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            // Light up while pressed / playing.
            color: selected ? _c.withValues(alpha: 0.12) : T.surface,
            borderRadius: BorderRadius.circular(T.rCard),
            border:
                Border.all(color: _c, width: selected ? 2.5 : 1.5),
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
    Widget? trailing,
    bool selected = false,
    required VoidCallback onTap,
  }) {
    final Widget info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (target != null)
          Text(target,
              style: TextStyle(
                  color: T.text, fontSize: 19, fontWeight: FontWeight.w700)),
        if (pron != null && pron.isNotEmpty)
          Text(pron, style: TextStyle(color: T.subtext, fontSize: 13)),
        if (en != null && en.isNotEmpty)
          Text(en, style: TextStyle(color: T.subtext, fontSize: 13)),
        if (sub != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(sub, style: TextStyle(color: T.subtext, fontSize: 13)),
          ),
      ],
    );
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 0, 14, 10),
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
                          style: TextStyle(
                              color: T.text,
                              fontSize: 26,
                              fontWeight: FontWeight.w700)),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              // With a trailing glyph (Numbers) MIRROR the left column: the word
              // keeps its natural width and the glyph gets an identical fixed box
              // — but right-aligned — so it sits the SAME size and the SAME
              // distance from the word as the Western numeral on the left. A
              // Spacer then keeps the speaker pinned to the far right.
              if (trailing == null)
                Expanded(child: info)
              else ...[
                // The word gets a FIXED-width slot so the native numeral cell
                // always starts at the same x — the shared left-edge column
                // (positioned where ๔ sat). The cell itself handles per-length
                // alignment (see _nativeNumeral). Speaker stays pinned right.
                SizedBox(width: 96, child: info),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: trailing,
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Icon(selected ? Icons.volume_up_rounded : Icons.volume_up_outlined,
                  color: T.fg(_c), size: 24),
            ],
          ),
        ),
      ),
    );
  }
}

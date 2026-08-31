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
    _loadPack();
  }

  @override
  void didUpdateWidget(covariant FlashcardsScreen old) {
    super.didUpdateWidget(old);
    // The hub swaps languages WITHOUT rebuilding this State (same widget type,
    // same slot, no key), so initState does not re-run. Without this the pack
    // and the selected section stay on the PREVIOUS language — switching from
    // an alphabetic language to Cantonese/Chinese left _section on `alphabet`,
    // which they don't have, and Flashcards opened blank with only the Numbers
    // tab responding.
    if (old.lang != widget.lang) {
      setState(() => _loading = true);
      _loadPack();
    }
  }

  /// Loads the pack for [widget.lang] and lands on a section it ACTUALLY HAS
  /// (Cantonese/Chinese have no alphabet, so they open on Numbers).
  void _loadPack() {
    final String forLang = widget.lang;
    LanguagePack.loadBundled(forLang).then((LanguagePack? p) {
      if (!mounted || forLang != widget.lang) return; // stale load, discard
      setState(() {
        _pack = p;
        _nonLatin = p != null && p.script.toLowerCase() != 'latin';
        if (p != null) _section = _firstAvailableSection(p);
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
              color: T.text, fontSize: 46, fontWeight: FontWeight.w700));
    }
    return ValueListenableBuilder<String>(
      valueListenable: widget.prefs.thaiScript,
      builder: (BuildContext context, String script, _) {
        final bool modernDominant = script == 'modern';
        Widget form(String font, bool dominant) => Text(glyph,
            style: TextStyle(
                fontFamily: font,
                color: dominant ? T.text : T.subtext,
                fontSize: dominant ? 44 : 27,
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
    'arabic': '٠١٢٣٤٥٦٧٨٩', // Arabic-Indic (Arabic)
    'persian': '۰۱۲۳۴۵۶۷۸۹', // Extended Arabic-Indic (Persian, Urdu)
    'devanagari': '०१२३४५६७८९',
    'khmer': '០១២៣៤៥៦៧៨៩',
    'bengali': '০১২৩৪৫৬৭৮৯',
  };

  /// The digit glyphs a language writes numbers with (null → plain Western
  /// digits). Keyed by LANGUAGE CODE, not script, because Persian & Urdu share
  /// the "arabic" script but write digits with the Persian glyphs (۰-۹), not
  /// Arabic-Indic (٠-٩).
  static String? _numeralSetForLang(String code) {
    switch (code) {
      case 'fa':
      case 'ur':
        return _numeralSets['persian'];
      case 'ar':
        return _numeralSets['arabic'];
      case 'th':
        return _numeralSets['thai'];
      case 'hi':
        return _numeralSets['devanagari'];
      case 'bn':
        return _numeralSets['bengali'];
      case 'km':
        return _numeralSets['khmer'];
    }
    return null;
  }

  /// The TARGET language's digit set (the pack being studied).
  String? _numeralSet() => _numeralSetForLang(widget.lang);

  /// [value] written in [code]'s own numerals (Western if it has none). CJK
  /// languages use their compositional character numerals; positional-digit
  /// scripts (Thai/Arabic/…) map digit-by-digit.
  static String _numeralsInLang(int value, String code) {
    final String? cjk = _cjkNumeral(value, code);
    if (cjk != null) return cjk;
    final String? set = _numeralSetForLang(code);
    if (set == null) return value.toString();
    return value.toString().split('').map((String c) {
      final int? d = int.tryParse(c);
      return d == null ? c : set[d];
    }).join();
  }

  // CJK numerals are compositional (十/百/千/万, NOT a positional digit set), so
  // they can't use [_numeralSets]. Config: 10 digit glyphs, unit glyphs
  // [十,百,千], myriad (万), and whether to keep the leading 一. zh writes 一百 /
  // 一千 (keepOne); ja/ko write 百 / 백. All drop it before 十 (十, not 一十).
  static const Map<String, List<Object>> _cjkNum = <String, List<Object>>{
    'zh': <Object>['〇一二三四五六七八九', <String>['十', '百', '千'], '万', true],
    'ja': <Object>['〇一二三四五六七八九', <String>['十', '百', '千'], '万', false],
    'ko': <Object>['영일이삼사오육칠팔구', <String>['십', '백', '천'], '만', false],
  };

  /// [value] in the CJK character numerals of [code] (zh/ja/ko), or null if
  /// [code] isn't CJK. Handles the compositional 十/百/千/万 structure.
  static String? _cjkNumeral(int value, String code) {
    final List<Object>? cfg = _cjkNum[code];
    if (cfg == null) return null;
    final String digits = cfg[0] as String;
    final List<String> units = cfg[1] as List<String>; // [十,百,千]
    final String myriad = cfg[2] as String;
    final bool keepOne = cfg[3] as bool;
    if (value == 0) return digits[0];
    String group(int n) {
      // n in 0..9999 -> characters (no myriad).
      final String s = n.toString().padLeft(4, '0');
      final StringBuffer b = StringBuffer();
      for (int i = 0; i < 4; i++) {
        final int d = int.parse(s[i]);
        if (d == 0) continue;
        final int pos = 3 - i; // 3=千, 2=百, 1=十, 0=ones
        if (pos == 0) {
          b.write(digits[d]);
        } else if (d == 1 && (pos == 1 || !keepOne)) {
          b.write(units[pos - 1]); // 十/百/千 with no leading 一
        } else {
          b.write(digits[d]);
          b.write(units[pos - 1]);
        }
      }
      return b.toString();
    }

    final int hi = value ~/ 10000;
    final int lo = value % 10000;
    final StringBuffer out = StringBuffer();
    if (hi > 0) {
      out.write(group(hi));
      out.write(myriad);
    }
    if (lo > 0) out.write(group(lo));
    return out.toString();
  }

  /// A stable id for a language's numeral SYSTEM, so we can tell whether two
  /// languages render numbers the same way (→ hide the redundant second column).
  /// CJK languages each get their own id (一 vs 일 differ); positional-digit
  /// languages get their glyph set; everything else is 'western'.
  static String _numSys(String code) =>
      _cjkNum.containsKey(code) ? code : (_numeralSetForLang(code) ?? 'western');

  /// A Numbers card. Columns that line up in straight vertical stripes: the
  /// LEARNER's own numeral (Western for English/Spanish, ۱ for Farsi, ๑ for
  /// Thai…), the WORD, and — ONLY when the target writes its digits differently —
  /// the TARGET script's numeral. Directional alignment, so RTL learners
  /// (Arabic/Persian/Urdu) get the same grid mirrored. English/Western digits
  /// appear only when a Western-numeral language is actually in the pair.
  Widget _numberRow(NumberCard n, String key) {
    final bool selected = _playingKey == key;
    final TextStyle numStyle =
        TextStyle(color: T.text, fontSize: 26, fontWeight: FontWeight.w700);
    // Second numeral column only when the target's digits differ from the
    // learner's (else it's a redundant copy — English↔Spanish, Arabic↔Arabic…).
    final bool hasTarget = _numSys(I18n.lang) != _numSys(widget.lang);
    final String refNum = _numeralsInLang(n.value, I18n.lang);
    final String tgtNum = hasTarget ? _numeralsInLang(n.value, widget.lang) : '';
    // Pronunciation in the LEARNER's own script when we have it, else the Latin
    // romanization the pack ships with.
    final String pron = n.pronLoc[I18n.lang] ?? n.pron;

    Widget numCol(String text, {String? family}) => SizedBox(
          width: 74,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(text,
                  maxLines: 1,
                  softWrap: false,
                  style: family == null
                      ? numStyle
                      : numStyle.copyWith(fontFamily: family)),
            ),
          ),
        );

    Widget targetCol() {
      if (widget.lang.startsWith('th')) {
        return ValueListenableBuilder<String>(
          valueListenable: widget.prefs.thaiScript,
          builder: (BuildContext context, String script, _) => numCol(tgtNum,
              family: script == 'modern' ? 'NotoSansThai' : 'NotoSansThaiLooped'),
        );
      }
      return numCol(tgtNum);
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(14, 0, 14, 10),
      child: _tapCard(
        selected: selected,
        onTap: () => _say(key, n.word),
        child: Padding(
          padding: const EdgeInsets.all(13),
          child: Row(
            children: <Widget>[
              numCol(refNum),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(n.word,
                        style: TextStyle(
                            color: T.text,
                            fontSize: 19,
                            fontWeight: FontWeight.w700)),
                    if (pron.isNotEmpty)
                      Text(pron,
                          style: TextStyle(color: T.subtext, fontSize: 13)),
                  ],
                ),
              ),
              if (hasTarget) ...<Widget>[
                const SizedBox(width: 12),
                targetCol(),
              ],
              const SizedBox(width: 10),
              Icon(
                  selected
                      ? Icons.volume_up_rounded
                      : Icons.volume_up_outlined,
                  color: T.fg(_c),
                  size: 24),
            ],
          ),
        ),
      ),
    );
  }

  /// The per-pack descriptive section labels (grammarLabel / pronLabel from
  /// meta.json) are English by design; map the known ones to i18n keys so the
  /// tab reads in the UI language instead of English. Falls back to the raw
  /// label for anything unmapped.
  static const Map<String, String> _sectionLabelKeys = <String, String>{
    'Grammar': 'fc_grammar',
    'Gender': 'fc_gender',
    'Sounds': 'fc_sounds',
    'Tones': 'fc_tones',
    'Particles': 'fc_particles',
    'Politeness': 'fc_politeness',
    'Suffixes': 'fc_suffixes',
    'Word forms': 'fc_wordForms',
    'Measure words': 'fc_measureWords',
    'Pinyin & tones': 'fc_pinyinTones',
  };
  String _sectionLabel(String packLabel) {
    final String? k = _sectionLabelKeys[packLabel];
    return k != null ? tr(k) : packLabel;
  }

  /// The sections this pack actually has, in display order.
  ///
  /// SINGLE SOURCE for both the tab bar and the initially-selected section —
  /// when those two were derived separately, a language missing the first
  /// section opened on a blank body.
  List<MapEntry<_Section, String>> _availableSections(LanguagePack p) {
    return <MapEntry<_Section, String>>[
      if (p.alphabet.isNotEmpty) MapEntry(_Section.alphabet, tr('fc_alphabet')),
      if (p.numbers.isNotEmpty) MapEntry(_Section.numbers, tr('fc_numbers')),
      if (p.vocab.isNotEmpty) MapEntry(_Section.words, tr('fc_words')),
      if (p.expressions.isNotEmpty)
        MapEntry(_Section.expressions, tr('fc_expressions')),
      if (p.questions.isNotEmpty)
        MapEntry(_Section.questions, tr('fc_questions')),
      if (p.classifiers.isNotEmpty)
        MapEntry(_Section.classifiers, tr('fc_classifiers')),
      if (p.grammar.isNotEmpty)
        MapEntry(_Section.grammar, _sectionLabel(p.grammarLabel)),
      if (p.pronunciation.isNotEmpty)
        MapEntry(_Section.tones, _sectionLabel(p.pronLabel)),
      // Thai only: the tone-rules reference chart.
      if (widget.lang.startsWith('th'))
        MapEntry(_Section.toneChart, tr('fc_toneChart')),
      if (p.culture.isNotEmpty) MapEntry(_Section.culture, tr('fc_culture')),
    ];
  }

  /// Falls back to [_Section.alphabet] only if a pack somehow has nothing at
  /// all, in which case the screen is empty either way.
  _Section _firstAvailableSection(LanguagePack p) {
    final List<MapEntry<_Section, String>> s = _availableSections(p);
    return s.isEmpty ? _Section.alphabet : s.first.key;
  }

  Widget _sectionBar(LanguagePack p) {
    final List<MapEntry<_Section, String>> labels = _availableSections(p);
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
            // How to sound the letter out, in the reader's OWN script when it's
            // non-Latin (localized), else the romanized pron. Uniform on every
            // card in every pack.
            final String snd = (a.pronLoc?[I18n.lang] ?? a.pron).trim();
            return _tapCard(
              selected: _playingKey == key,
              onTap: () =>
                  _say(key, a.say.isNotEmpty ? a.say : a.name, stripLatin: false),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Center(
                        child: FittedBox(
                            fit: BoxFit.scaleDown, child: _alphaGlyph(a.glyph)),
                      ),
                    ),
                    if (snd.isNotEmpty)
                      // Its own centered line so an RTL letter and the sounding
                      // never bidi-jumble together (the old Hebrew problem).
                      Text(
                        snd,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontFamily: 'Manrope',
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: T.subtext,
                        ),
                      ),
                  ],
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
            numeralSet: _numeralSet(),
            accent: _c,
            speak: _speakRaw,
          ),
          ...p.numbers
              .asMap()
              .entries
              .map((e) => _numberRow(e.value, 'n${e.key}')),
        ];
        // Natural direction: the reference digit (learner's numerals) sits on the
        // reading-start side and the target numeral on the far side — so RTL
        // languages (Persian/Arabic/Urdu) get the Thai layout mirrored.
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
              pron: v.pronLoc?[I18n.lang] ?? v.pron,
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
            pron: x.pronLoc?[I18n.lang] ?? x.pron,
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
            pron: x.pronLoc?[I18n.lang] ?? x.pron,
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
            pron: c.pronLoc?[I18n.lang] ?? c.pron,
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
                    alignment: AlignmentDirectional.centerStart,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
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
                    alignment: AlignmentDirectional.centerStart,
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

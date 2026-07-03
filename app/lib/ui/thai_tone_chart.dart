/// Thai tone-rules chart — the classic reference every learner keeps by their
/// side: given the initial consonant's CLASS, the syllable type (live/dead +
/// vowel length) and any tone mark, it tells you which of the five tones the
/// syllable takes. So you can read the correct tone even without hearing it.
///
/// Rules verified against thai-language.com / learnthaifromawhiteguy tone chart.
library;

import 'package:flutter/material.dart';

import '../taki.dart';

/// One of the five Thai tones: a display name, its Thai name, a pitch-contour
/// arrow (a solid colour-matched icon, not an emoji), and a colour used
/// consistently across the chart.
class _Tone {
  const _Tone(this.name, this.thai, this.arrow, this.color);
  final String name;
  final String thai;
  final IconData arrow;
  final Color color;
}

const _Tone _mid = _Tone('Mid', 'สามัญ', Icons.trending_flat, Color(0xFF94A3B8));
const _Tone _low = _Tone('Low', 'เอก', Icons.arrow_downward, Color(0xFF3B82F6));
const _Tone _falling =
    _Tone('Falling', 'โท', Icons.trending_down, Color(0xFFA855F7));
const _Tone _high = _Tone('High', 'ตรี', Icons.arrow_upward, Color(0xFFF59E0B));
const _Tone _rising =
    _Tone('Rising', 'จัตวา', Icons.trending_up, Color(0xFF22C55E));

/// A single "if the syllable is X → tone Y" row within a consonant class.
/// [mark] is the combining tone mark to show big (null for live/dead rows).
class _Rule {
  const _Rule(this.cond, this.tone, {this.mark});
  final String cond;
  final _Tone tone;
  final String? mark;
}

class _ClassData {
  const _ClassData(this.title, this.thai, this.consonants, this.rules);
  final String title;
  final String thai;
  final String consonants;
  final List<_Rule> rules;
}

const List<_ClassData> _classes = <_ClassData>[
  _ClassData('Middle class', 'อักษรกลาง', 'ก จ ฎ ฏ ด ต บ ป อ', <_Rule>[
    _Rule('Live syllable · no mark', _mid),
    _Rule('Dead syllable · no mark', _low),
    _Rule('mái èek', _low, mark: '่'),
    _Rule('mái thoo', _falling, mark: '้'),
    _Rule('mái trii', _high, mark: '๊'),
    _Rule('mái jàt-ta-waa', _rising, mark: '๋'),
  ]),
  _ClassData('High class', 'อักษรสูง', 'ข ฃ ฉ ฐ ถ ผ ฝ ศ ษ ส ห', <_Rule>[
    _Rule('Live syllable · no mark', _rising),
    _Rule('Dead syllable · no mark', _low),
    _Rule('mái èek', _low, mark: '่'),
    _Rule('mái thoo', _falling, mark: '้'),
  ]),
  _ClassData('Low class', 'อักษรต่ำ',
      'ค ฅ ฆ ง ช ซ ฌ ญ ฑ ฒ ณ ท ธ น พ ฟ ภ ม ย ร ล ว ฬ ฮ', <_Rule>[
    _Rule('Live syllable · no mark', _mid),
    _Rule('Dead · short vowel · no mark', _high),
    _Rule('Dead · long vowel · no mark', _falling),
    _Rule('mái èek', _falling, mark: '่'),
    _Rule('mái thoo', _high, mark: '้'),
  ]),
];

const List<_Tone> _allTones = <_Tone>[_mid, _low, _falling, _high, _rising];

/// A non-letter, non-tone Thai symbol that learners often mistake for a letter
/// or a tone mark.
class _Special {
  const _Special(this.symbol, this.name, this.thai, this.desc, this.example);
  final String symbol;
  final String name;
  final String thai;
  final String desc;
  final String example;
}

const List<_Special> _specials = <_Special>[
  _Special('ๆ', 'mái ya-mók', 'ไม้ยมก', 'Repeats the word right before it.',
      'เด็กๆ  →  dèk-dèk  “children”'),
  _Special('ฯ', 'pai-yan nói', 'ไปยาลน้อย',
      'Marks a word that has been abbreviated (shortened).',
      'กรุงเทพฯ  →  “Bangkok”'),
];

class ThaiToneChart extends StatelessWidget {
  const ThaiToneChart({super.key, required this.accent});
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 20),
      children: <Widget>[
        _intro(),
        const SizedBox(height: 14),
        _legend(),
        const SizedBox(height: 14),
        for (final _ClassData c in _classes) ...<Widget>[
          _classCard(c),
          const SizedBox(height: 12),
        ],
        _specialCard(),
      ],
    );
  }

  /// Two Thai symbols that aren't letters or tone marks but look like they
  /// might be, so learners know what they mean when they see them.
  Widget _specialCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: accent, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('OTHER MARKS  ·  not letters or tones',
              style: TextStyle(
                  color: T.subtext,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.4)),
          const SizedBox(height: 12),
          for (int i = 0; i < _specials.length; i++) ...<Widget>[
            _specialRow(_specials[i]),
            if (i < _specials.length - 1)
              Divider(color: T.border, height: 22),
          ],
        ],
      ),
    );
  }

  Widget _specialRow(_Special s) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          width: 56,
          height: 56,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: accent, width: 1.4),
          ),
          child: Text(s.symbol,
              style: TextStyle(color: T.text, fontSize: 34, height: 1.0)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: <Widget>[
                  Text(s.name,
                      style: TextStyle(
                          color: T.text,
                          fontSize: 16,
                          fontWeight: FontWeight.w800)),
                  const SizedBox(width: 8),
                  Text(s.thai,
                      style: TextStyle(color: T.fg(accent), fontSize: 15)),
                ],
              ),
              const SizedBox(height: 3),
              Text(s.desc,
                  style: TextStyle(color: T.subtext, fontSize: 14, height: 1.35)),
              const SizedBox(height: 4),
              Text(s.example,
                  style: TextStyle(
                      color: T.text, fontSize: 15, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _intro() => Text(
        'Find the initial consonant\'s class below, then match the syllable type '
        'or tone mark to read the correct tone — even if you\'ve never heard the '
        'word.',
        style: TextStyle(color: T.subtext, fontSize: 15, height: 1.5),
      );

  Widget _legend() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('THE FIVE TONES',
              style: TextStyle(
                  color: T.subtext,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: <Widget>[
              for (final _Tone t in _allTones)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: t.color.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: t.color, width: 1.4),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(t.arrow, color: t.color, size: 24),
                      const SizedBox(width: 8),
                      Text(t.name,
                          style: TextStyle(
                              color: t.color,
                              fontSize: 18,
                              fontWeight: FontWeight.w800)),
                      const SizedBox(width: 7),
                      Text(t.thai,
                          style: TextStyle(color: T.subtext, fontSize: 15)),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _classCard(_ClassData c) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: accent, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: <Widget>[
              Text(c.title,
                  style: TextStyle(
                      fontFamily: 'Sora',
                      color: T.text,
                      fontSize: 18,
                      fontWeight: FontWeight.w800)),
              const SizedBox(width: 8),
              Text(c.thai,
                  style: TextStyle(color: T.fg(accent), fontSize: 16)),
            ],
          ),
          const SizedBox(height: 10),
          // The consonants in this class — bigger so similar-looking letters are
          // easier to tell apart.
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(c.consonants,
                style: TextStyle(color: T.text, fontSize: 28, height: 1.5)),
          ),
          const SizedBox(height: 12),
          for (final _Rule r in c.rules)
            Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: Row(
                children: <Widget>[
                  if (r.mark != null) ...<Widget>[
                    _markBox(r.mark!),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Text(r.cond,
                        style: TextStyle(
                            color: T.text, fontSize: 16, height: 1.3)),
                  ),
                  const SizedBox(width: 8),
                  _toneChip(r.tone),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// A prominent bordered box showing the tone mark big on a dotted circle, so
  /// the learner can actually see which mark it is.
  Widget _markBox(String mark) => Container(
        width: 50,
        height: 50,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: accent, width: 1.4),
        ),
        child: Text('◌$mark',
            style: TextStyle(
                color: T.text, fontSize: 34, height: 1.0)),
      );

  Widget _toneChip(_Tone t) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: t.color.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: t.color, width: 1.3),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(t.arrow, color: t.color, size: 22),
            const SizedBox(width: 6),
            Text(t.name,
                style: TextStyle(
                    color: t.color, fontSize: 15, fontWeight: FontWeight.w800)),
          ],
        ),
      );
}

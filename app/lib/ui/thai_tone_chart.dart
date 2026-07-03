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
/// hint, and a colour used consistently across the chart.
class _Tone {
  const _Tone(this.name, this.thai, this.contour, this.color);
  final String name;
  final String thai;
  final String contour;
  final Color color;
}

const _Tone _mid = _Tone('Mid', 'สามัญ', '˧ →', Color(0xFF94A3B8));
const _Tone _low = _Tone('Low', 'เอก', '˨˩ ↘', Color(0xFF3B82F6));
const _Tone _falling = _Tone('Falling', 'โท', '˥˩ ⌢', Color(0xFFA855F7));
const _Tone _high = _Tone('High', 'ตรี', '˦˥ ↗', Color(0xFFF59E0B));
const _Tone _rising = _Tone('Rising', 'จัตวา', '˩˩˦ ⌣', Color(0xFF22C55E));

/// A single "if the syllable is X → tone Y" row within a consonant class.
class _Rule {
  const _Rule(this.cond, this.tone);
  final String cond;
  final _Tone tone;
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
    _Rule('Live · no mark', _mid),
    _Rule('Dead · no mark', _low),
    _Rule('◌่  mái èek', _low),
    _Rule('◌้  mái thoo', _falling),
    _Rule('◌๊  mái trii', _high),
    _Rule('◌๋  mái jàt-ta-waa', _rising),
  ]),
  _ClassData('High class', 'อักษรสูง', 'ข ฃ ฉ ฐ ถ ผ ฝ ศ ษ ส ห', <_Rule>[
    _Rule('Live · no mark', _rising),
    _Rule('Dead · no mark', _low),
    _Rule('◌่  mái èek', _low),
    _Rule('◌้  mái thoo', _falling),
  ]),
  _ClassData('Low class', 'อักษรต่ำ',
      'ค ฅ ฆ ง ช ซ ฌ ญ ฑ ฒ ณ ท ธ น พ ฟ ภ ม ย ร ล ว ฬ ฮ', <_Rule>[
    _Rule('Live · no mark', _mid),
    _Rule('Dead · short vowel', _high),
    _Rule('Dead · long vowel', _falling),
    _Rule('◌่  mái èek', _falling),
    _Rule('◌้  mái thoo', _high),
  ]),
];

const List<_Tone> _allTones = <_Tone>[_mid, _low, _falling, _high, _rising];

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
      ],
    );
  }

  Widget _intro() => Text(
        'Find the initial consonant\'s class below, then match the syllable type '
        'or tone mark to read the correct tone — even if you\'ve never heard the '
        'word.',
        style: TextStyle(color: T.subtext, fontSize: 14, height: 1.5),
      );

  Widget _legend() {
    return Container(
      padding: const EdgeInsets.all(12),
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
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final _Tone t in _allTones)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: t.color.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: t.color, width: 1.2),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(t.name,
                          style: TextStyle(
                              color: t.color,
                              fontSize: 14,
                              fontWeight: FontWeight.w800)),
                      const SizedBox(width: 6),
                      Text('${t.thai}  ${t.contour}',
                          style: TextStyle(color: T.subtext, fontSize: 12)),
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
                      fontSize: 17,
                      fontWeight: FontWeight.w800)),
              const SizedBox(width: 8),
              Text(c.thai,
                  style: TextStyle(color: T.fg(accent), fontSize: 15)),
            ],
          ),
          const SizedBox(height: 8),
          // The consonants in this class.
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(c.consonants,
                style: TextStyle(
                    color: T.text, fontSize: 20, height: 1.4)),
          ),
          const SizedBox(height: 10),
          for (final _Rule r in c.rules)
            Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(r.cond,
                        style: TextStyle(
                            color: T.text,
                            fontSize: 15,
                            height: 1.3)),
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

  Widget _toneChip(_Tone t) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: t.color.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: t.color, width: 1.3),
        ),
        child: Text('${t.name}  ${t.contour.split(' ').last}',
            style: TextStyle(
                color: t.color, fontSize: 14, fontWeight: FontWeight.w800)),
      );
}

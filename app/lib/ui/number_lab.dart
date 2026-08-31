/// Number tools for the flashcards Numbers section.
///
/// Type any number to (1) see it in the target script's own digits (Thai ๐-๙,
/// etc.) and (2) hear how it's said in the language being learned, with an
/// optional written spelling (via Gemini). A drop-down calculator does a
/// calculation and reads the whole problem aloud — "four plus three equals
/// seven" — in the target language.
library;

import 'dart:async';
import 'dart:convert';

import '../pipeline/adapters/gemini_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../pipeline/adapters/http_shared.dart';

import '../app_prefs.dart';
import '../i18n/i18n.dart';
import '../languages.dart';
import '../taki.dart';

/// Operator words per language: [plus, minus, times, dividedBy, equals]. Used to
/// read a calculation aloud; digits are read by the TTS in the target locale.
const Map<String, List<String>> _mathWords = <String, List<String>>{
  'en': <String>['plus', 'minus', 'times', 'divided by', 'equals'],
  'th': <String>['บวก', 'ลบ', 'คูณ', 'หารด้วย', 'เท่ากับ'],
  'es': <String>['más', 'menos', 'por', 'dividido entre', 'es igual a'],
  'fr': <String>['plus', 'moins', 'fois', 'divisé par', 'égale'],
  'de': <String>['plus', 'minus', 'mal', 'geteilt durch', 'gleich'],
  'it': <String>['più', 'meno', 'per', 'diviso', 'uguale'],
  'pt': <String>['mais', 'menos', 'vezes', 'dividido por', 'igual a'],
  'ru': <String>['плюс', 'минус', 'умножить на', 'разделить на', 'равно'],
  'ar': <String>['زائد', 'ناقص', 'ضرب', 'تقسيم على', 'يساوي'],
  'hi': <String>['जमा', 'घटा', 'गुणा', 'भाग', 'बराबर'],
  'id': <String>['tambah', 'kurang', 'kali', 'bagi', 'sama dengan'],
  'ja': <String>['たす', 'ひく', 'かける', 'わる', 'は'],
  'ko': <String>['더하기', '빼기', '곱하기', '나누기', '는'],
  'zh': <String>['加', '减', '乘', '除以', '等于'],
  'vi': <String>['cộng', 'trừ', 'nhân', 'chia', 'bằng'],
  'tr': <String>['artı', 'eksi', 'çarpı', 'bölü', 'eşittir'],
  'km': <String>['បូក', 'ដក', 'គុណ', 'ចែក', 'ស្មើ'],
};

/// Native digit sets for scripts that don't use Western numerals.
const Map<String, String> kNumeralSets = <String, String>{
  'thai': '๐๑๒๓๔๕๖๗๘๙',
  'arabic': '٠١٢٣٤٥٦٧٨٩',
  'devanagari': '०१२३४५६७८९',
  'khmer': '០១២៣៤៥៦៧៨៩',
  'bengali': '০১২৩৪৫৬৭৮৯',
};

class NumberLab extends StatefulWidget {
  const NumberLab({
    super.key,
    required this.lang,
    required this.prefs,
    required this.numeralSet,
    required this.accent,
    required this.speak,
  });

  final String lang; // target language code (what they're learning)
  final AppPrefs prefs;
  final String? numeralSet; // native digits, or null for Western scripts
  final Color accent;
  final Future<void> Function(String text) speak;

  @override
  State<NumberLab> createState() => _NumberLabState();
}

class _NumberLabState extends State<NumberLab> {
  final TextEditingController _input = TextEditingController();
  String _words = ''; // target-language spelling (from Gemini)
  String _wordsPron = '';
  bool _loadingWords = false;

  bool _calcOpen = false;
  final TextEditingController _a = TextEditingController();
  final TextEditingController _b = TextEditingController();
  int _op = 0; // 0 + | 1 − | 2 × | 3 ÷
  String _result = '';
  double? _resultVal;

  static const List<String> _opSym = <String>['+', '−', '×', '÷'];

  @override
  void dispose() {
    _input.dispose();
    _a.dispose();
    _b.dispose();
    super.dispose();
  }

  /// Map a run of Western digits into the target script's digits.
  String _native(String digits) {
    final String? set = widget.numeralSet;
    if (set == null) return digits;
    final StringBuffer sb = StringBuffer();
    for (final String ch in digits.split('')) {
      final int? d = int.tryParse(ch);
      sb.write(d == null ? ch : set[d]);
    }
    return sb.toString();
  }

  String _fmt(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toString();

  Future<void> _translateNumber() async {
    final String n = _input.text.trim();
    if (n.isEmpty) return;
    FocusScope.of(context).unfocus();
    unawaited(widget.speak(n)); // hear it immediately (TTS reads in-locale)
    setState(() {
      _words = '';
      _wordsPron = '';
      _loadingWords = true;
    });
    final (String, String)? w = await _geminiWords(n);
    if (!mounted) return;
    setState(() {
      _loadingWords = false;
      if (w != null) {
        _words = w.$1;
        _wordsPron = w.$2;
      }
    });
  }

  final Map<String, (String, String)> _wordCache = <String, (String, String)>{};

  /// Ask Gemini for the number written out + a Latin romanization. Cached.
  /// Returns null with no key / offline / on any failure (native digits + audio
  /// still work).
  Future<(String, String)?> _geminiWords(String n) async {
    final (String, String)? c = _wordCache[n];
    if (c != null) return c;
    final String key = widget.prefs.geminiApiKey;
    if (key.isEmpty) return null;
    try {
      final String prompt =
          'Write the number $n in ${languageName(widget.lang)} words, then a '
          'simple Latin-letter pronunciation of it. Reply with ONLY: '
          'words | pronunciation';
      final http.Response r = await sharedHttp
          .post(
            Uri.parse(
                'https://generativelanguage.googleapis.com/v1beta/models/${GeminiModels.current}:generateContent?key=$key'),
            headers: <String, String>{'Content-Type': 'application/json'},
            body: jsonEncode(<String, dynamic>{
              'contents': <dynamic>[
                <String, dynamic>{
                  'parts': <dynamic>[
                    <String, String>{'text': prompt}
                  ]
                }
              ],
              'generationConfig': <String, dynamic>{
                'temperature': 0,
                'thinkingConfig': <String, int>{'thinkingBudget': 0},
              },
            }))
          .timeout(const Duration(seconds: 10));
      if (r.statusCode != 200) return null;
      final Map<String, dynamic> b = jsonDecode(r.body) as Map<String, dynamic>;
      final List<dynamic> cands = (b['candidates'] as List<dynamic>?) ?? const [];
      if (cands.isEmpty) return null;
      final Map<String, dynamic> content =
          (cands.first as Map<String, dynamic>)['content'] as Map<String, dynamic>;
      final String line = (content['parts'] as List<dynamic>)
          .map((dynamic p) => (p as Map<String, dynamic>)['text'] ?? '')
          .join()
          .toString()
          .trim();
      if (line.isEmpty) return null;
      final List<String> parts = line.split('|');
      final (String, String) res =
          (parts[0].trim(), parts.length > 1 ? parts[1].trim() : '');
      _wordCache[n] = res;
      return res;
    } catch (_) {
      return null;
    }
  }

  void _calc() {
    final double? a = double.tryParse(_a.text.trim());
    final double? b = double.tryParse(_b.text.trim());
    if (a == null || b == null) return;
    double v;
    switch (_op) {
      case 1:
        v = a - b;
      case 2:
        v = a * b;
      case 3:
        v = b == 0 ? double.nan : a / b;
      default:
        v = a + b;
    }
    setState(() {
      _resultVal = v.isNaN ? null : v;
      _result = v.isNaN ? '—' : _fmt(v);
    });
    if (_resultVal != null) unawaited(_readProblem());
  }

  Future<void> _readProblem() async {
    final String? a = _a.text.trim().isEmpty ? null : _a.text.trim();
    final String? b = _b.text.trim().isEmpty ? null : _b.text.trim();
    if (a == null || b == null || _resultVal == null) return;
    final List<String> w =
        _mathWords[languageFor(widget.lang).mtCode] ?? _mathWords['en']!;
    // e.g. "4 บวก 3 เท่ากับ 7" — TTS reads the digits in the target locale.
    await widget.speak('$a ${w[_op]} $b ${w[4]} $_result');
  }

  @override
  Widget build(BuildContext context) {
    final Color c = widget.accent;
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 10, 14, 4),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: c, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(tr('num_typeNumber'),
              style: TextStyle(
                  color: T.subtext,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6)),
          const SizedBox(height: 8),
          // The input (your own digits) with a Translate button.
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: _input,
                  keyboardType: TextInputType.number,
                  inputFormatters: <TextInputFormatter>[
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9]'))
                  ],
                  style: TextStyle(
                      color: T.text, fontSize: 24, fontWeight: FontWeight.w700),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: '123',
                    hintStyle: TextStyle(color: T.subtext),
                    filled: true,
                    fillColor: T.surface2,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 12),
                    enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: T.border)),
                    focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: c, width: 1.5)),
                  ),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _translateNumber(),
                ),
              ),
              const SizedBox(width: 8),
              _pill(c, tr('num_translate'), _translateNumber),
            ],
          ),
          // Second bar: the number in the target script's own digits, live.
          if (widget.numeralSet != null && _input.text.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: c.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(_native(_input.text),
                        style: TextStyle(
                            color: T.text,
                            fontSize: 26,
                            fontWeight: FontWeight.w800)),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.volume_up_rounded, color: T.fg(c)),
                    onPressed: () => widget.speak(_input.text),
                  ),
                ],
              ),
            ),
          ],
          // The spoken spelling (if Gemini returned it).
          if (_loadingWords || _words.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(Icons.record_voice_over_rounded, color: T.fg(c), size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: _loadingWords
                      ? Text('…', style: TextStyle(color: T.subtext))
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(_words,
                                style: TextStyle(
                                    color: T.text,
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700)),
                            if (_wordsPron.isNotEmpty)
                              Text(_wordsPron,
                                  style: TextStyle(
                                      color: T.subtext, fontSize: 14)),
                          ],
                        ),
                ),
              ],
            ),
          ],
          // Calculator drop-down.
          const SizedBox(height: 4),
          InkWell(
            onTap: () => setState(() => _calcOpen = !_calcOpen),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: <Widget>[
                  Icon(
                      _calcOpen
                          ? Icons.keyboard_arrow_down_rounded
                          : Icons.keyboard_arrow_right_rounded,
                      color: T.fg(c)),
                  const SizedBox(width: 4),
                  Icon(Icons.calculate_rounded, color: T.fg(c), size: 18),
                  const SizedBox(width: 8),
                  Text(tr('num_calculator'),
                      style: TextStyle(
                          color: T.text,
                          fontSize: 15,
                          fontWeight: FontWeight.w800)),
                ],
              ),
            ),
          ),
          if (_calcOpen) _calculator(c),
        ],
      ),
    );
  }

  Widget _calculator(Color c) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(child: _numField(_a, c)),
            const SizedBox(width: 6),
            _opToggle(c),
            const SizedBox(width: 6),
            Expanded(child: _numField(_b, c)),
            const SizedBox(width: 6),
            _pill(c, '=', _calc),
          ],
        ),
        if (_result.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: c.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text('= ${_native(_result)}',
                      style: TextStyle(
                          color: T.text,
                          fontSize: 26,
                          fontWeight: FontWeight.w800)),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.volume_up_rounded, color: T.fg(c)),
                  onPressed: _resultVal == null ? null : _readProblem,
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _numField(TextEditingController ctrl, Color c) => TextField(
        controller: ctrl,
        keyboardType:
            const TextInputType.numberWithOptions(decimal: true, signed: false),
        inputFormatters: <TextInputFormatter>[
          FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))
        ],
        textAlign: TextAlign.center,
        style: TextStyle(color: T.text, fontSize: 20, fontWeight: FontWeight.w700),
        decoration: InputDecoration(
          isDense: true,
          hintText: '0',
          hintStyle: TextStyle(color: T.subtext),
          filled: true,
          fillColor: T.surface2,
          contentPadding: const EdgeInsets.symmetric(vertical: 10),
          enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: T.border)),
          focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: c, width: 1.5)),
        ),
      );

  Widget _opToggle(Color c) => InkWell(
        onTap: () => setState(() => _op = (_op + 1) % 4),
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 44,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: c.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: c, width: 1.5),
          ),
          child: Text(_opSym[_op],
              style: TextStyle(
                  color: T.fg(c), fontSize: 24, fontWeight: FontWeight.w800)),
        ),
      );

  Widget _pill(Color c, String label, VoidCallback onTap) => Material(
        color: c,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            child: Text(label,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w800)),
          ),
        ),
      );
}

/// Karaoke-style spoken text: shows a phrase split into syllables and lights up
/// each one (gold highlight + a sliding underline) as the TTS speaks it. Helps
/// learners follow along — especially in scripts they can't read yet (Thai,
/// Chinese, …). Shared by Learn and Practice.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../taki.dart';
import '../languages.dart';
import '../pipeline/pipeline_events.dart';
import '../text/word_segmenter.dart' show mergePunctUnits;

/// Whether this language is written without spaces (Chinese/Japanese/Thai).
/// These need dictionary word-splitting for the highlight; see word_segmenter.
/// (Korean uses spaces, so it splits naturally and isn't listed.)
bool perCharLang(String lang) {
  final String mt = languageFor(lang).mtCode;
  return mt == 'zh' || mt == 'ja' || mt == 'th';
}

/// Split [text] into highlight units: per grapheme for space-less scripts,
/// per word otherwise. Punctuation never gets its own unit.
List<String> syllabify(String text, String lang) {
  final bool perChar = perCharLang(lang);
  final List<String> raw = perChar
      ? text.characters.where((String c) => c.trim().isNotEmpty).toList()
      : text.split(RegExp(r'\s+')).where((String w) => w.isNotEmpty).toList();
  return mergePunctUnits(raw, joiner: perChar ? '' : ' ');
}

/// Drives which syllable is highlighted as the TTS plays.
///
/// Smoothness: a real-time [Stopwatch] interpolates the playback position
/// between the (coarse, ~200ms) audio-position reports, and the highlight only
/// ever moves FORWARD — so it never jitters backward when a correction lands.
/// The cloud TTS's [SynthProgress] gives the true position/duration; a slow
/// estimate covers the first ~200ms (and offline) without racing ahead.
class SpeechHighlightController extends ChangeNotifier {
  final Stopwatch _clock = Stopwatch();
  Timer? _ticker;
  List<int> _weights = const <int>[]; // grapheme count per unit
  int _totalChars = 1;
  double _anchorMs = 0; // audio position at the last sync
  double _anchorClock = 0; // _clock ms at the last sync
  double _totalMs = 1; // audio duration (estimate, then real)
  int _active = -1; // -1 = idle
  List<double> _marks = const <double>[]; // exact unit start times (seconds)

  int get activeIndex => _active;

  /// Highlight from EXACT per-unit start times [startSec] (Google TTS timepoints),
  /// driven by a real-time clock from playback start. Call on SynthStarted, and
  /// keep feeding [onEvent] the player's SynthProgress — the clock alone starts
  /// BEFORE audio reaches the speaker, so without re-anchoring to the real
  /// position the highlight runs early by the output latency.
  void startMarked(List<double> startSec) {
    stop();
    _marks = startSec;
    _anchorMs = 0;
    _anchorClock = 0;
    _clock
      ..reset()
      ..start();
    _active = 0;
    notifyListeners();
    _ticker = Timer.periodic(const Duration(milliseconds: 40), (_) => _tickMarked());
  }

  void _tickMarked() {
    // Same anchor interpolation as the estimate mode: true audio position at
    // the last report + wall-clock since then.
    final double t =
        (_anchorMs + (_clock.elapsedMilliseconds - _anchorClock)) / 1000.0;
    int idx = _active;
    for (int i = _active + 1; i < _marks.length; i++) {
      if (_marks[i] <= t) {
        idx = i;
      } else {
        break;
      }
    }
    if (idx != _active) {
      _active = idx;
      notifyListeners();
    }
  }

  /// Begin following the audio for a phrase split into [units].
  void startProgress(List<String> units, {double rate = 1.0}) {
    stop();
    _weights = units.map((String u) => u.characters.length).toList();
    _totalChars = _weights.fold<int>(0, (int a, int b) => a + b);
    if (_totalChars <= 0) _totalChars = 1;
    final double r = rate <= 0 ? 1.0 : rate;
    // Slow bias: this only fills the gap until the real audio position arrives,
    // so erring slow keeps the highlight from racing ahead and snapping back.
    _totalMs = (units.length * 460) / r;
    if (_totalMs < 400) _totalMs = 400;
    _anchorMs = 0;
    _anchorClock = 0;
    _clock
      ..reset()
      ..start();
    _active = 0;
    notifyListeners();
    _ticker = Timer.periodic(const Duration(milliseconds: 40), (_) => _tick());
  }

  void _tick() {
    final double predicted =
        _anchorMs + (_clock.elapsedMilliseconds - _anchorClock);
    final double progress = (predicted / _totalMs).clamp(0.0, 1.0);
    final int idx = _indexFor(progress);
    if (idx > _active) {
      _active = idx; // forward-only — no backward jitter
      notifyListeners();
    }
  }

  int _indexFor(double progress) {
    if (_weights.isEmpty) return -1;
    final double target = progress * _totalChars;
    double acc = 0;
    for (int i = 0; i < _weights.length; i++) {
      acc += _weights[i];
      if (target < acc) return i;
    }
    return _weights.length - 1;
  }

  /// Feed TTS lifecycle events to re-anchor to the true audio position.
  void onEvent(SynthEvent e) {
    if (e is SynthProgress) {
      // Marked mode needs only the position; estimate mode also needs a real
      // duration before trusting the report.
      if (_marks.isNotEmpty || e.duration.inMilliseconds > 0) {
        if (e.duration.inMilliseconds > 0) {
          _totalMs = e.duration.inMilliseconds.toDouble();
        }
        _anchorMs = e.position.inMilliseconds.toDouble();
        _anchorClock = _clock.elapsedMilliseconds.toDouble();
      }
    } else if (e is SynthCompleted) {
      stop();
    }
  }

  /// Directly highlight one unit — for Break-it-up, which speaks one at a time.
  void setActiveIndex(int i) {
    _ticker?.cancel();
    _ticker = null;
    _clock.stop();
    if (_active != i) {
      _active = i;
      notifyListeners();
    }
  }

  void stop() {
    _ticker?.cancel();
    _ticker = null;
    _clock
      ..stop()
      ..reset();
    if (_active != -1) {
      _active = -1;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }
}

/// Renders [text] in [lang] with the syllable currently being spoken highlighted,
/// driven by [controller]. When idle it just reads as normal text.
class SpokenText extends StatelessWidget {
  const SpokenText({
    super.key,
    required this.text,
    required this.lang,
    required this.controller,
    this.units,
    this.accent,
    this.lit,
    this.fontSize = 26,
    this.color,
    this.align = WrapAlignment.start,
  });

  final String text;
  final String lang;
  final SpeechHighlightController controller;

  /// Indices of units the learner has said CORRECTLY (Say-it self-check). They
  /// stay lit with a solid accent glow so partial credit is visible.
  final Set<int>? lit;

  /// Pre-segmented word units (from the async word_segmenter). When null we fall
  /// back to a synchronous split — fine for space-delimited languages, but for
  /// Thai/CJK the caller should pass real words so it doesn't light up per glyph.
  final List<String>? units;

  /// Highlight accent — the page's function color (Learn = green). The active
  /// word gets a light see-through wash of it + a solid underline of it.
  final Color? accent;
  final double fontSize;
  final Color? color; // default: theme text color
  final WrapAlignment align;

  @override
  Widget build(BuildContext context) {
    final List<String> units = this.units ?? syllabify(text, lang);
    final Color hi = accent ?? T.indigo;
    // Right-to-left scripts (Arabic, Hebrew, Urdu, Farsi) must both READ and
    // HIGHLIGHT right→left, so the word order follows the spoken order.
    final TextDirection dir =
        isRtlLang(lang) ? TextDirection.rtl : TextDirection.ltr;
    return AnimatedBuilder(
      animation: controller,
      builder: (BuildContext context, _) {
        final int active = controller.activeIndex;
        return Wrap(
          alignment: align,
          textDirection: dir,
          spacing: 8, // clear gap BETWEEN words (Thai/CJK have none of their own)
          runSpacing: 8,
          children: <Widget>[
            for (int i = 0; i < units.length; i++)
              Builder(builder: (BuildContext context) {
                final bool isLit = lit?.contains(i) ?? false;
                return AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
                  decoration: BoxDecoration(
                    // A correctly-said word stays lit (solid wash + glow); the
                    // word being spoken gets the lighter moving highlight.
                    color: isLit
                        ? hi.withValues(alpha: 0.38)
                        : (i == active
                            ? hi.withValues(alpha: 0.22)
                            : Colors.transparent),
                    borderRadius: BorderRadius.circular(5),
                    border: Border(
                      bottom: BorderSide(
                        color: (isLit || i == active) ? hi : Colors.transparent,
                        width: 3,
                      ),
                    ),
                    boxShadow: isLit
                        ? <BoxShadow>[
                            BoxShadow(
                                color: hi.withValues(alpha: 0.55),
                                blurRadius: 10,
                                spreadRadius: 0.5)
                          ]
                        : null,
                  ),
                  child: Text(
                    units[i],
                    textDirection: dir,
                    style: TextStyle(
                      color: isLit ? T.fg(hi) : (color ?? T.text),
                      fontSize: fontSize,
                      height: 1.45,
                      fontWeight: (isLit || i == active)
                          ? FontWeight.w800
                          : FontWeight.w600,
                    ),
                  ),
                );
              }),
          ],
        );
      },
    );
  }
}

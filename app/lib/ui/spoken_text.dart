/// Karaoke-style spoken text: shows a phrase split into syllables and lights up
/// each one (gold highlight + a sliding underline) as the TTS speaks it. Helps
/// learners follow along — especially in scripts they can't read yet (Thai,
/// Chinese, …). Shared by Learn and Practice.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../brand.dart';
import '../languages.dart';
import '../pipeline/pipeline_events.dart';

/// Active-syllable highlight background (a soft gold; avoids the opacity API).
const Color _kHi = Color(0xFFEAD9A0);

/// Whether this language is written without spaces, so each grapheme is roughly
/// one syllable (Chinese/Japanese/Thai/Korean). Otherwise we highlight per word.
bool _perChar(String lang) {
  final String mt = languageFor(lang).mtCode;
  return mt == 'zh' || mt == 'ja' || mt == 'th' || mt == 'ko';
}

/// Split [text] into highlight units: per grapheme for space-less scripts,
/// per word otherwise.
List<String> syllabify(String text, String lang) {
  if (_perChar(lang)) {
    return text.characters.where((String c) => c.trim().isNotEmpty).toList();
  }
  return text.split(RegExp(r'\s+')).where((String w) => w.isNotEmpty).toList();
}

/// Drives the highlight as TTS plays. Estimates timing (so it animates even
/// offline / before real progress arrives) and re-syncs to the true audio
/// position whenever the cloud TTS reports it via [SynthProgress].
class SpeechHighlightController extends ChangeNotifier {
  Timer? _timer;
  double _estTotalMs = 0;
  double _elapsedMs = 0;
  double _progress = -1; // -1 = idle (no highlight)

  /// 0..1 through the phrase, or -1 when idle.
  double get progress => _progress;

  /// Begin highlighting a phrase of [units] syllables at [rate] (1.0 = normal).
  void start(int units, {double rate = 1.0, bool perChar = false}) {
    stop();
    final double r = rate <= 0 ? 1.0 : rate;
    final double per = perChar ? 380 : 300; // rough ms per unit at 1×
    _estTotalMs = (units * per) / r;
    if (_estTotalMs < 400) _estTotalMs = 400;
    _elapsedMs = 0;
    _progress = 0;
    notifyListeners();
    _timer = Timer.periodic(const Duration(milliseconds: 60), (_) {
      _elapsedMs += 60;
      _progress = (_elapsedMs / _estTotalMs).clamp(0.0, 1.0);
      notifyListeners();
    });
  }

  /// Feed TTS lifecycle events in to keep the highlight honest.
  void onEvent(SynthEvent e) {
    if (e is SynthProgress && e.duration.inMilliseconds > 0) {
      _estTotalMs = e.duration.inMilliseconds.toDouble();
      _elapsedMs = e.position.inMilliseconds.toDouble(); // re-sync to real audio
      _progress = (_elapsedMs / _estTotalMs).clamp(0.0, 1.0);
      notifyListeners();
    } else if (e is SynthCompleted) {
      stop();
    }
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    if (_progress != -1) {
      _progress = -1;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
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
    this.fontSize = 26,
    this.color = K.navy,
    this.align = WrapAlignment.start,
  });

  final String text;
  final String lang;
  final SpeechHighlightController controller;
  final double fontSize;
  final Color color;
  final WrapAlignment align;

  int _activeIndex(List<String> units, double progress) {
    if (progress < 0) return -1;
    final int total =
        units.fold<int>(0, (int a, String s) => a + s.characters.length);
    if (total == 0) return -1;
    final double target = progress * total;
    double acc = 0;
    for (int i = 0; i < units.length; i++) {
      acc += units[i].characters.length;
      if (target < acc) return i;
    }
    return units.length - 1;
  }

  @override
  Widget build(BuildContext context) {
    final List<String> units = syllabify(text, lang);
    final bool perChar = _perChar(lang);
    return AnimatedBuilder(
      animation: controller,
      builder: (BuildContext context, _) {
        final int active = _activeIndex(units, controller.progress);
        return Wrap(
          alignment: align,
          spacing: perChar ? 1 : 7,
          runSpacing: 8,
          children: <Widget>[
            for (int i = 0; i < units.length; i++)
              AnimatedContainer(
                duration: const Duration(milliseconds: 110),
                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
                decoration: BoxDecoration(
                  color: i == active ? _kHi : Colors.transparent,
                  borderRadius: BorderRadius.circular(5),
                  border: Border(
                    bottom: BorderSide(
                      color: i == active ? K.blue : Colors.transparent,
                      width: 3,
                    ),
                  ),
                ),
                child: Text(
                  units[i],
                  style: TextStyle(
                    color: color,
                    fontSize: fontSize,
                    height: 1.45,
                    fontWeight: i == active ? FontWeight.w800 : FontWeight.w600,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

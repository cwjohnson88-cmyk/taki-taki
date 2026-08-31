/// Counts the minutes of CLOUD speech recognition a user has spent this month.
///
/// Why only recognition: it is the one engine billed by wall-clock time, and the
/// continuous modes (Listen, Interpreter, seminar hosting) hold the stream open
/// for as long as the screen is. Translation and speech synthesis are billed per
/// character — a rounding error next to an hour of open microphone.
///
/// This drives the soft cap. Past the included allowance the user is WARNED and
/// offered more time; they are never cut off. Being stranded mid-conversation in
/// a foreign country is a worse outcome than an unexpected bill, and it is the
/// review that says "stopped working when I needed it".
///
/// ⚠️ This is a local estimate for pacing the user, NOT billing truth. It counts
/// stream-open time on the device; the provider bills for audio they process.
/// Never present it as an invoice.
///
/// See docs/prd/pricing-and-gating.md.
library;

import 'package:shared_preferences/shared_preferences.dart';

class UsageMeter {
  UsageMeter(this._prefs);

  final SharedPreferences _prefs;

  static const String _kSeconds = 'usage_seconds';
  static const String _kPeriod = 'usage_period';
  static const String _kWarned = 'usage_warned';

  /// Included cloud minutes per month.
  ///
  /// SIZED TO THE ACTUAL COST, not to a round number. Verified 2026-08-12:
  /// speech recognition is $0.016/min, but a real conversation ALSO synthesizes
  /// speech and translates it, so an active minute costs ~$0.04-0.08 all in.
  /// Against $8.49 net of a $9.99 subscription (15% store fee), break-even is
  /// roughly 100-220 minutes — so the first draft of this constant, 600, would
  /// have cost $23-50 to serve a user who actually spent it. Three to six times
  /// what they paid.
  ///
  /// 150 sits inside that band with headroom, and still covers a normal trip
  /// several times over (a typical traveller uses 30-60 minutes a MONTH). It is
  /// a backstop against a runaway, not a ration — and it is where the at-cost
  /// top-ups begin, which is exactly why it belongs near break-even.
  ///
  /// ⚠️ Raising this is a direct transfer from margin to cost. Re-do the
  /// arithmetic in docs/prd/pricing-and-gating.md before touching it.
  static const int includedMinutes = 150;

  /// Warn once at this fraction, so the first the user hears of a limit is not
  /// the moment they hit it.
  static const double warnAt = 0.8;

  /// Period key like `2026-08`. Passed in rather than read from the clock so
  /// this stays testable — a meter that can only be tested by waiting a month
  /// is a meter that never gets tested.
  static String periodFor(DateTime t) =>
      '${t.year}-${t.month.toString().padLeft(2, '0')}';

  int _seconds(String period) =>
      _prefs.getString(_kPeriod) == period ? (_prefs.getInt(_kSeconds) ?? 0) : 0;

  /// Minutes used in [period], rounded down.
  int minutesUsed(String period) => _seconds(period) ~/ 60;

  int minutesRemaining(String period) =>
      (includedMinutes - minutesUsed(period)).clamp(0, includedMinutes);

  bool overCap(String period) => minutesUsed(period) >= includedMinutes;

  /// True once past [warnAt] — the caller shows the "running low" notice.
  bool shouldWarn(String period) =>
      minutesUsed(period) >= includedMinutes * warnAt;

  /// Has the warning already been shown this period? Prevents nagging on every
  /// single utterance once the threshold is crossed.
  bool warned(String period) =>
      _prefs.getString(_kPeriod) == period && (_prefs.getBool(_kWarned) ?? false);

  Future<void> markWarned(String period) async {
    await _prefs.setString(_kPeriod, period);
    await _prefs.setBool(_kWarned, true);
  }

  /// Add cloud-recognition time. Rolls the counter over when the period changes,
  /// so a new month starts clean without any scheduled job.
  Future<void> record(Duration d, String period) async {
    if (d.inSeconds <= 0) return;
    final bool samePeriod = _prefs.getString(_kPeriod) == period;
    final int base = samePeriod ? (_prefs.getInt(_kSeconds) ?? 0) : 0;
    await _prefs.setString(_kPeriod, period);
    await _prefs.setInt(_kSeconds, base + d.inSeconds);
    if (!samePeriod) await _prefs.setBool(_kWarned, false);
  }

  /// Credit bought time (a top-up) by giving seconds back. Cannot go below zero
  /// — a user who buys top-ups without using them must not bank a negative
  /// balance that silently swallows the NEXT month's allowance.
  Future<void> addPurchasedMinutes(int minutes, String period) async {
    final int base = _seconds(period);
    await _prefs.setString(_kPeriod, period);
    await _prefs.setInt(_kSeconds, (base - minutes * 60).clamp(0, 1 << 30));
    await _prefs.setBool(_kWarned, false);
  }
}

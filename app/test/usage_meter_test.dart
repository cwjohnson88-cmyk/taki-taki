/// The soft cap. These rules decide when a traveller gets interrupted, so they
/// are worth pinning: the design promise is "warn, never cut off".
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:translation_app/entitlements/usage_meter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<UsageMeter> meter([Map<String, Object> seed = const {}]) async {
    SharedPreferences.setMockInitialValues(seed);
    return UsageMeter(await SharedPreferences.getInstance());
  }

  const String aug = '2026-08';
  const String sep = '2026-09';

  test('period key is stable and zero-padded', () {
    expect(UsageMeter.periodFor(DateTime(2026, 8, 12)), '2026-08');
    expect(UsageMeter.periodFor(DateTime(2026, 12, 1)), '2026-12');
  });

  test('accumulates across calls', () async {
    final UsageMeter m = await meter();
    await m.record(const Duration(minutes: 30), aug);
    await m.record(const Duration(minutes: 15), aug);
    expect(m.minutesUsed(aug), 45);
    expect(m.minutesRemaining(aug), UsageMeter.includedMinutes - 45);
  });

  test('a new month starts clean with no scheduled job', () async {
    final UsageMeter m = await meter();
    await m.record(const Duration(minutes: UsageMeter.includedMinutes - 10), aug);
    expect(m.minutesUsed(aug), UsageMeter.includedMinutes - 10);
    // Simply reading the next period must already be zero — nothing runs at
    // midnight on the 1st.
    expect(m.minutesUsed(sep), 0);
    await m.record(const Duration(minutes: 5), sep);
    expect(m.minutesUsed(sep), 5);
  });

  test('warns at 80%, and only once', () async {
    final UsageMeter m = await meter();
    // Derived, never hardcoded: the allowance is tuned against real cloud
    // rates and will change again.
    const int warnAtMin = (UsageMeter.includedMinutes * 0.8) ~/ 1;
    await m.record(Duration(minutes: warnAtMin - 1), aug);
    expect(m.shouldWarn(aug), isFalse);
    await m.record(const Duration(minutes: 1), aug);
    expect(m.shouldWarn(aug), isTrue);
    expect(m.warned(aug), isFalse);
    await m.markWarned(aug);
    expect(m.warned(aug), isTrue,
        reason: 'must not nag on every utterance after the threshold');
  });

  test('the warning resets for a new period', () async {
    final UsageMeter m = await meter();
    await m.record(const Duration(minutes: UsageMeter.includedMinutes - 10), aug);
    await m.markWarned(aug);
    await m.record(const Duration(minutes: 1), sep);
    expect(m.warned(sep), isFalse);
  });

  test('over the cap is reported but nothing here cuts anyone off', () async {
    final UsageMeter m = await meter();
    await m.record(const Duration(minutes: UsageMeter.includedMinutes), aug);
    expect(m.overCap(aug), isTrue);
    expect(m.minutesRemaining(aug), 0,
        reason: 'clamped at zero, never negative');
  });

  test('a top-up credits time back', () async {
    final UsageMeter m = await meter();
    await m.record(const Duration(minutes: UsageMeter.includedMinutes), aug);
    expect(m.overCap(aug), isTrue);
    await m.addPurchasedMinutes(30, aug);
    expect(m.minutesUsed(aug), UsageMeter.includedMinutes - 30);
    expect(m.overCap(aug), isFalse);
  });

  test('top-ups cannot bank a negative balance', () async {
    final UsageMeter m = await meter();
    await m.record(const Duration(minutes: 10), aug);
    await m.addPurchasedMinutes(UsageMeter.includedMinutes, aug); // more than used
    expect(m.minutesUsed(aug), 0,
        reason: 'a credit beyond usage must not silently eat next month');
  });

  test('zero and negative durations are ignored', () async {
    final UsageMeter m = await meter();
    await m.record(Duration.zero, aug);
    await m.record(const Duration(seconds: -30), aug);
    expect(m.minutesUsed(aug), 0);
  });
}

/// Taki·Taki splash — brand moment. Dark indigo radial background; the animated
/// two-bubble logo (bubbles trade sizes + smiley faces blink in a wave); the
/// wordmark with a continuous left-to-right light sweep; tagline; offline footer.
/// Holds a full 3 seconds, then advances to the home / first-run.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../i18n/i18n.dart';
import '../taki.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key, required this.onDone});
  final VoidCallback onDone;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with TickerProviderStateMixin {
  // Bubbles trade sizes back and forth (anti-phase), holding each extreme.
  late final AnimationController _trade = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1300))
    ..repeat(reverse: true);
  // Continuous left-to-right light sweep across the wordmark.
  late final AnimationController _sweep = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 3400))
    ..repeat();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // Start the 3s hold only once the splash is actually on screen, so it's a
    // full three seconds of the branded splash (not counting the OS launch frame).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _timer = Timer(const Duration(seconds: 5), widget.onDone);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _trade.dispose();
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(0, -0.4),
            radius: 1.1,
            colors: [Color(0xFF20245A), Color(0xFF0F1226), Color(0xFF090B1A)],
            stops: [0, 0.54, 1],
          ),
        ),
        child: SafeArea(
          child: Stack(
            children: [
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedBuilder(
                      animation: _trade,
                      builder: (context, _) {
                        final double e = Curves.easeInOut.transform(_trade.value);
                        return TakiLogo(
                          size: 132,
                          animateBlink: true,
                          leftScale: 1.16 - 0.38 * e, // 1.16 → 0.78
                          rightScale: 0.78 + 0.38 * e, // 0.78 → 1.16
                        );
                      },
                    ),
                    const SizedBox(height: 22),
                    _SweepWordmark(sweep: _sweep),
                    const SizedBox(height: 10),
                    Text(tr('tagline'),
                        style: TextStyle(
                            fontFamily: 'Manrope',
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: Colors.white.withValues(alpha: 0.72))),
                  ],
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 26,
                child: Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // The language count, ringed — the splash's one stat.
                      Container(
                        width: 30,
                        height: 30,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                              color: Colors.white.withValues(alpha: 0.55),
                              width: 1.4),
                        ),
                        child: Text('33',
                            style: TextStyle(
                                fontFamily: 'Manrope',
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: Colors.white.withValues(alpha: 0.85))),
                      ),
                      const SizedBox(width: 8),
                      Text(tr('splash_langsWord'),
                          style: TextStyle(
                              fontFamily: 'Manrope',
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.4,
                              color: Colors.white.withValues(alpha: 0.85))),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The wordmark with a bright band that glides left→right across it (clipped to
/// the letter shapes), preserving the cyan interpunct underneath.
class _SweepWordmark extends StatelessWidget {
  const _SweepWordmark({required this.sweep});
  final Animation<double> sweep;

  @override
  Widget build(BuildContext context) {
    const double fs = 34;
    return Stack(
      alignment: Alignment.center,
      children: [
        // Base sits slightly below full white so the sweeping band clearly flashes
        // brighter as it passes (white-on-white would be invisible). The two "i"s
        // carry the brand colors (indigo + cyan) — the locked-in logo treatment,
        // consistent with the home header.
        TakiWordmark(
            fontSize: fs,
            color: Colors.white.withValues(alpha: 0.68),
            dot: T.cyan,
            iColor1: T.indigo,
            iColor2: T.cyan),
        AnimatedBuilder(
          animation: sweep,
          builder: (context, _) {
            final double c = sweep.value * 1.4 - 0.2; // travels past both edges
            return ShaderMask(
              blendMode: BlendMode.srcIn,
              shaderCallback: (Rect r) => LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: const [
                  Colors.transparent,
                  Colors.white,
                  Colors.white,
                  Colors.transparent,
                ],
                stops: [
                  (c - 0.20).clamp(0.0, 1.0),
                  (c - 0.03).clamp(0.0, 1.0),
                  (c + 0.03).clamp(0.0, 1.0),
                  (c + 0.20).clamp(0.0, 1.0),
                ],
              ).createShader(r),
              // A white silhouette of the wordmark; the shader keeps only the
              // moving band, which overlays the real wordmark as a shine. The
              // "i"s are transparent here so the sweep skips them and their
              // brand colors stay locked in as the band passes.
              child: const TakiWordmark(
                  fontSize: fs,
                  color: Colors.white,
                  dot: Colors.white,
                  iColor1: Colors.transparent,
                  iColor2: Colors.transparent),
            );
          },
        ),
      ],
    );
  }
}

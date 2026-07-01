/// Taki·Taki splash — brand moment. Dark indigo radial background, the animated
/// two-bubble logo (bubbles trade sizes), the wordmark, tagline, and an offline
/// footer. Holds ~3s then advances; tap to skip.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../taki.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key, required this.onDone});
  final VoidCallback onDone;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  // Bubbles trade sizes back and forth (anti-phase), holding each extreme.
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1300))
    ..repeat(reverse: true);
  Timer? _timer;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(seconds: 3), _finish);
  }

  void _finish() {
    if (_done) return;
    _done = true;
    widget.onDone();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: _finish,
      child: Scaffold(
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
                        animation: _c,
                        builder: (context, _) {
                          final double e =
                              Curves.easeInOut.transform(_c.value);
                          return TakiLogo(
                            size: 132,
                            leftScale: 1.16 - 0.38 * e, // 1.16 → 0.78
                            rightScale: 0.78 + 0.38 * e, // 0.78 → 1.16
                          );
                        },
                      ),
                      const SizedBox(height: 22),
                      const TakiWordmark(
                          fontSize: 34, color: Colors.white, dot: T.cyan),
                      const SizedBox(height: 10),
                      Text('Talk with everyone, everywhere',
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
                    child: Text('Works offline · 17 languages',
                        style: TextStyle(
                            fontFamily: 'Manrope',
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.4,
                            color: Colors.white.withValues(alpha: 0.4))),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

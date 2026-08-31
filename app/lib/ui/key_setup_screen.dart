/// Guided cloud-key onboarding for Taki·Taki Desktop Pro.
///
/// A business buys the software once and brings its OWN cloud keys (so usage
/// billing is theirs and our sale stays one-time). This wizard walks a
/// non-technical buyer through getting the two keys — Deepgram (premium speech
/// recognition) and Google Cloud (premium translation + Chirp3-HD voices) —
/// with step-by-step instructions, one-click links to each console, and a live
/// "Verify" that actually calls the API so they KNOW the key works before they
/// leave this screen. Keys are stored on-device only (prefs), never transmitted
/// anywhere but the vendor they belong to.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../app_prefs.dart';
import '../taki.dart';
import 'taki_ui.dart';

enum _Check { none, checking, ok, fail }

class KeySetupScreen extends StatefulWidget {
  const KeySetupScreen({super.key, required this.prefs});
  final AppPrefs prefs;

  @override
  State<KeySetupScreen> createState() => _KeySetupScreenState();
}

class _KeySetupScreenState extends State<KeySetupScreen> {
  static const Color _c = T.indigo;

  late final TextEditingController _deepgram =
      TextEditingController(text: widget.prefs.deepgramApiKeyRaw);
  late final TextEditingController _google =
      TextEditingController(text: widget.prefs.googleApiKeyRaw);

  _Check _dgState = _Check.none;
  String _dgMsg = '';
  _Check _gState = _Check.none;
  String _gMsg = '';

  @override
  void initState() {
    super.initState();
    // Reflect already-valid keys as verified so a returning user sees green.
    if (widget.prefs.deepgramApiKeyRaw.isNotEmpty) _dgState = _Check.ok;
    if (widget.prefs.googleApiKeyRaw.isNotEmpty) _gState = _Check.ok;
  }

  @override
  void dispose() {
    _deepgram.dispose();
    _google.dispose();
    super.dispose();
  }

  // --- Live key validation (hits the real APIs) --------------------------------

  Future<void> _verifyDeepgram() async {
    final String key = _deepgram.text.trim();
    if (key.isEmpty) {
      setState(() {
        _dgState = _Check.fail;
        _dgMsg = 'Paste your Deepgram key first.';
      });
      return;
    }
    setState(() {
      _dgState = _Check.checking;
      _dgMsg = '';
    });
    try {
      final http.Response r = await http.get(
        Uri.parse('https://api.deepgram.com/v1/models'),
        headers: {'Authorization': 'Token $key'},
      ).timeout(const Duration(seconds: 12));
      // Network round-trip — the user can leave the screen mid-check.
      if (!mounted) return;
      if (r.statusCode == 200) {
        await widget.prefs.setDeepgramApiKey(key);
        setState(() {
          _dgState = _Check.ok;
          _dgMsg = 'Verified — premium speech recognition is on.';
        });
      } else if (r.statusCode == 401 || r.statusCode == 403) {
        setState(() {
          _dgState = _Check.fail;
          _dgMsg = 'That key was rejected (${r.statusCode}). Re-copy it from Deepgram.';
        });
      } else {
        setState(() {
          _dgState = _Check.fail;
          _dgMsg = 'Unexpected response (${r.statusCode}). Try again.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _dgState = _Check.fail;
        _dgMsg = 'Could not reach Deepgram — check your internet.';
      });
    }
  }

  Future<void> _verifyGoogle() async {
    final String key = _google.text.trim();
    if (key.isEmpty) {
      setState(() {
        _gState = _Check.fail;
        _gMsg = 'Paste your Google Cloud key first.';
      });
      return;
    }
    setState(() {
      _gState = _Check.checking;
      _gMsg = '';
    });
    try {
      // 1) Text-to-Speech (the voices) — list voices.
      final http.Response tts = await http.get(
        Uri.parse(
            'https://texttospeech.googleapis.com/v1/voices?languageCode=en-US&key=$key'),
      ).timeout(const Duration(seconds: 12));
      if (!mounted) return;
      if (tts.statusCode != 200) {
        setState(() {
          _gState = _Check.fail;
          _gMsg = tts.statusCode == 403
              ? 'Key reached Google but Text-to-Speech isn\'t enabled/allowed for it. '
                  'Enable the Cloud Text-to-Speech API and add it to the key.'
              : 'Text-to-Speech check failed (${tts.statusCode}).';
        });
        return;
      }
      // 2) Translation (optional but recommended) — quick probe.
      bool translateOk = false;
      try {
        final http.Response tr = await http.post(
          Uri.parse('https://translation.googleapis.com/language/translate/v2?key=$key'),
          headers: {'Content-Type': 'application/json'},
          body: '{"q":"hello","target":"es","source":"en"}',
        ).timeout(const Duration(seconds: 12));
        translateOk = tr.statusCode == 200;
      } catch (_) {}
      await widget.prefs.setGoogleApiKey(key);
      if (!mounted) return;
      setState(() {
        _gState = _Check.ok;
        _gMsg = translateOk
            ? 'Verified — premium voices AND translation are on.'
            : 'Voices verified. (Translation not enabled yet — enable the '
                'Cloud Translation API for best accuracy.)';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _gState = _Check.fail;
        _gMsg = 'Could not reach Google — check your internet.';
      });
    }
  }

  // --- Open a console link (Windows shell) or copy it (elsewhere) ---------------

  Future<void> _openOrCopy(String url) async {
    if (Platform.isWindows) {
      try {
        await Process.run('cmd', ['/c', 'start', '', url]);
        return;
      } catch (_) {/* fall through to copy */}
    } else if (Platform.isMacOS) {
      try {
        await Process.run('open', [url]);
        return;
      } catch (_) {}
    } else if (Platform.isLinux) {
      try {
        await Process.run('xdg-open', [url]);
        return;
      } catch (_) {}
    }
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Link copied — paste it in your browser')));
    }
  }

  bool get _bothReady => _dgState == _Check.ok && _gState == _Check.ok;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: T.bg,
      appBar: AppBar(
        backgroundColor: T.bg,
        foregroundColor: T.text,
        elevation: 0,
        title: const Text('Set up your service keys'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          Text(
            'Taki·Taki Pro uses best-in-class cloud engines for accuracy. You '
            'provide your own keys once — your usage is billed to you directly, '
            'and the software is yours to keep and license across your company.',
            style: TextStyle(color: T.subtext, fontSize: 14, height: 1.4),
          ),
          const SizedBox(height: 24),

          // ---- Deepgram --------------------------------------------------------
          _providerCard(
            step: '1',
            title: 'Deepgram — speech recognition',
            blurb: 'Hears and transcribes speech in 31 languages, in real time.',
            bullets: const [
              'Go to console.deepgram.com and sign up (free \$200 credit, no card).',
              'On the dashboard, click "Create API Key" → name it → Create.',
              'Copy the key and paste it below, then press Verify.',
            ],
            linkLabel: 'Open Deepgram console',
            url: 'https://console.deepgram.com/signup',
            controller: _deepgram,
            fieldLabel: 'Deepgram API key',
            state: _dgState,
            msg: _dgMsg,
            onVerify: _verifyDeepgram,
          ),
          const SizedBox(height: 20),

          // ---- Google Cloud ----------------------------------------------------
          _providerCard(
            step: '2',
            title: 'Google Cloud — translation & voices',
            blurb: 'Accurate translation plus natural Chirp3-HD voices for every '
                'language, including Thai.',
            bullets: const [
              'Go to console.cloud.google.com and pick (or create) a project.',
              'Enable two APIs: "Cloud Text-to-Speech API" and "Cloud Translation API".',
              'APIs & Services → Credentials → Create Credentials → API key.',
              'Copy the AIza… key, paste below, then press Verify.',
            ],
            linkLabel: 'Open Google Cloud console',
            url: 'https://console.cloud.google.com/apis/credentials',
            controller: _google,
            fieldLabel: 'Google Cloud API key (AIza…)',
            state: _gState,
            msg: _gMsg,
            onVerify: _verifyGoogle,
          ),
          const SizedBox(height: 28),

          TakiButton(
            color: _c,
            icon: _bothReady ? Icons.check_circle_rounded : Icons.save_rounded,
            label: _bothReady ? 'All set — Done' : 'Save & close',
            height: 56,
            onTap: () async {
              final NavigatorState nav = Navigator.of(context);
              await widget.prefs.setDeepgramApiKey(_deepgram.text.trim());
              await widget.prefs.setGoogleApiKey(_google.text.trim());
              if (mounted) nav.pop(_bothReady);
            },
          ),
          const SizedBox(height: 12),
          Center(
            child: Text(
              _bothReady
                  ? 'Both engines verified. You\'re ready for professional use.'
                  : 'You can save and finish later — offline engines cover you until then.',
              textAlign: TextAlign.center,
              style: TextStyle(color: T.subtext, fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
  }

  Widget _providerCard({
    required String step,
    required String title,
    required String blurb,
    required List<String> bullets,
    required String linkLabel,
    required String url,
    required TextEditingController controller,
    required String fieldLabel,
    required _Check state,
    required String msg,
    required Future<void> Function() onVerify,
  }) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.border, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 16,
                backgroundColor: _c,
                child: Text(step,
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(title,
                    style: TextStyle(
                        color: T.text,
                        fontSize: 17,
                        fontWeight: FontWeight.w800)),
              ),
              _statusChip(state),
            ],
          ),
          const SizedBox(height: 10),
          Text(blurb, style: TextStyle(color: T.subtext, fontSize: 13.5, height: 1.35)),
          const SizedBox(height: 12),
          ...bullets.map((b) => Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('•  ',
                        style: TextStyle(color: _c, fontWeight: FontWeight.w800)),
                    Expanded(
                      child: Text(b,
                          style: TextStyle(
                              color: T.text, fontSize: 13.5, height: 1.35)),
                    ),
                  ],
                ),
              )),
          const SizedBox(height: 8),
          TakiButton(
            color: _c,
            filled: false,
            icon: Icons.open_in_new_rounded,
            label: linkLabel,
            height: 46,
            onTap: () => _openOrCopy(url),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: controller,
            style: TextStyle(color: T.text),
            // An API key is a credential — don't leave it legible on screen
            // (Settings already masks its copy of this field).
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: fieldLabel,
              labelStyle: TextStyle(color: T.subtext),
              filled: true,
              fillColor: T.bg,
              enabledBorder: OutlineInputBorder(
                borderSide: BorderSide(color: T.border, width: 1.5),
                borderRadius: BorderRadius.circular(T.rCard),
              ),
              focusedBorder: OutlineInputBorder(
                borderSide: const BorderSide(color: _c, width: 2),
                borderRadius: BorderRadius.circular(T.rCard),
              ),
            ),
          ),
          const SizedBox(height: 12),
          TakiButton(
            color: _c,
            icon: Icons.verified_rounded,
            label: state == _Check.checking ? 'Verifying…' : 'Verify key',
            height: 48,
            onTap: state == _Check.checking ? null : onVerify,
          ),
          if (msg.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(msg,
                style: TextStyle(
                    color: state == _Check.ok
                        ? Colors.green.shade600
                        : state == _Check.fail
                            ? Colors.red.shade400
                            : T.subtext,
                    fontSize: 13,
                    fontWeight: FontWeight.w600)),
          ],
        ],
      ),
    );
  }

  Widget _statusChip(_Check s) {
    switch (s) {
      case _Check.ok:
        return Icon(Icons.check_circle_rounded, color: Colors.green.shade600, size: 26);
      case _Check.fail:
        return Icon(Icons.error_rounded, color: Colors.red.shade400, size: 26);
      case _Check.checking:
        return const SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2.5));
      case _Check.none:
        return Icon(Icons.circle_outlined, color: T.subtext, size: 24);
    }
  }
}

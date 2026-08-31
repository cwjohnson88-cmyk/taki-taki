/// ONLINE TTS adapter — Google Cloud Text-to-Speech (REST, API-key auth).
///
/// Real, natural MALE and FEMALE voices per language (e.g. Thai male voices via
/// Chirp3-HD) — the thing the device's bare voice list can't do. We pick a voice
/// matching the requested [voiceGender] (the original speaker's gender), fetch
/// the audio, and play it ourselves (Google returns MP3 bytes). Falls back via
/// the hybrid wrapper when offline / no key. All Google specifics stay here.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;

import 'http_shared.dart';
import 'package:path_provider/path_provider.dart';

import '../../languages.dart';
import 'pack_audio_store.dart';
import '../../net/net_status.dart';
import '../pipeline_events.dart';
import '../preparable.dart';
import '../synthesizer.dart';

class _Voice {
  const _Voice(this.name, this.languageCode, this.gender);
  final String name;
  final String languageCode;
  final String gender; // MALE / FEMALE / NEUTRAL
}

/// A synthesized phrase plus the exact start time (in the audio's own timeline,
/// seconds) of each highlight unit — for accurate karaoke highlighting.
class MarkedSpeech {
  const MarkedSpeech(this.path, this.startSec);
  final String path;
  final List<double> startSec;
}

class GoogleCloudTts implements Synthesizer, Preparable {
  /// [mixWithOthers] = play WITHOUT requesting audio focus (AndroidAudioFocus.none).
  /// Needed in ambient mode so the read-out doesn't interrupt the mic capture
  /// that's recording at the same time. Default false (take-turns is half-duplex
  /// and wants normal focus).
  /// [gain] (≥1.0) is an optional software volume boost applied to the LINEAR16
  /// PCM before playback — louder on any phone/route (incl. the quiet Bluetooth
  /// SCO call stream where the media-volume slider has no effect).
  GoogleCloudTts(this._apiKey,
      {this.mixWithOthers = false,
      this.forceMedia = false,
      this.lowLatency = false,
      this.gain});

  final String Function() _apiKey;
  final bool mixWithOthers;

  /// Use Android's low-latency (SoundPool) path instead of the MediaPlayer. The
  /// MediaPlayer offloads audio (NuPlayer), and that offload warm-up garbles very
  /// short clips into a "whoosh" — bad for flashcards (single letters/words).
  /// SoundPool plays short clips instantly and cleanly. No position events, so
  /// don't use this where karaoke highlighting is needed (Learn/Practice).
  final bool lowLatency;
  bool _lowLatencySet = false;

  /// Force a MEDIA / NORMAL-mode audio session so playback stays on the A2DP
  /// Bluetooth earbuds (stereo, pannable) even while the phone mic is recording —
  /// for the two-earbud interpreter. Otherwise the session can drop to the
  /// speaker/earpiece (call-style routing).
  final bool forceMedia;
  final double Function()? gain;
  final AudioPlayer _player = AudioPlayer();
  final Map<String, List<_Voice>> _voicesByLang = {}; // mtCode -> voices
  StreamSubscription<void>? _completeSub;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  Duration _total = Duration.zero;
  bool _ctxSet = false;

  /// Stereo balance for playback: -1.0 = left ear only, +1.0 = right ear only,
  /// 0 = both. The two-earbud interpreter sets this to send each translation to
  /// the listener's ear.
  double balance = 0.0;

  /// Rotates temp output files so a freshly-synthesized clip never overwrites the
  /// WAV the player is still reading (a source of intermittent no-sound on rapid
  /// or very short utterances).
  int _fileSlot = 0;

  /// Bumped by every speak() and stop(). An in-flight speak checks this right
  /// before play() and bails if a newer speak/stop has superseded it — so rapid
  /// taps don't fight over the single shared player (the newest tap wins).
  int _playGen = 0;

  /// Pre-fetch the voice list for each language so the FIRST turn doesn't pay the
  /// (~1-2s) voices HTTP mid-turn. Cheap + cached; safe to call repeatedly.
  @override
  Future<void> prepare(Iterable<LangCode> languages) async {
    final String key = _apiKey();
    if (key.isEmpty) return;
    // Fetch voice lists in the BACKGROUND — never block prepare (offline this
    // HTTP would stall the "preparing…" screen). Warms the cache when online.
    for (final LangCode c in languages) {
      unawaited(_loadVoices(languageFor(c).mtCode, key)
          .catchError((_) => <_Voice>[]));
    }
  }

  @override
  Stream<SynthEvent> speak(String text, LangCode targetLang,
      {String? voiceGender, double rate = 1.0}) {
    final StreamController<SynthEvent> out = StreamController<SynthEvent>();
    final int myGen = ++_playGen;
    () async {
      try {
        final String key = _apiKey();
        // Play without grabbing audio focus when mixing (ambient): otherwise the
        // concurrent mic recorder gets paused. forceMedia pins a MEDIA/NORMAL-mode
        // session so output stays on the A2DP earbuds (interpreter).
        if (!_ctxSet && (mixWithOthers || forceMedia)) {
          await _player.setAudioContext(forceMedia
              ? AudioContext(
                  android: AudioContextAndroid(
                    isSpeakerphoneOn: false,
                    stayAwake: false,
                    contentType: AndroidContentType.music,
                    usageType: AndroidUsageType.media,
                    audioFocus: AndroidAudioFocus.none,
                    audioMode: AndroidAudioMode.normal,
                  ),
                )
              : AudioContextConfig(focus: AudioContextConfigFocus.mixWithOthers)
                  .build());
          _ctxSet = true;
        }

        Uint8List audio;
        String ext;
        // 1) BUNDLED pre-rendered audio (built offline, validated loud) — instant,
        //    fully offline, no key/cloud needed, never silent.
        final Uint8List? bundled =
            await _loadBundled(text, targetLang, voiceGender, rate);
        if (bundled != null) {
          audio = bundled; // MP3, already full-quality — no gain/silence pass
          ext = 'mp3';
        } else {
          if (key.isEmpty) throw StateError('Google API key not set');
          // 2) on-device cache if present (offline), else 3) synth + cache.
          audio = await _rawAudio(text, targetLang, voiceGender, key, rate);
          final double g = gain?.call() ?? 1.0;
          if (g > 1.0) audio = _amplifyWav(audio, g);
          // Lead-in/out silence so a late audio route (Bluetooth A2DP) or a very
          // short clip isn't clipped at the edges.
          audio = _prependSilence(audio, 250);
          audio = _appendSilence(audio, 200);
          ext = 'wav';
        }

        if (lowLatency && !_lowLatencySet) {
          try {
            await _player.setPlayerMode(PlayerMode.lowLatency);
          } catch (_) {}
          _lowLatencySet = true;
        }
        await _player.setVolume(1.0);
        final Directory dir = await getTemporaryDirectory();
        _fileSlot = (_fileSlot + 1) % 3; // rotate so the playing file isn't reused
        final File f = File('${dir.path}/cloud_tts_$_fileSlot.$ext');
        await f.writeAsBytes(audio, flush: true);

        await _completeSub?.cancel();
        await _posSub?.cancel();
        await _durSub?.cancel();
        _total = Duration.zero;
        _completeSub = _player.onPlayerComplete.listen((_) {
          if (!out.isClosed) {
            out.add(const SynthCompleted());
            out.close();
          }
        });
        // Position/duration updates drive syllable highlighting in Learn/Practice.
        _durSub = _player.onDurationChanged.listen((Duration d) => _total = d);
        _posSub = _player.onPositionChanged.listen((Duration p) {
          if (!out.isClosed) out.add(SynthProgress(p, _total));
        });
        // A newer tap (or a stop) arrived while we were preparing — don't play
        // this stale clip over it.
        if (myGen != _playGen) {
          if (!out.isClosed) {
            out.add(const SynthCompleted());
            await out.close();
          }
          return;
        }
        await _player.stop();
        try {
          await _player.setBalance(balance);
        } catch (_) {}
        await _player.play(DeviceFileSource(f.path));
        if (!out.isClosed) out.add(const SynthStarted());
      } catch (e) {
        debugPrint('[cloudTTS] $e');
        if (!out.isClosed) {
          out.addError(e);
          await out.close();
        }
      }
    }();
    return out.stream;
  }

  /// Route playback to the EARPIECE (top of phone, held to the ear like a call)
  /// instead of the loudspeaker — quiet + directional, so a nearby phone barely
  /// hears it (used by hands-free paired mode). Pass false to go back to normal.
  Future<void> setEarpiece(bool earpiece) async {
    _ctxSet = true; // we now manage the audio context explicitly
    await _player.setAudioContext(
      AudioContextConfig(
        route: earpiece
            ? AudioContextConfigRoute.earpiece
            : AudioContextConfigRoute.system,
        focus: mixWithOthers
            ? AudioContextConfigFocus.mixWithOthers
            : AudioContextConfigFocus.gain,
      ).build(),
    );
  }

  /// Synthesize [units] with an SSML `<mark>` before each, on the v1beta1 endpoint
  /// with a timepoint-capable voice (Neural2/Wavenet/Standard — Chirp3-HD returns
  /// NO timepoints), so we learn the EXACT start time of every unit for karaoke
  /// highlighting. Writes a temp WAV and returns its path + per-unit start seconds.
  /// Returns null on no-key / unsupported / failure so the caller can fall back.
  Future<MarkedSpeech?> prepareMarked(List<String> units, LangCode lang,
      {String? voiceGender, double rate = 1.0}) async {
    try {
      final String key = _apiKey();
      if (key.isEmpty || units.isEmpty) return null;
      final _Voice? v = await _pickMarkableVoice(lang, voiceGender, key);
      if (v == null) return null;
      // Thai/Chinese/etc. are written without spaces; rejoin units accordingly so
      // the spoken text matches the original phrase. Marks are non-audible.
      final String mt = languageFor(lang).mtCode;
      final bool perChar =
          mt == 'zh' || mt == 'ja' || mt == 'th' || mt == 'ko';
      final String sep = perChar ? '' : ' ';
      final StringBuffer ssml = StringBuffer('<speak>');
      for (int i = 0; i < units.length; i++) {
        ssml.write('<mark name="m$i"/>');
        ssml.write(_ssmlEscape(units[i]));
        ssml.write(sep);
      }
      ssml.write('</speak>');
      final http.Response resp = await sharedHttp
          .post(
            Uri.parse(
                'https://texttospeech.googleapis.com/v1beta1/text:synthesize?key=$key'),
            headers: {'Content-Type': 'application/json; charset=utf-8'},
            body: utf8.encode(jsonEncode({
              'input': {'ssml': ssml.toString()},
              'voice': {'languageCode': v.languageCode, 'name': v.name},
              'audioConfig': {
                'audioEncoding': 'LINEAR16',
                'sampleRateHertz': 24000,
                'speakingRate': rate.clamp(0.25, 4.0),
              },
              'enableTimePointing': ['SSML_MARK'],
            })),
          )
          .timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) {
        // Truncated — the error body echoes the text we asked it to speak.
        debugPrint('[markedTTS] ${resp.statusCode}: '
            '${resp.body.substring(0, resp.body.length.clamp(0, 200))}');
        return null;
      }
      final Map<String, dynamic> body =
          jsonDecode(resp.body) as Map<String, dynamic>;
      final String? b64 = body['audioContent'] as String?;
      if (b64 == null) return null;
      Uint8List audio = base64Decode(b64);
      final double g = gain?.call() ?? 1.0;
      if (g > 1.0) audio = _amplifyWav(audio, g);
      final Map<String, double> byName = <String, double>{};
      for (final dynamic tp
          in (body['timepoints'] as List<dynamic>?) ?? const <dynamic>[]) {
        final Map<String, dynamic> m = tp as Map<String, dynamic>;
        byName[m['markName'] as String] =
            ((m['timeSeconds'] ?? 0) as num).toDouble();
      }
      double last = 0;
      final List<double> starts = <double>[];
      for (int i = 0; i < units.length; i++) {
        last = byName['m$i'] ?? last;
        starts.add(last);
      }
      final Directory dir = await getTemporaryDirectory();
      final File f = File('${dir.path}/cloud_tts_marked.wav');
      await f.writeAsBytes(audio, flush: true);
      return MarkedSpeech(f.path, starts);
    } catch (e) {
      debugPrint('[markedTTS] $e');
      return null;
    }
  }

  /// For a language+gender that has NO timepoint-capable voice (e.g. male Thai:
  /// every male Thai voice is Chirp3-HD, which returns no SSML marks): synthesize
  /// the NATURAL voice in the correct gender to a file and spread its REAL
  /// duration across [units] proportionally to each unit's length, so the
  /// highlight still tracks the audio in the right voice. Returns null on failure
  /// so the caller can fall back to the pure estimate.
  Future<MarkedSpeech?> prepareTimed(List<String> units, LangCode lang,
      {String? voiceGender, double rate = 1.0}) async {
    try {
      final String key = _apiKey();
      if (key.isEmpty || units.isEmpty) return null;
      final String mt = languageFor(lang).mtCode;
      final bool perChar =
          mt == 'zh' || mt == 'ja' || mt == 'th' || mt == 'ko';
      final String text = units.join(perChar ? '' : ' ');
      final Uint8List rawSrc = await _rawAudio(text, lang, voiceGender, key, rate);
      if (rawSrc.length <= 44) return null;
      Uint8List audio = Uint8List.fromList(rawSrc); // copy — never mutate cache
      final double g = gain?.call() ?? 1.0;
      if (g > 1.0) audio = _amplifyWav(audio, g);
      final double dur = _wavDurationSec(audio);
      if (dur <= 0) return null;
      final Directory dir = await getTemporaryDirectory();
      final File f = File('${dir.path}/cloud_tts_timed.wav');
      await f.writeAsBytes(audio, flush: true);
      final List<int> weights = units
          .map((String u) => u.runes.isEmpty ? 1 : u.runes.length)
          .toList();
      final int totalW = weights.fold<int>(0, (int a, int b) => a + b);
      final List<double> starts = <double>[];
      double acc = 0;
      for (final int w in weights) {
        starts.add(totalW <= 0 ? 0 : dur * (acc / totalW));
        acc += w;
      }
      return MarkedSpeech(f.path, starts);
    } catch (e) {
      debugPrint('[timedTTS] $e');
      return null;
    }
  }

  /// Seconds of audio in a LINEAR16 WAV (data chunk size / byte rate).
  double _wavDurationSec(Uint8List wav) {
    if (wav.length < 44) return 0;
    final ByteData bd = ByteData.sublistView(wav);
    int pos = 12, sampleRate = 24000, channels = 1, bits = 16, dataSize = 0;
    while (pos + 8 <= wav.length) {
      final String id = String.fromCharCodes(wav, pos, pos + 4);
      final int size = bd.getUint32(pos + 4, Endian.little);
      if (id == 'fmt ') {
        channels = bd.getUint16(pos + 10, Endian.little);
        sampleRate = bd.getUint32(pos + 12, Endian.little);
        bits = bd.getUint16(pos + 22, Endian.little);
      } else if (id == 'data') {
        dataSize = size;
        break;
      }
      pos += 8 + size + (size.isOdd ? 1 : 0);
    }
    final int byteRate = sampleRate * channels * (bits ~/ 8);
    return byteRate <= 0 ? 0 : dataSize / byteRate;
  }

  /// Play an already-prepared file (e.g. from [prepareMarked]), emitting the same
  /// lifecycle events as [speak].
  Stream<SynthEvent> playFile(String path) {
    final StreamController<SynthEvent> out = StreamController<SynthEvent>();
    () async {
      try {
        await _player.setVolume(1.0);
        await _completeSub?.cancel();
        await _posSub?.cancel();
        await _durSub?.cancel();
        _total = Duration.zero;
        _completeSub = _player.onPlayerComplete.listen((_) {
          if (!out.isClosed) {
            out.add(const SynthCompleted());
            out.close();
          }
        });
        _durSub = _player.onDurationChanged.listen((Duration d) => _total = d);
        _posSub = _player.onPositionChanged.listen((Duration p) {
          if (!out.isClosed) out.add(SynthProgress(p, _total));
        });
        await _player.stop();
        await _player.play(DeviceFileSource(path));
        if (!out.isClosed) out.add(const SynthStarted());
      } catch (e) {
        debugPrint('[markedTTS play] $e');
        if (!out.isClosed) {
          out.addError(e);
          await out.close();
        }
      }
    }();
    return out.stream;
  }

  String _ssmlEscape(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  /// Pick the best TIMEPOINT-capable voice (Neural2 > Wavenet > Standard) for
  /// [code]/[gender]. Chirp3-HD and Studio are excluded (no SSML-mark timepoints).
  Future<_Voice?> _pickMarkableVoice(
      LangCode code, String? gender, String key) async {
    final String mt = languageFor(code).mtCode;
    final String ttsLocale = languageFor(code).ttsLocale.toLowerCase();
    final List<_Voice> voices = await _loadVoices(mt, key);
    int rank(String name) {
      final String n = name.toLowerCase();
      if (n.contains('neural2')) return 0;
      if (n.contains('wavenet')) return 1;
      if (n.contains('standard')) return 2;
      return 9;
    }

    final String? want = gender == 'female'
        ? 'FEMALE'
        : gender == 'male'
            ? 'MALE'
            : null;
    final List<_Voice> cands = voices
        .where((v) => rank(v.name) < 9 && (want == null || v.gender == want))
        .toList();
    // No timepoint-capable voice for the REQUESTED gender (e.g. Thai has only
    // female Neural2/Standard). Return null rather than a wrong-gender voice —
    // the caller then synthesizes the correct-gender natural voice with an
    // estimated (duration-proportional) highlight instead. Gender wins.
    if (cands.isEmpty) return null;
    cands.sort((a, b) {
      final int ar = a.languageCode.toLowerCase() == ttsLocale ? 0 : 1;
      final int br = b.languageCode.toLowerCase() == ttsLocale ? 0 : 1;
      if (ar != br) return ar.compareTo(br);
      final int rr = rank(a.name).compareTo(rank(b.name));
      if (rr != 0) return rr;
      return a.name.compareTo(b.name); // lock to one voice (see _pickVoice)
    });
    return cands.first;
  }

  @override
  Future<void> stop() async {
    _playGen++; // invalidate any in-flight speak so it won't play after this stop
    await _completeSub?.cancel();
    _completeSub = null;
    await _posSub?.cancel();
    _posSub = null;
    await _durSub?.cancel();
    _durSub = null;
    await _player.stop();
  }

  /// Boost the 16-bit PCM in a LINEAR16 WAV by [gain] with hard clipping. Mutates
  /// and returns the same buffer. Scans for the 'data' chunk so it's robust to
  /// header size.
  Uint8List _amplifyWav(Uint8List wav, double gain) {
    if (wav.length < 44) return wav;
    final ByteData bd = ByteData.sublistView(wav);
    int pos = 12; // past "RIFF"<size>"WAVE"
    int dataStart = 44;
    int dataEnd = wav.length;
    while (pos + 8 <= wav.length) {
      final String id = String.fromCharCodes(wav, pos, pos + 4);
      final int size = bd.getUint32(pos + 4, Endian.little);
      if (id == 'data') {
        dataStart = pos + 8;
        dataEnd =
            (dataStart + size <= wav.length) ? dataStart + size : wav.length;
        break;
      }
      pos += 8 + size + (size.isOdd ? 1 : 0);
    }
    for (int i = dataStart; i + 1 < dataEnd; i += 2) {
      int s = (bd.getInt16(i, Endian.little) * gain).round();
      if (s > 32767) {
        s = 32767;
      } else if (s < -32768) {
        s = -32768;
      }
      bd.setInt16(i, s, Endian.little);
    }
    return wav;
  }

  /// Insert [ms] of leading silence into a LINEAR16 WAV (after the header), so a
  /// late-starting audio route doesn't clip the first syllable. Updates the data
  /// and RIFF chunk sizes; reads sample rate / channels / bit depth from `fmt `.
  Uint8List _prependSilence(Uint8List wav, int ms) {
    if (wav.length < 44) return wav;
    final ByteData bd = ByteData.sublistView(wav);
    int sampleRate = 24000, channels = 1, bits = 16;
    int pos = 12, dataStart = -1, dataSizePos = -1, dataSize = 0;
    while (pos + 8 <= wav.length) {
      final String id = String.fromCharCodes(wav, pos, pos + 4);
      final int size = bd.getUint32(pos + 4, Endian.little);
      if (id == 'fmt ') {
        channels = bd.getUint16(pos + 10, Endian.little);
        sampleRate = bd.getUint32(pos + 12, Endian.little);
        bits = bd.getUint16(pos + 22, Endian.little);
      } else if (id == 'data') {
        dataStart = pos + 8;
        dataSizePos = pos + 4;
        dataSize = size;
        break;
      }
      pos += 8 + size + (size.isOdd ? 1 : 0);
    }
    if (dataStart < 0) return wav;
    final int blockAlign = channels * (bits ~/ 8);
    int silence = (ms * sampleRate * blockAlign) ~/ 1000;
    silence -= silence % (blockAlign == 0 ? 1 : blockAlign); // frame-align
    if (silence <= 0) return wav;
    final Uint8List out = Uint8List(wav.length + silence);
    out.setRange(0, dataStart, wav); // header + up to the audio bytes
    // [dataStart, dataStart+silence) stays zero = silence
    out.setRange(dataStart + silence, out.length, wav, dataStart);
    final ByteData obd = ByteData.sublistView(out);
    obd.setUint32(dataSizePos, dataSize + silence, Endian.little);
    obd.setUint32(4, obd.getUint32(4, Endian.little) + silence, Endian.little);
    return out;
  }

  /// Append [ms] of trailing silence to a LINEAR16 WAV (data must be the last
  /// chunk, which it is for Google's output). Stops short clips being clipped at
  /// the end. No-op if it can't safely append.
  Uint8List _appendSilence(Uint8List wav, int ms) {
    if (wav.length < 44) return wav;
    final ByteData bd = ByteData.sublistView(wav);
    int sampleRate = 24000, channels = 1, bits = 16;
    int pos = 12, dataStart = -1, dataSizePos = -1, dataSize = 0;
    while (pos + 8 <= wav.length) {
      final String id = String.fromCharCodes(wav, pos, pos + 4);
      final int size = bd.getUint32(pos + 4, Endian.little);
      if (id == 'fmt ') {
        channels = bd.getUint16(pos + 10, Endian.little);
        sampleRate = bd.getUint32(pos + 12, Endian.little);
        bits = bd.getUint16(pos + 22, Endian.little);
      } else if (id == 'data') {
        dataStart = pos + 8;
        dataSizePos = pos + 4;
        dataSize = size;
        break;
      }
      pos += 8 + size + (size.isOdd ? 1 : 0);
    }
    if (dataStart < 0) return wav;
    if (dataStart + dataSize < wav.length) return wav; // data not last → skip
    final int blockAlign = channels * (bits ~/ 8);
    int silence = (ms * sampleRate * blockAlign) ~/ 1000;
    silence -= silence % (blockAlign == 0 ? 1 : blockAlign);
    if (silence <= 0) return wav;
    final Uint8List out = Uint8List(wav.length + silence); // trailing zeros
    out.setRange(0, wav.length, wav);
    final ByteData obd = ByteData.sublistView(out);
    obd.setUint32(dataSizePos, dataSize + silence, Endian.little);
    obd.setUint32(4, obd.getUint32(4, Endian.little) + silence, Endian.little);
    return out;
  }

  /// Raw cloud WAV for [text], served from the persistent on-device cache when
  /// available (offline-capable), otherwise synthesized and cached. Gain/silence
  /// are applied at playback, NOT cached, so the cache survives volume changes.
  // A synthesized clip whose peak amplitude is below this is treated as a failed
  // (near-silent) synthesis — the cloud sometimes returns these under load. We
  // never cache them and re-synthesize instead. Real speech peaks ~10000-32000.
  static const int _kMinPeak = 1500;

  /// Max absolute 16-bit sample in a LINEAR16 WAV (0 if unreadable). Used to
  /// detect near-silent / degraded synthesis.
  int _peak(Uint8List wav) {
    if (wav.length < 44) return 0;
    final ByteData bd = ByteData.sublistView(wav);
    int pos = 12;
    while (pos + 8 <= wav.length) {
      final String id = String.fromCharCodes(wav, pos, pos + 4);
      final int sz = bd.getUint32(pos + 4, Endian.little);
      if (id == 'data') {
        final int start = pos + 8;
        final int end = (start + sz <= wav.length) ? start + sz : wav.length;
        int mx = 0;
        for (int i = start; i + 1 < end; i += 2) {
          int s = bd.getInt16(i, Endian.little);
          if (s < 0) s = -s;
          if (s > mx) mx = s;
        }
        return mx;
      }
      pos += 8 + sz + (sz & 1);
    }
    return 0;
  }

  /// Synthesize with up to 3 tries, rejecting near-silent results (the cloud
  /// occasionally returns silence under load). Returns the best clip we got.
  Future<Uint8List> _synthLoud(
      String text, LangCode lang, String? gender, String key, double rate) async {
    Uint8List best = Uint8List(0);
    int bestPeak = -1;
    for (int attempt = 0; attempt < 3; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 350));
      }
      final _Voice voice = await _pickVoice(lang, gender, key);
      final Uint8List raw = await _synthesize(text, voice, key, rate);
      final int pk = _peak(raw);
      if (pk > bestPeak) {
        best = raw;
        bestPeak = pk;
      }
      if (pk >= _kMinPeak) break; // good clip
    }
    return best;
  }

  /// Pre-rendered MP3 for this phrase, keyed by the SAME hash as the runtime
  /// cache. Instant, fully offline, validated loud at render time, no cloud call.
  ///
  /// Looks in the DOWNLOADED pack first ([PackAudioStore]), then falls back to
  /// anything still bundled in the APK. The app used to ship every language's
  /// audio (84 MB delivered to every device); packs are now fetched per language
  /// on first run or on purchase, so the bundle path only matters during the
  /// transition and for any language deliberately left in the binary.
  /// Returns null when there's no pre-rendered clip — the caller synthesizes.
  /// True when this exact clip is ALREADY on the device — a downloaded pack
  /// file, a bundled one, or a previously-synthesized cache entry.
  ///
  /// Exists so [HybridSynthesizer] can route to this adapter even with NO API
  /// key. Playing a local MP3 needs no key and costs nothing, but the hybrid
  /// used to skip this adapter entirely whenever the key was empty — so free
  /// users downloaded ~3 MB of native-speaker audio per language and then heard
  /// robotic device TTS instead, with the good files sitting unused on disk.
  Future<bool> hasLocalAudio(String text, LangCode lang,
      {String? gender, double rate = 1.0}) async {
    if (await _loadBundled(text, lang, gender, rate) != null) return true;
    try {
      return (await _cacheFile(text, lang, gender, rate)).existsSync();
    } catch (_) {
      return false;
    }
  }

  Future<Uint8List?> _loadBundled(
      String text, LangCode lang, String? gender, double rate) async {
    final String mt = languageFor(lang).mtCode;
    final String g = gender == 'female' ? 'f' : 'm';
    final String h = _stableHash('$mt|$g|$rate|$text');
    // 1) downloaded pack
    try {
      final File f = await PackAudioStore.instance.clipFile(mt, h);
      if (f.existsSync()) return await f.readAsBytes();
    } catch (_) {/* fall through to the bundle */}
    // 2) still bundled (transition / deliberately-shipped languages)
    try {
      final ByteData d =
          await rootBundle.load('assets/lang_packs/audio/$mt/$h.mp3');
      return d.buffer.asUint8List(d.offsetInBytes, d.lengthInBytes);
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List> _rawAudio(String text, LangCode lang, String? gender,
      String key, double rate) async {
    final File cf = await _cacheFile(text, lang, gender, rate);
    if (await cf.exists()) {
      try {
        final Uint8List b = await cf.readAsBytes();
        // Reject a poisoned (near-silent) cached clip and re-synthesize it.
        if (b.length > 44 && _peak(b) >= _kMinPeak) return b;
      } catch (_) {}
    }
    if (!NetStatus.instance.isOnline) {
      throw StateError('offline and clip not cached');
    }
    final Uint8List raw = await _synthLoud(text, lang, gender, key, rate);
    // Only cache GOOD audio — never poison the cache with a silent clip.
    if (_peak(raw) >= _kMinPeak) {
      try {
        await cf.writeAsBytes(raw, flush: true);
      } catch (_) {}
    }
    return raw;
  }

  Future<File> _cacheFile(
      String text, LangCode lang, String? gender, double rate) async {
    final Directory base = await getApplicationSupportDirectory();
    final Directory d = Directory('${base.path}/tts_cache');
    if (!await d.exists()) await d.create(recursive: true);
    final String mt = languageFor(lang).mtCode;
    final String g = gender == 'female'
        ? 'f'
        : gender == 'male'
            ? 'm'
            : 'n';
    return File('${d.path}/${_stableHash('$mt|$g|$rate|$text')}.wav');
  }

  /// Deterministic 64-bit FNV-1a, rendered as UNSIGNED hex with no leading zeros —
  /// must byte-for-byte match Python's format(h,'x') used by tools/render_pack_audio
  /// so bundled-audio filenames line up. (Dart ints are signed: toRadixString on a
  /// high-bit-set value yields "-..." which would never match the bundle.)
  String _stableHash(String s) {
    int h = 0xcbf29ce484222325;
    for (final int b in utf8.encode(s)) {
      h = (h ^ b) & 0xFFFFFFFFFFFFFFFF;
      h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    final int hi = (h >> 32) & 0xFFFFFFFF; // top 32 bits, unsigned
    final int lo = h & 0xFFFFFFFF; // low 32 bits, unsigned
    if (hi == 0) return lo.toRadixString(16);
    return hi.toRadixString(16) + lo.toRadixString(16).padLeft(8, '0');
  }

  /// Warm the on-device cache for a set of phrases (e.g. a whole flashcard pack)
  /// so they play instantly and fully offline afterwards. Best-effort; skips
  /// already-cached clips; no-op offline / without a key.
  Future<void> prefetch(Iterable<String> texts, LangCode lang,
      {String? voiceGender, double rate = 1.0}) async {
    final String key = _apiKey();
    if (key.isEmpty || !NetStatus.instance.isOnline) return;
    for (final String t in texts) {
      if (t.trim().isEmpty) continue;
      try {
        final File cf = await _cacheFile(t, lang, voiceGender, rate);
        if (await cf.exists() && _peak(await cf.readAsBytes()) >= _kMinPeak) {
          continue; // already cached & good
        }
        final Uint8List raw = await _synthLoud(t, lang, voiceGender, key, rate);
        if (_peak(raw) >= _kMinPeak) {
          await cf.writeAsBytes(raw, flush: true); // cache only good audio
        }
        // Gentle pace so we don't hammer the cloud into rate-limiting (which
        // makes it return silence). ~1.5/sec keeps a whole pack under typical
        // per-minute quotas; it's a one-time background fill.
        await Future<void>.delayed(const Duration(milliseconds: 650));
      } catch (_) {/* best effort */}
    }
  }

  Future<Uint8List> _synthesize(
      String text, _Voice v, String key, double rate) async {
    final http.Response resp = await sharedHttp
        .post(
          Uri.parse(
              'https://texttospeech.googleapis.com/v1/text:synthesize?key=$key'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'input': {'text': text},
            'voice': {'languageCode': v.languageCode, 'name': v.name},
            // LINEAR16 (lossless WAV) avoids MP3 compression crackle.
            'audioConfig': {
              'audioEncoding': 'LINEAR16',
              'sampleRateHertz': 24000,
              'speakingRate': rate.clamp(0.25, 4.0),
            },
          }),
        )
        .timeout(const Duration(seconds: 10));
    if (resp.statusCode != 200) {
      throw http.ClientException('Cloud TTS ${resp.statusCode}: ${resp.body}');
    }
    final Map<String, dynamic> body =
        jsonDecode(resp.body) as Map<String, dynamic>;
    return base64Decode(body['audioContent'] as String);
  }

  /// Choose a voice for [code] matching [gender], preferring the right region
  /// and the CLEAREST voice tier — Chirp3-HD (Google's newest, highest-fidelity,
  /// best tonal detail for Thai/Chinese) first, down to Standard last. Audio
  /// clarity is a core learning feature; cloud TTS is a paid-tier cost anyway.
  Future<_Voice> _pickVoice(
      LangCode code, String? gender, String key) async {
    final String mt = languageFor(code).mtCode;
    final String ttsLocale = languageFor(code).ttsLocale.toLowerCase();
    final List<_Voice> voices = await _loadVoices(mt, key);
    if (voices.isEmpty) throw StateError('No cloud voices for $mt');

    final String? want = gender == 'female'
        ? 'FEMALE'
        : gender == 'male'
            ? 'MALE'
            : null;
    List<_Voice> cands =
        voices.where((v) => want == null || v.gender == want).toList();
    if (cands.isEmpty) cands = voices;

    // Lower = clearer/newer. Chirp3-HD first (crispest, best tone reproduction),
    // then Studio, Neural2, WaveNet, and Standard (oldest/least clear) last.
    int tierRank(String name) {
      final String n = name.toLowerCase();
      if (n.contains('chirp3')) return 0;
      if (n.contains('studio')) return 1;
      if (n.contains('neural2')) return 2;
      if (n.contains('wavenet')) return 3;
      if (n.contains('standard')) return 4;
      return 5;
    }

    cands.sort((a, b) {
      final int ar = a.languageCode.toLowerCase() == ttsLocale ? 0 : 1;
      final int br = b.languageCode.toLowerCase() == ttsLocale ? 0 : 1;
      if (ar != br) return ar.compareTo(br);
      final int tr = tierRank(a.name).compareTo(tierRank(b.name));
      if (tr != 0) return tr;
      // Lock to ONE voice per language+gender: stable by name, so it never
      // flip-flops between voices of the same tier across taps / app runs.
      return a.name.compareTo(b.name);
    });
    return cands.first;
  }

  Future<List<_Voice>> _loadVoices(String mt, String key) async {
    final List<_Voice>? cached = _voicesByLang[mt];
    if (cached != null) return cached;
    final http.Response resp = await sharedHttp
        .get(Uri.parse(
            'https://texttospeech.googleapis.com/v1/voices?key=$key&languageCode=$mt'))
        .timeout(const Duration(seconds: 10));
    if (resp.statusCode != 200) {
      throw http.ClientException('Cloud TTS voices ${resp.statusCode}');
    }
    final Map<String, dynamic> body =
        jsonDecode(resp.body) as Map<String, dynamic>;
    final List<_Voice> list = ((body['voices'] ?? []) as List).map((e) {
      final Map<String, dynamic> v = e as Map<String, dynamic>;
      return _Voice(
        v['name'] as String,
        (v['languageCodes'] as List).first as String,
        (v['ssmlGender'] ?? 'NEUTRAL') as String,
      );
    }).toList();
    _voicesByLang[mt] = list;
    return list;
  }
}

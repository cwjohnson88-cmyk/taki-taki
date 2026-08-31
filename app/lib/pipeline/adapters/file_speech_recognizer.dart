/// Transcribe an audio FILE (a received voice message — WhatsApp/Telegram/Signal
/// voice note, voicemail, etc.) via Google Cloud Speech-to-Text (REST recognize).
///
/// The hard part is that OGG/Opus needs the ORIGINAL sample rate and apps differ
/// (WhatsApp 16 kHz, Telegram 48 kHz, Google 24 kHz) — Google won't auto-detect it.
/// We read the true rate from the file's `OpusHead`/WAV header. All Google STT REST
/// specifics live in this adapter (provider-abstraction rule).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'http_shared.dart';

/// Result of transcribing a voice file.
class FileTranscription {
  const FileTranscription({required this.text, required this.languageCode});

  /// The recognized text (may be empty if nothing was understood).
  final String text;

  /// BCP-47 language Google actually used/detected (e.g. 'ru-RU').
  final String languageCode;
}

/// The audio container/codec isn't one Google STT can read directly (e.g. AAC in
/// .m4a/.mp4 from some Messenger/Signal clips). Caller should surface a tip.
class UnsupportedAudioFormat implements Exception {
  UnsupportedAudioFormat(this.ext);
  final String ext;
  @override
  String toString() => 'Unsupported audio format: .$ext';
}

class FileSpeechRecognizer {
  FileSpeechRecognizer(this._apiKey);
  final String Function() _apiKey;

  /// Transcribe [path]. [primaryLanguage]/[altLanguages] are BCP-47 codes; passing
  /// a few alternatives lets Google pick the spoken one (you rarely know it).
  /// Throws [UnsupportedAudioFormat] for codecs Google STT can't read; returns an
  /// empty-text result if nothing was recognized.
  Future<FileTranscription> transcribe(
    String path, {
    required String primaryLanguage,
    List<String> altLanguages = const [],
  }) async {
    final String key = _apiKey();
    if (key.isEmpty) {
      throw StateError('Voice-message transcription needs a Google API key.');
    }
    final Uint8List bytes = await File(path).readAsBytes();
    final String ext = path.contains('.')
        ? path.split('.').last.toLowerCase()
        : '';
    final ({String encoding, int sampleRate})? cfg = _config(ext, bytes);
    if (cfg == null) throw UnsupportedAudioFormat(ext.isEmpty ? '?' : ext);

    final Map<String, dynamic> config = <String, dynamic>{
      'encoding': cfg.encoding,
      if (cfg.sampleRate > 0) 'sampleRateHertz': cfg.sampleRate,
      'languageCode': primaryLanguage,
      if (altLanguages.isNotEmpty) 'alternativeLanguageCodes': altLanguages,
      'enableAutomaticPunctuation': true,
      // A received message is translated accurately, profanity and all — no mask.
      'profanityFilter': false,
    };
    final http.Response r = await sharedHttp.post(
      Uri.parse('https://speech.googleapis.com/v1/speech:recognize?key=$key'),
      headers: const <String, String>{'Content-Type': 'application/json'},
      body: jsonEncode(<String, dynamic>{
        'config': config,
        'audio': <String, String>{'content': base64Encode(bytes)},
      }),
    );
    if (r.statusCode != 200) {
      // Truncated — the error body echoes the audio request metadata.
      debugPrint('[fileStt] ${r.statusCode}: '
          '${r.body.substring(0, r.body.length.clamp(0, 200))}');
      throw Exception('Transcription failed (${r.statusCode}).');
    }
    final Map<String, dynamic> json =
        jsonDecode(r.body) as Map<String, dynamic>;
    final List<dynamic> results =
        (json['results'] as List<dynamic>?) ?? const <dynamic>[];
    final StringBuffer sb = StringBuffer();
    String lang = primaryLanguage;
    for (final dynamic res in results) {
      final Map<String, dynamic> m = res as Map<String, dynamic>;
      final List<dynamic> alts =
          (m['alternatives'] as List<dynamic>?) ?? const <dynamic>[];
      if (alts.isNotEmpty) {
        final String t =
            (alts.first as Map<String, dynamic>)['transcript'] as String? ?? '';
        if (sb.isNotEmpty && t.isNotEmpty) sb.write(' ');
        sb.write(t.trim());
      }
      final String? lc = m['languageCode'] as String?;
      if (lc != null && lc.isNotEmpty) lang = lc;
    }
    return FileTranscription(text: sb.toString().trim(), languageCode: lang);
  }

  /// Map a file to a Google STT encoding + sample rate, or null if unsupported.
  ({String encoding, int sampleRate})? _config(String ext, Uint8List b) {
    switch (ext) {
      case 'ogg':
      case 'opus':
      case 'oga':
        return (encoding: 'OGG_OPUS', sampleRate: _opusRate(b) ?? 48000);
      case 'amr':
        return (encoding: 'AMR', sampleRate: 8000);
      case 'awb':
        return (encoding: 'AMR_WB', sampleRate: 16000);
      case 'flac':
        return (encoding: 'FLAC', sampleRate: 0); // Google reads rate from header
      case 'wav':
        return (encoding: 'LINEAR16', sampleRate: _wavRate(b) ?? 16000);
      default:
        // Shared temp files can lack a usable extension — sniff the header.
        if (_starts(b, const <int>[0x4F, 0x67, 0x67, 0x53])) {
          return (encoding: 'OGG_OPUS', sampleRate: _opusRate(b) ?? 48000); // OggS
        }
        if (_starts(b, const <int>[0x52, 0x49, 0x46, 0x46])) {
          return (encoding: 'LINEAR16', sampleRate: _wavRate(b) ?? 16000); // RIFF
        }
        if (_starts(b, const <int>[0x66, 0x4C, 0x61, 0x43])) {
          return (encoding: 'FLAC', sampleRate: 0); // fLaC
        }
        if (_starts(b, const <int>[0x23, 0x21, 0x41, 0x4D, 0x52])) {
          return (encoding: 'AMR', sampleRate: 8000); // #!AMR
        }
        return null; // m4a/aac/mp4/3gp/mp3 — not directly readable by STT
    }
  }

  bool _starts(Uint8List b, List<int> magic) {
    if (b.length < magic.length) return false;
    for (int i = 0; i < magic.length; i++) {
      if (b[i] != magic[i]) return false;
    }
    return true;
  }

  /// Read the original input sample rate from an Opus stream's `OpusHead` packet
  /// (RFC 7845): 4-byte little-endian field 12 bytes after the magic.
  int? _opusRate(Uint8List b) {
    const List<int> magic = <int>[0x4F, 0x70, 0x75, 0x73, 0x48, 0x65, 0x61, 0x64];
    for (int i = 0; i + 16 <= b.length; i++) {
      bool hit = true;
      for (int j = 0; j < 8; j++) {
        if (b[i + j] != magic[j]) {
          hit = false;
          break;
        }
      }
      if (hit) {
        return b[i + 12] |
            (b[i + 13] << 8) |
            (b[i + 14] << 16) |
            (b[i + 15] << 24);
      }
    }
    return null;
  }

  /// Standard PCM WAV: sample rate is a little-endian uint32 at byte offset 24.
  int? _wavRate(Uint8List b) {
    if (b.length < 28) return null;
    return b[24] | (b[25] << 8) | (b[26] << 16) | (b[27] << 24);
  }
}

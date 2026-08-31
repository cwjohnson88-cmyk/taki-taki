#!/usr/bin/env python3
"""Taki STT engine — local offline speech-to-text (localhost only).

faster-whisper (CTranslate2 Whisper) — real-time-ish on desktop CPU, unlike the
legacy Windows speech recognizer (which garbled everything). Covers every app
language. The desktop records a hold-to-talk clip and POSTs the WAV here.

  POST /transcribe   body = WAV bytes, header X-Lang: th   -> {"text": ...}
  GET  /health                                              -> {"ok": true}

Env: TAKI_STT_PORT (default 47822), TAKI_STT_MODEL (default "small").
"""
import io
import json
import os
import sys
import threading
import wave
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import numpy as np
from faster_whisper import WhisperModel

try:
    sys.stdout.reconfigure(encoding='utf-8', errors='replace')
    sys.stderr.reconfigure(encoding='utf-8', errors='replace')
except Exception:
    pass

PORT = int(os.environ.get('TAKI_STT_PORT', '47822'))
MODEL_SIZE = os.environ.get('TAKI_STT_MODEL', 'small')

print(f'[stt] loading whisper "{MODEL_SIZE}" …', flush=True)
_model = WhisperModel(MODEL_SIZE, device='cpu', compute_type='int8')
_lock = threading.Lock()
print(f'[stt] ready on 127.0.0.1:{PORT}', flush=True)


def _wav_to_float(data: bytes) -> np.ndarray:
    """Decode a mono/stereo PCM16 WAV to a float32 mono @16k array for Whisper."""
    with wave.open(io.BytesIO(data), 'rb') as w:
        ch, sw, sr = w.getnchannels(), w.getsampwidth(), w.getframerate()
        pcm = w.readframes(w.getnframes())
    if sw != 2:
        raise ValueError('expected 16-bit PCM WAV')
    a = np.frombuffer(pcm, dtype='<i2').astype(np.float32) / 32768.0
    if ch > 1:
        a = a.reshape(-1, ch).mean(axis=1)
    if sr != 16000 and len(a):
        # cheap linear resample to 16k
        n = int(round(len(a) * 16000 / sr))
        a = np.interp(np.linspace(0, len(a), n, endpoint=False),
                      np.arange(len(a)), a).astype(np.float32)
    return a


def transcribe(data: bytes, lang: str | None) -> str:
    audio = _wav_to_float(data)
    if audio.size == 0:
        return ''
    with _lock:
        segments, _ = _model.transcribe(
            audio, language=lang or None, beam_size=1,
            vad_filter=True, condition_on_previous_text=False)
        return ''.join(s.text for s in segments).strip()


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _json(self, code, obj):
        body = json.dumps(obj, ensure_ascii=False).encode('utf-8')
        self.send_response(code)
        self.send_header('Content-Type', 'application/json; charset=utf-8')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == '/health':
            self._json(200, {'ok': True})
        else:
            self._json(404, {'error': 'not found'})

    def do_POST(self):
        if self.path != '/transcribe':
            self._json(404, {'error': 'not found'})
            return
        try:
            n = int(self.headers.get('Content-Length', '0'))
            data = self.rfile.read(n)
            lang = self.headers.get('X-Lang') or None
            text = transcribe(data, lang)
            print(f'[stt] [{lang}] -> {text!r}', flush=True)
            self._json(200, {'text': text})
        except Exception as e:  # noqa: BLE001
            self._json(500, {'error': str(e)})


if __name__ == '__main__':
    # Exit ~2 min after the desktop app closes so the loaded model's RAM is
    # released instead of leaking a hidden python process (see engine_watchdog).
    sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    try:
        from engine_watchdog import start_parent_watchdog
        start_parent_watchdog('stt')
    except Exception as _e:  # noqa: BLE001 - never block startup on the watchdog
        print(f'[stt] watchdog unavailable: {_e}', flush=True)

    ThreadingHTTPServer(('127.0.0.1', PORT), H).serve_forever()

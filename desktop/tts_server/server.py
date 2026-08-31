#!/usr/bin/env python3
"""Taki TTS engine — local offline text-to-speech server (localhost only).

Covers all 33 app languages via Meta MMS-TTS (VITS), which — unlike Piper —
includes Thai, Khmer, Korean, Japanese, etc. Space-less scripts (Thai especially)
are WORD-SEGMENTED first: MMS mispronounces / voices silent letters when it can't
find word boundaries, and segmentation fixes that (verified by ear).

  POST /speak   {"text": ..., "lang": "th"}   -> audio/wav bytes
  GET  /health                                 -> {"ok": true}

Env: TAKI_TTS_PORT (default 47821).

FUTURE: route the 26 Piper-covered languages through Piper for higher quality;
MMS stays for Thai/Khmer/Korean/Japanese/Tagalog/Hebrew/Malay.
"""
import io
import json
import os
import sys
import threading
import wave

import numpy as np
import torch
from transformers import VitsModel, AutoTokenizer
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

try:
    sys.stdout.reconfigure(encoding='utf-8', errors='replace')
    sys.stderr.reconfigure(encoding='utf-8', errors='replace')
except Exception:
    pass

PORT = int(os.environ.get('TAKI_TTS_PORT', '47821'))

# App language code (mtCode) -> MMS-TTS model id.
MMS = {
    'ar': 'ara', 'bn': 'ben', 'cs': 'ces', 'da': 'dan', 'de': 'deu',
    'el': 'ell', 'en': 'eng', 'es': 'spa', 'fa': 'fas', 'fi': 'fin',
    'fr': 'fra', 'he': 'heb', 'hi': 'hin', 'id': 'ind', 'it': 'ita',
    'ja': 'jpn', 'km': 'khm', 'ko': 'kor', 'ms': 'zlm', 'nl': 'nld',
    'no': 'nob', 'pl': 'pol', 'pt': 'por', 'ru': 'rus', 'sv': 'swe',
    'sw': 'swh', 'th': 'tha', 'tl': 'tgl', 'tr': 'tur', 'uk': 'ukr',
    'ur': 'urd', 'vi': 'vie', 'zh': 'cmn',
    # Added with the 2026-07 language expansion. Verified to exist as
    # facebook/mms-tts-<iso> before wiring them up.
    'ro': 'ron', 'pa': 'pan', 'ta': 'tam',
}

# Languages we ship that have NO offline voice at all, so the failure can be
# reported honestly instead of as a generic 500 (the app then tells the user to
# go online rather than playing silence). Meta's MMS has no Cantonese model —
# substituting Mandarin would read the same characters with the wrong
# pronunciation, which is worse than saying so.
NO_OFFLINE_VOICE = {'yue'}

# Space-less scripts that need word segmentation before synthesis.
SEG = {'th', 'km', 'ja', 'zh'}

_models = {}           # lang -> (model, tokenizer)
_load_lock = threading.Lock()
_infer_lock = threading.Lock()
_thai_seg = None


def _segment(text, lang):
    global _thai_seg
    if lang in ('th', 'km'):
        try:
            from pythainlp.tokenize import word_tokenize
            return ' '.join(word_tokenize(text, engine='newmm'))
        except Exception:
            return text
    # ja/zh: MMS handles character input reasonably; leave as-is for now.
    return text


class NoOfflineVoice(Exception):
    """This language has no on-device voice and never will (see MMS/NO_OFFLINE_VOICE)."""

    def __init__(self, lang):
        super().__init__(f'no offline voice for {lang}')
        self.lang = lang


def _get(lang):
    with _load_lock:
        if lang in _models:
            return _models[lang]
        mms = MMS.get(lang)
        if not mms:
            # 501 (vs a generic 500) tells the app "this language will NEVER
            # speak offline" so it can prompt for the cloud voice instead of
            # retrying and playing silence.
            raise NoOfflineVoice(lang)
        name = f'facebook/mms-tts-{mms}'
        print(f'[tts] loading {name} …', flush=True)
        model = VitsModel.from_pretrained(name)
        tok = AutoTokenizer.from_pretrained(name)
        _models[lang] = (model, tok)
        return _models[lang]


def synth_wav(text, lang):
    model, tok = _get(lang)
    if lang in SEG:
        text = _segment(text, lang)
    inputs = tok(text, return_tensors='pt')
    with _infer_lock:
        with torch.no_grad():
            wav = model(**inputs).waveform.squeeze().cpu().numpy()
    pcm = (np.clip(wav, -1, 1) * 32767).astype('<i2')
    buf = io.BytesIO()
    with wave.open(buf, 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(model.config.sampling_rate)
        w.writeframes(pcm.tobytes())
    return buf.getvalue()


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_GET(self):
        if self.path == '/health':
            body = b'{"ok": true}'
            self.send_response(200)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        else:
            self.send_error(404)

    def do_POST(self):
        if self.path != '/speak':
            self.send_error(404)
            return
        try:
            n = int(self.headers.get('Content-Length', '0'))
            req = json.loads(self.rfile.read(n))
            text = (req.get('text') or '').strip()
            lang = (req.get('lang') or '').strip()
            if not text or not lang:
                self.send_error(400, 'text and lang required')
                return
            wav = synth_wav(text, lang)
            print(f'[tts] {lang}: {text[:40]!r} -> {len(wav)} bytes', flush=True)
            self.send_response(200)
            self.send_header('Content-Type', 'audio/wav')
            self.send_header('Content-Length', str(len(wav)))
            self.end_headers()
            self.wfile.write(wav)
        except NoOfflineVoice as e:
            # Permanent, not transient — the app surfaces "needs the cloud voice"
            # rather than retrying or silently playing nothing.
            print(f'[tts] {e}', flush=True)
            self.send_error(501, str(e))
        except Exception as e:  # noqa: BLE001
            self.send_error(500, str(e))


if __name__ == '__main__':
    # Exit ~2 min after the desktop app closes so the loaded model's RAM is
    # released instead of leaking a hidden python process (see engine_watchdog).
    sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    try:
        from engine_watchdog import start_parent_watchdog
        start_parent_watchdog('tts')
    except Exception as _e:  # noqa: BLE001 - never block startup on the watchdog
        print(f'[tts] watchdog unavailable: {_e}', flush=True)

    print(f'[tts] ready on 127.0.0.1:{PORT}', flush=True)
    ThreadingHTTPServer(('127.0.0.1', PORT), H).serve_forever()

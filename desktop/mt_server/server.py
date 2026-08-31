#!/usr/bin/env python3
"""Taki MT engine — local offline translation server (MADLAD-400 via CTranslate2).

The desktop app's OfflineTranslator talks to this on localhost; nothing ever
leaves the machine. Runtime deps: ctranslate2 + sentencepiece only (no torch,
no transformers — the tokenizer is used directly).

  POST /translate   {"q": text, "target": "th"}      -> {"text": ...}
  GET  /health                                        -> {"ok": true}

Env: TAKI_MT_MODEL (model dir), TAKI_MT_PORT (default 47820).
"""
import json
import os
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

# Windows stdout defaults to cp1252, which can't encode Thai/CJK/etc — any log
# line with translated output would raise and 500 the request. Force UTF-8.
try:
    sys.stdout.reconfigure(encoding='utf-8', errors='replace')
    sys.stderr.reconfigure(encoding='utf-8', errors='replace')
except Exception:  # noqa: BLE001
    pass

import ctranslate2
import sentencepiece as spm

MODEL = os.environ.get(
    'TAKI_MT_MODEL',
    os.path.join(os.path.dirname(os.path.abspath(__file__)),
                 '..', 'spike', 'models', 'madlad400-3b-int8'))
PORT = int(os.environ.get('TAKI_MT_PORT', '47820'))

print(f'[mt] loading model from {MODEL} …', flush=True)
t0 = time.time()
sp = spm.SentencePieceProcessor(model_file=os.path.join(MODEL, 'spiece.model'))
translator = ctranslate2.Translator(MODEL, device='cpu', compute_type='int8',
                                    inter_threads=1, intra_threads=os.cpu_count() or 4)
print(f'[mt] ready in {time.time()-t0:.1f}s on port {PORT}', flush=True)

lock = threading.Lock()


def translate(text: str, target: str) -> str:
    # MADLAD: the target language rides as a <2xx> tag prefixed to the source.
    # '</s>' MUST terminate the input (the HF tokenizer adds it implicitly);
    # without it the model can't see the sentence end and outputs it twice.
    toks = sp.encode(f'<2{target}> {text}', out_type=str) + ['</s>']
    with lock:  # CT2 translator is used one request at a time
        res = translator.translate_batch([toks], beam_size=4,
                                         max_decoding_length=256)
    ids = [sp.piece_to_id(p) for p in res[0].hypotheses[0]]
    return sp.decode(ids)


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):  # quiet
        pass

    def _send(self, code, obj):
        body = json.dumps(obj, ensure_ascii=False).encode('utf-8')
        self.send_response(code)
        self.send_header('Content-Type', 'application/json; charset=utf-8')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == '/health':
            self._send(200, {'ok': True})
        else:
            self._send(404, {'error': 'not found'})

    def do_POST(self):
        if self.path != '/translate':
            self._send(404, {'error': 'not found'})
            return
        try:
            n = int(self.headers.get('Content-Length', '0'))
            req = json.loads(self.rfile.read(n))
            text = (req.get('q') or '').strip()
            target = (req.get('target') or '').strip()
            if not text or not target:
                self._send(400, {'error': 'q and target required'})
                return
            out = translate(text, target)
            print(f'[mt] {text!r} -> [{target}] {out!r}', flush=True)
            self._send(200, {'text': out})
        except Exception as e:  # noqa: BLE001
            self._send(500, {'error': str(e)})


if __name__ == '__main__':
    # Exit ~2 min after the desktop app closes so the loaded model's RAM is
    # released instead of leaking a hidden python process (see engine_watchdog).
    sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    try:
        from engine_watchdog import start_parent_watchdog
        start_parent_watchdog('mt')
    except Exception as _e:  # noqa: BLE001 - never block startup on the watchdog
        print(f'[mt] watchdog unavailable: {_e}', flush=True)

    # localhost only — this is a private local engine, never exposed to the LAN
    ThreadingHTTPServer(('127.0.0.1', PORT), H).serve_forever()

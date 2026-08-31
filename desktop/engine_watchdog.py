# -*- coding: utf-8 -*-
"""Make a bundled engine server exit once Taki·Taki itself is gone.

WHY: the three engines (MT :47820, TTS :47821, STT :47822) are launched detached
via `start "" /b pythonw ...` so they survive the launcher, and each one calls
`serve_forever()` with no shutdown path. Quitting the app therefore left up to
three hidden python processes holding MADLAD-400-3B int8 (~2.8 GB) plus
Whisper-small resident forever — invisible in the UI, killable only from Task
Manager. Users would just see their RAM gone.

They cannot watch a parent PID (they are deliberately orphaned), so instead they
watch for the APP process by name and exit after it has been absent for a grace
period. The grace period matters: the launcher starts the engines *before* the
app window appears, and a user may restart the app quickly.

Only active when TAKI_ENGINE_WATCHDOG=1, which the launchers set. A developer
running `python server.py` by hand is never killed.
"""
import os
import subprocess
import sys
import threading
import time

APP_IMAGE = 'translation_app.exe'
POLL_SECONDS = 20
# Absences before quitting. 6 x 20s = ~2 min, which comfortably covers both the
# launcher's head start and a quick app restart.
MISSES_BEFORE_EXIT = 6
# Never quit during the first minutes, so a slow first launch can't kill us.
STARTUP_GRACE_SECONDS = 90


def _app_running():
    """True if the desktop app is running. None if we cannot tell."""
    try:
        out = subprocess.run(
            ['tasklist', '/FI', f'IMAGENAME eq {APP_IMAGE}', '/NH'],
            capture_output=True, text=True, timeout=15,
            creationflags=getattr(subprocess, 'CREATE_NO_WINDOW', 0),
        ).stdout
    except Exception:
        return None  # can't tell → never treat as "gone"
    return APP_IMAGE.lower() in out.lower()


def _watch(label):
    time.sleep(STARTUP_GRACE_SECONDS)
    misses = 0
    while True:
        alive = _app_running()
        if alive is None:
            misses = 0          # unknown is not absent
        elif alive:
            misses = 0
        else:
            misses += 1
            if misses >= MISSES_BEFORE_EXIT:
                print(f'[{label}] app gone for '
                      f'{MISSES_BEFORE_EXIT * POLL_SECONDS}s — exiting so the '
                      f'model memory is released', flush=True)
                os._exit(0)     # hard exit: serve_forever() has no unwind path
        time.sleep(POLL_SECONDS)


def start_parent_watchdog(label='engine'):
    """Begin watching, if the launcher asked for it. Safe to call unconditionally."""
    if os.environ.get('TAKI_ENGINE_WATCHDOG') != '1':
        return False
    if not sys.platform.startswith('win'):
        return False
    threading.Thread(target=_watch, args=(label,), daemon=True).start()
    print(f'[{label}] watchdog armed (exits ~2 min after the app closes)',
          flush=True)
    return True

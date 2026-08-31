@echo off
REM Taki-Taki Desktop launcher — starts the offline engines, then the app.
REM (Dev launcher: uses the spike venv's Python. A shipped build embeds Python.)
REM
REM Paths are quoted via `start "" /b` rather than PowerShell -ArgumentList,
REM which does not quote and breaks on any directory containing a space (see the
REM long note in dist_engines\launch.bat). Engine output goes to %LOG% so a
REM failed start isn't invisible — pythonw has no console.
setlocal
set "ROOT=%~dp0"
set "PY=%ROOT%spike\venv\Scripts\pythonw.exe"
set "APP=%ROOT%..\app\build\windows\x64\runner\Release\translation_app.exe"
set "LOG=%LOCALAPPDATA%\TakiTaki\engines-dev.log"
REM Let each engine exit ~2 min after the app closes, so quitting Taki
REM doesn't leave ~3 GB of hidden python holding MADLAD + Whisper.
set "TAKI_ENGINE_WATCHDOG=1"

if not exist "%LOCALAPPDATA%\TakiTaki" mkdir "%LOCALAPPDATA%\TakiTaki" 2>nul

if not exist "%PY%" (
  echo [%date% %time%] MISSING PYTHON: "%PY%" >> "%LOG%"
  goto :launch
)

call :start_engine 47820 "%ROOT%mt_server\server.py"  "translation (MADLAD)"
call :start_engine 47821 "%ROOT%tts_server\server.py" "voice (MMS-TTS)"
REM Whisper STT (:47822) — the desktop hold-to-talk recognizer defaults to this
REM port, so leaving it unstarted made every dev turn fail "transcribe failed".
call :start_engine 47822 "%ROOT%stt_server\server.py" "speech (Whisper)"

:launch
start "" "%APP%"
endlocal
exit /b 0

REM ---------------------------------------------------------------- subroutine
REM %1 = port, %2 = quoted script path, %3 = human name
:start_engine
powershell -NoProfile -Command "if (Test-NetConnection 127.0.0.1 -Port %~1 -InformationLevel Quiet -WarningAction SilentlyContinue) { exit 0 } else { exit 1 }"
if not errorlevel 1 (
  echo [%date% %time%] port %~1 already in use - skipping %~3 >> "%LOG%"
  exit /b 0
)
if not exist "%~2" (
  echo [%date% %time%] MISSING SCRIPT for %~3: "%~2" >> "%LOG%"
  exit /b 0
)
echo [%date% %time%] starting %~3 on port %~1 >> "%LOG%"
start "" /b "%PY%" "%~2" >> "%LOG%" 2>&1
exit /b 0

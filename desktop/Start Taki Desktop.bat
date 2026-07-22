@echo off
REM Taki-Taki Desktop launcher — starts the offline engines, then the app.
REM (Dev launcher: uses the spike venv's Python. A shipped build embeds Python.)
setlocal
set ROOT=%~dp0
set PY=%ROOT%spike\venv\Scripts\pythonw.exe
set APP=%ROOT%..\app\build\windows\x64\runner\Release\translation_app.exe

REM Start the local translation engine (MADLAD) if not already listening.
powershell -NoProfile -Command "if (-not (Test-NetConnection 127.0.0.1 -Port 47820 -InformationLevel Quiet -WarningAction SilentlyContinue)) { Start-Process -WindowStyle Hidden -FilePath '%PY%' -ArgumentList '%ROOT%mt_server\server.py' }"

REM Start the local voice engine (MMS-TTS) if not already listening.
powershell -NoProfile -Command "if (-not (Test-NetConnection 127.0.0.1 -Port 47821 -InformationLevel Quiet -WarningAction SilentlyContinue)) { Start-Process -WindowStyle Hidden -FilePath '%PY%' -ArgumentList '%ROOT%tts_server\server.py' }"

REM Launch the desktop app.
start "" "%APP%"
endlocal

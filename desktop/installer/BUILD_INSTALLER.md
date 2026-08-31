# Building the Taki·Taki Desktop Pro installer

Produces `output\TakiTakiPro-Setup-1.0.0.exe` — a single double-click installer
for customers. One-time purchase; the offline license (`TAKI3-…`) is entered
in-app on first run (Settings → License), and premium engines use the customer's
own Deepgram + Google keys (Settings → Guided setup).

## Prerequisites (one-time on the build machine)
- **Inno Setup 6** (free): https://jrsoftware.org/isinfo.php
- **Python 3.12** + the engine venv (already at `desktop/spike/venv`)
- **PyInstaller** (`pip install pyinstaller`) — only if freezing the engines
- A **code-signing certificate** (see "Signing" below) — optional but strongly
  recommended so Windows SmartScreen doesn't warn buyers.

## Pipeline

### 1. Build the Flutter app (release)
```
cd app
flutter build windows --release
```
Then copy the plugin bundle workaround (whisper_ggml_plus installs to Program
Files → lands in plugin_install/):
```
cp -r build/windows/x64/plugin_install/* build/windows/x64/runner/Release/
```
Output: `app/build/windows/x64/runner/Release/` (exe + DLLs + `data/`).

### 2. Stage the offline engines → `desktop/dist_engines/`
The three local servers (MADLAD MT :47820, MMS-TTS :47821, faster-whisper STT
:47822) plus `Start Taki Desktop.bat`. Two options:

**A. Frozen (recommended for shipping — no Python needed on the customer PC):**
Freeze each server with PyInstaller, then place the frozen exes + their models
under `desktop/dist_engines/`. Models (MADLAD int8 ~2.8GB, MMS voices, Whisper
small) dominate the size (~4-5GB) — this is expected for a fully-offline pro
tool. Update `Start Taki Desktop.bat` to launch the frozen exes.

**B. Portable Python (simpler, larger):** copy the whole `spike/venv` + server
scripts into `dist_engines/` and have the launcher call `venv\Scripts\pythonw`.

> `taki_pro.iss` bundles `desktop/dist_engines/` as `{app}\engines` only if the
> folder exists — so you can compile an app-only installer first, then add engines.

### 3. Compile the installer
```
"C:\Program Files (x86)\Inno Setup 6\ISCC.exe" desktop\installer\taki_pro.iss
```
Output: `desktop\installer\output\TakiTakiPro-Setup-1.0.0.exe`.

### 4. Sign (see below), then test on a clean Windows VM.

## Signing (removes the SmartScreen "unknown publisher" warning)
1. Buy an **OV or EV code-signing certificate** (~$100-400/yr; DigiCert, Sectigo,
   SSL.com). EV gives instant SmartScreen reputation; OV builds it over time.
2. Sign the app exe AND the installer with `signtool` (Windows SDK):
   ```
   signtool sign /fd SHA256 /tr http://timestamp.digicert.com /td SHA256 ^
     /a "path\to\TakiTakiPro-Setup-1.0.0.exe"
   ```
3. To let Inno sign automatically, register a SignTool in Inno Setup
   (Tools → Configure Sign Tools…) named `signtool` with the command line above
   using `$f`, then uncomment `SignTool=signtool $f` in `taki_pro.iss`.

## License keys for customers
Mint per sale with the same secret the app verifies against:
```
python desktop/tools/mint_license.py --company "Bangkok Airways" --seats 0
```
Email the resulting `TAKI3-…` key to the buyer. `--seats 0` = site/company-wide.

## Version bumps
Update `#define AppVersion` in `taki_pro.iss` (and the app's pubspec version) each
release; keep `AppId` unchanged so upgrades replace in place.

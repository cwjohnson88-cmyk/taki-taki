/// One shared keep-alive HTTP client for every cloud call (translate, TTS,
/// STT upload, Gemini). The one-shot `http.post(...)` helpers open a brand-new
/// connection — a full TCP + TLS handshake, hundreds of ms on mobile — on
/// EVERY call, and a single Quick Chat turn makes several. Reusing one client
/// keeps connections warm so repeat calls skip the handshake entirely.
library;

import 'package:http/http.dart' as http;

final http.Client sharedHttp = http.Client();

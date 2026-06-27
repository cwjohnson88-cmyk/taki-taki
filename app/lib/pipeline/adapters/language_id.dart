/// On-device language identification (ML Kit) — free, offline. Used to tell apart
/// languages that share an alphabet (e.g. Spanish vs English) so the camera only
/// translates the language you actually selected. All ML Kit types stay here.
library;

import 'package:google_mlkit_language_id/google_mlkit_language_id.dart';

class LanguageId {
  final LanguageIdentifier _id =
      LanguageIdentifier(confidenceThreshold: 0.5);

  /// BCP-47 language code for [text] (e.g. 'es', 'en'), or null if undetermined.
  Future<String?> of(String text) async {
    if (text.trim().isEmpty) return null;
    try {
      final String code = await _id.identifyLanguage(text);
      return code == 'und' ? null : code;
    } catch (_) {
      return null;
    }
  }

  Future<void> close() => _id.close();
}

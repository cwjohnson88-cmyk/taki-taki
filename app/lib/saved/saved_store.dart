/// SavedStore — local persistence for the Saved feature: study PHRASES (saved
/// from Learn) and CONVERSATION transcripts (saved from Phone Link / Listen).
/// Simple JSON in shared_preferences; nothing leaves the device.
library;

import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

class SavedStore {
  SavedStore._(this._prefs);
  final SharedPreferences _prefs;

  static const String _kPhrases = 'saved_phrases';
  static const String _kConvos = 'saved_convos';
  static const String _kPhotos = 'saved_photos';

  static Future<SavedStore> load() async =>
      SavedStore._(await SharedPreferences.getInstance());

  List<Map<String, dynamic>> get phrases => _read(_kPhrases);
  List<Map<String, dynamic>> get conversations => _read(_kConvos);
  List<Map<String, dynamic>> get photos => _read(_kPhotos);

  List<Map<String, dynamic>> _read(String key) {
    final String? s = _prefs.getString(key);
    if (s == null || s.isEmpty) return [];
    try {
      return (jsonDecode(s) as List)
          .map((e) => (e as Map).cast<String, dynamic>())
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _write(String key, List<Map<String, dynamic>> list) =>
      _prefs.setString(key, jsonEncode(list));

  /// Save a study phrase: {prompt, translation, pronunciation, tip, src, tgt, at}.
  Future<void> addPhrase(Map<String, dynamic> p) async {
    final List<Map<String, dynamic>> list = phrases;
    // Skip an exact duplicate of the most recent.
    if (list.isNotEmpty &&
        list.first['translation'] == p['translation'] &&
        list.first['prompt'] == p['prompt']) {
      return;
    }
    list.insert(0, p);
    await _write(_kPhrases, list);
  }

  Future<void> removePhrase(int index) async {
    final List<Map<String, dynamic>> list = phrases;
    if (index < 0 || index >= list.length) return;
    list.removeAt(index);
    await _write(_kPhrases, list);
  }

  /// Save a conversation: {title, at, lines: [{mine, primary, secondary}]}.
  Future<void> addConversation(Map<String, dynamic> c) async {
    final List<Map<String, dynamic>> list = conversations;
    list.insert(0, c);
    await _write(_kConvos, list);
  }

  /// Merge [updates] into an existing conversation (e.g. edit name/notes/title).
  Future<void> updateConversation(
      int index, Map<String, dynamic> updates) async {
    final List<Map<String, dynamic>> list = conversations;
    if (index < 0 || index >= list.length) return;
    list[index] = <String, dynamic>{...list[index], ...updates};
    await _write(_kConvos, list);
  }

  Future<void> removeConversation(int index) async {
    final List<Map<String, dynamic>> list = conversations;
    if (index < 0 || index >= list.length) return;
    list.removeAt(index);
    await _write(_kConvos, list);
  }

  /// Put a removed conversation back where it was — powers the Undo on delete.
  /// A transcript is pure data, so this is a complete restore (unlike a photo,
  /// whose image file is deleted on removal and cannot be undone).
  Future<void> restoreConversation(int index, Map<String, dynamic> c) async {
    final List<Map<String, dynamic>> list = conversations;
    list.insert(index.clamp(0, list.length), c);
    await _write(_kConvos, list);
  }

  /// Save a captured photo + its translation:
  /// {path, recognized, translation, src, tgt, at}.
  Future<void> addPhoto(Map<String, dynamic> p) async {
    final List<Map<String, dynamic>> list = photos;
    list.insert(0, p);
    await _write(_kPhotos, list);
  }

  Future<void> removePhoto(int index) async {
    final List<Map<String, dynamic>> list = photos;
    if (index < 0 || index >= list.length) return;
    // Best-effort delete the image file too.
    try {
      final String? path = list[index]['path'] as String?;
      if (path != null) {
        final File f = File(path);
        if (f.existsSync()) f.deleteSync();
      }
    } catch (_) {}
    list.removeAt(index);
    await _write(_kPhotos, list);
  }
}

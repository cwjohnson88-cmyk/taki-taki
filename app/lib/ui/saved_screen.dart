/// Saved — your study PHRASES (bookmarked from Learn) and CONVERSATION
/// transcripts (saved from Phone Link / Listen). On-device only.
library;

import 'dart:io';

import 'package:flutter/material.dart';

import '../app_prefs.dart';
import '../brand.dart';
import '../languages.dart';
import '../pipeline/adapters/google_cloud_tts.dart';
import '../pipeline/adapters/hybrid_synthesizer.dart';
import '../pipeline/adapters/offline_synthesizer.dart';
import '../pipeline/synthesizer.dart';
import '../saved/conversation_saver.dart';
import '../saved/saved_store.dart';
import 'practice_screen.dart';

class SavedScreen extends StatefulWidget {
  const SavedScreen({super.key, required this.prefs});
  final AppPrefs prefs;

  @override
  State<SavedScreen> createState() => _SavedScreenState();
}

class _SavedScreenState extends State<SavedScreen> {
  late final Synthesizer _tts = HybridSynthesizer(
    GoogleCloudTts(() => widget.prefs.googleApiKey,
        gain: () => widget.prefs.volumeBoost),
    OfflineSynthesizer(),
    () => widget.prefs.googleApiKey.isNotEmpty,
  );

  SavedStore? _store;
  int _tab = 0; // 0 = phrases, 1 = conversations
  String _query = '';
  final TextEditingController _searchCtl = TextEditingController();

  @override
  void initState() {
    super.initState();
    SavedStore.load().then((s) {
      if (mounted) setState(() => _store = s);
    });
  }

  @override
  void dispose() {
    _tts.stop();
    _searchCtl.dispose();
    super.dispose();
  }

  void _play(String text, String lang) {
    if (text.isEmpty) return;
    _tts.stop();
    _tts
        .speak(text, lang, voiceGender: widget.prefs.ownerGender)
        .listen((_) {}, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    final SavedStore? store = _store;
    final List<Map<String, dynamic>> phrases = store?.phrases ?? [];
    final List<Map<String, dynamic>> convos = store?.conversations ?? [];
    final List<Map<String, dynamic>> pics = store?.photos ?? [];
    return KFrame(
      title: 'Saved',
      onBack: () => Navigator.of(context).pop(),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 12, 10, 6),
            child: Row(
              children: [
                _segment('Phrases', 0, phrases.length),
                const SizedBox(width: 8),
                _segment('Chats', 1, convos.length),
                const SizedBox(width: 8),
                _segment('Photos', 2, pics.length),
              ],
            ),
          ),
          Expanded(
            child: store == null
                ? const Center(child: CircularProgressIndicator(color: K.gold))
                : _tab == 0
                    ? _phrasesList(phrases)
                    : _tab == 1
                        ? _convosList(convos)
                        : _photosList(pics),
          ),
        ],
      ),
    );
  }

  Widget _segment(String label, int index, int count) {
    final bool active = _tab == index;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _tab = index),
        borderRadius: BorderRadius.circular(K.rPill),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? K.blue : K.cream,
            borderRadius: BorderRadius.circular(K.rPill),
            border: Border.all(color: K.gold, width: K.pillBorder),
          ),
          child: Text('$label${count > 0 ? ' ($count)' : ''}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: active ? K.cream : K.navy,
                  fontSize: 15,
                  fontWeight: FontWeight.w600)),
        ),
      ),
    );
  }

  Widget _empty(IconData icon, String text) => Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: K.navyMuted, size: 54),
              const SizedBox(height: 14),
              Text(text,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      color: K.navyMuted, fontSize: 16, height: 1.5)),
            ],
          ),
        ),
      );

  Widget _phrasesList(List<Map<String, dynamic>> phrases) {
    if (phrases.isEmpty) {
      return _empty(Icons.lightbulb_outline,
          'No saved phrases yet.\nOn the Learn page, tap the bookmark to save a phrase to study.');
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: KActionButton(
            icon: Icons.school,
            label: 'Practice these phrases',
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => PracticeScreen(prefs: widget.prefs))),
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 16),
            itemCount: phrases.length,
            itemBuilder: (context, i) => _phraseCard(phrases[i], i),
          ),
        ),
      ],
    );
  }

  Widget _phraseCard(Map<String, dynamic> p, int index) {
    final String translation = (p['translation'] ?? '') as String;
    final String pron = (p['pronunciation'] ?? '') as String;
    final String prompt = (p['prompt'] ?? '') as String;
    final String tgt = (p['tgt'] ?? 'en') as String;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(15, 13, 8, 13),
      decoration: BoxDecoration(
        color: K.cream,
        borderRadius: BorderRadius.circular(K.rTile),
        border: Border.all(color: K.gold, width: K.pillBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (prompt.isNotEmpty)
                  Text(prompt,
                      style: const TextStyle(
                          color: K.creamMuted, fontSize: 14)),
                if (prompt.isNotEmpty) const SizedBox(height: 3),
                Text(translation,
                    style: const TextStyle(
                        color: K.navy,
                        fontSize: 21,
                        fontWeight: FontWeight.w600)),
                if (pron.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEADFBF),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(pron,
                        style: const TextStyle(
                            color: K.blue,
                            fontSize: 15,
                            fontWeight: FontWeight.w600)),
                  ),
                ],
              ],
            ),
          ),
          Column(
            children: [
              IconButton(
                icon: const Icon(Icons.volume_up, color: K.blue, size: 28),
                onPressed: () => _play(translation, tgt),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline,
                    color: K.creamMuted, size: 24),
                onPressed: () async {
                  await _store?.removePhrase(index);
                  if (mounted) setState(() {});
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _convosList(List<Map<String, dynamic>> convos) {
    if (convos.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              kBubblesIcon(size: 64, color: K.navyMuted),
              const SizedBox(height: 16),
              const Text(
                  'No saved conversations yet.\nIn Phone Link or Listen, tap "Save transcript" to keep one.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: K.navyMuted, fontSize: 16, height: 1.5)),
            ],
          ),
        ),
      );
    }
    // Filter by the search query, keeping each item's REAL store index so
    // edit/delete target the right record.
    final String q = _query.trim().toLowerCase();
    final List<MapEntry<int, Map<String, dynamic>>> shown =
        <MapEntry<int, Map<String, dynamic>>>[];
    for (int i = 0; i < convos.length; i++) {
      if (q.isEmpty || _convoMatches(convos[i], q)) {
        shown.add(MapEntry<int, Map<String, dynamic>>(i, convos[i]));
      }
    }
    return Column(
      children: [
        _searchField('Search name, notes, or words…'),
        Expanded(
          child: shown.isEmpty
              ? Center(
                  child: Text('No matches for "${_query.trim()}"',
                      style: const TextStyle(color: K.navyMuted, fontSize: 15)))
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                  itemCount: shown.length,
                  itemBuilder: (context, i) =>
                      _convoCard(shown[i].value, shown[i].key),
                ),
        ),
      ],
    );
  }

  bool _convoMatches(Map<String, dynamic> c, String q) {
    for (final String k in const ['title', 'name', 'notes']) {
      if (((c[k] ?? '') as String).toLowerCase().contains(q)) return true;
    }
    for (final dynamic l in (c['lines'] ?? const <dynamic>[]) as List<dynamic>) {
      final Map m = l as Map;
      if (((m['primary'] ?? '') as String).toLowerCase().contains(q)) {
        return true;
      }
      if (((m['secondary'] ?? '') as String).toLowerCase().contains(q)) {
        return true;
      }
    }
    return false;
  }

  Widget _searchField(String hint) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
      child: TextField(
        controller: _searchCtl,
        onChanged: (String v) => setState(() => _query = v),
        style: const TextStyle(color: K.navy),
        decoration: InputDecoration(
          isDense: true,
          hintText: hint,
          hintStyle: const TextStyle(color: K.creamMuted),
          prefixIcon: const Icon(Icons.search, color: K.gold),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.clear, color: K.navyMuted),
                  onPressed: () {
                    _searchCtl.clear();
                    setState(() => _query = '');
                  },
                ),
          filled: true,
          fillColor: K.cream,
          enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(K.rPill),
              borderSide: const BorderSide(color: K.gold)),
          focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(K.rPill),
              borderSide: const BorderSide(color: K.blue, width: 2)),
        ),
      ),
    );
  }

  Widget _convoCard(Map<String, dynamic> c, int index) {
    final String title = (c['title'] ?? 'Conversation') as String;
    final List<dynamic> lines = (c['lines'] ?? <dynamic>[]) as List<dynamic>;
    final int at = (c['at'] ?? 0) as int;
    final String sub = at > 0
        ? '${formatSavedDate(at)} · ${lines.length} lines'
        : '${lines.length} lines';
    return InkWell(
      onTap: () async {
        await Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => _ConversationView(
                store: _store!, index: index, convo: c)));
        if (mounted) setState(() {}); // reflect any edits made in the view
      },
      borderRadius: BorderRadius.circular(K.rTile),
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(15, 14, 8, 14),
        decoration: BoxDecoration(
          color: K.cream,
          borderRadius: BorderRadius.circular(K.rTile),
          border: Border.all(color: K.gold, width: K.pillBorder),
        ),
        child: Row(
          children: [
            kBubblesIcon(size: 34),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(
                          color: K.navy,
                          fontSize: 17,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(color: K.creamMuted, fontSize: 14)),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.delete_outline,
                  color: K.creamMuted, size: 24),
              onPressed: () async {
                await _store?.removeConversation(index);
                if (mounted) setState(() {});
              },
            ),
            const Icon(Icons.chevron_right, color: K.gold, size: 24),
          ],
        ),
      ),
    );
  }

  Widget _photosList(List<Map<String, dynamic>> pics) {
    if (pics.isEmpty) {
      return _empty(Icons.photo_camera_back_outlined,
          'No saved photos yet.\nIn Camera, take a picture — it\'s saved here with its translation.');
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
      itemCount: pics.length,
      itemBuilder: (context, i) => _photoCard(pics[i], i),
    );
  }

  Widget _photoCard(Map<String, dynamic> p, int index) {
    final String path = (p['path'] ?? '') as String;
    final String translation = (p['translation'] ?? '') as String;
    final File f = File(path);
    return InkWell(
      onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => _PhotoView(data: p))),
      borderRadius: BorderRadius.circular(K.rTile),
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: K.cream,
          borderRadius: BorderRadius.circular(K.rTile),
          border: Border.all(color: K.gold, width: K.pillBorder),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: f.existsSync()
                  ? Image.file(f, width: 70, height: 70, fit: BoxFit.cover)
                  : Container(
                      width: 70,
                      height: 70,
                      color: K.navyMuted,
                      child: const Icon(Icons.broken_image, color: K.cream)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                  translation.isEmpty ? '(no text found)' : translation,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: K.navy,
                      fontSize: 16,
                      fontWeight: FontWeight.w600)),
            ),
            IconButton(
              icon: const Icon(Icons.delete_outline,
                  color: K.creamMuted, size: 24),
              onPressed: () async {
                await _store?.removePhoto(index);
                if (mounted) setState(() {});
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Full view of a saved photo + its recognized text and translation.
class _PhotoView extends StatelessWidget {
  const _PhotoView({required this.data});
  final Map<String, dynamic> data;

  @override
  Widget build(BuildContext context) {
    final String path = (data['path'] ?? '') as String;
    final String recognized = (data['recognized'] ?? '') as String;
    final String translation = (data['translation'] ?? '') as String;
    final String src = (data['src'] ?? '') as String;
    final String tgt = (data['tgt'] ?? '') as String;
    final File f = File(path);
    return KFrame(
      title: 'Photo',
      onBack: () => Navigator.of(context).pop(),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          if (f.existsSync())
            ClipRRect(
              borderRadius: BorderRadius.circular(K.rBox),
              child: Image.file(f),
            ),
          const SizedBox(height: 14),
          if (recognized.isNotEmpty) ...[
            _panel(src.isEmpty ? 'Text' : languageName(src), recognized, false),
            const SizedBox(height: 10),
          ],
          _panel(tgt.isEmpty ? 'Translation' : languageName(tgt),
              translation.isEmpty ? '(no text found)' : translation, true),
        ],
      ),
    );
  }

  Widget _panel(String label, String text, bool mine) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: mine ? K.blue : K.cream,
        borderRadius: BorderRadius.circular(K.rBox),
        border: Border.all(color: K.gold, width: K.boxBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: TextStyle(
                  color: mine ? const Color(0xFFE3D4A6) : K.creamMuted,
                  fontSize: 14,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          SelectableText(text,
              style: TextStyle(
                  color: mine ? K.cream : K.navy,
                  fontSize: mine ? 20 : 17,
                  fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

/// Transcript of a saved conversation, with an editable date + name + notes
/// header.
class _ConversationView extends StatefulWidget {
  const _ConversationView(
      {required this.store, required this.index, required this.convo});
  final SavedStore store;
  final int index;
  final Map<String, dynamic> convo;

  @override
  State<_ConversationView> createState() => _ConversationViewState();
}

class _ConversationViewState extends State<_ConversationView> {
  late Map<String, dynamic> c = Map<String, dynamic>.of(widget.convo);

  Future<void> _edit() async {
    final String name = (c['name'] ?? '') as String;
    final String notes = (c['notes'] ?? '') as String;
    final (String, String)? res = await promptConversationDetails(
      context,
      name: name,
      notes: notes,
      dialogTitle: 'Edit conversation',
    );
    if (res == null) return;
    final String kind = (c['kind'] ?? 'Conversation') as String;
    final String langs =
        (c['langs'] ?? langsFromTitle((c['title'] ?? '') as String)) as String;
    final String title = buildConvTitle(kind, langs, res.$1);
    await widget.store.updateConversation(widget.index, <String, dynamic>{
      'name': res.$1,
      'notes': res.$2,
      'langs': langs,
      'title': title,
    });
    if (!mounted) return;
    setState(() {
      c['name'] = res.$1;
      c['notes'] = res.$2;
      c['langs'] = langs;
      c['title'] = title;
    });
  }

  @override
  Widget build(BuildContext context) {
    final String title = (c['title'] ?? 'Conversation') as String;
    final List<dynamic> lines = (c['lines'] ?? <dynamic>[]) as List<dynamic>;
    final int at = (c['at'] ?? 0) as int;
    final String notes = (c['notes'] ?? '') as String;
    final bool hasHeader = at > 0 || notes.isNotEmpty;
    return KFrame(
      title: title,
      onBack: () => Navigator.of(context).pop(),
      trailing: InkWell(
        onTap: _edit,
        borderRadius: BorderRadius.circular(22),
        child: const Padding(
          padding: EdgeInsets.all(6),
          child: Icon(Icons.edit_outlined, color: K.gold, size: 28),
        ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hasHeader)
            Container(
              margin: const EdgeInsets.fromLTRB(14, 12, 14, 4),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: K.cream,
                borderRadius: BorderRadius.circular(K.rBox),
                border: Border.all(color: K.gold, width: K.boxBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (at > 0)
                    Row(
                      children: [
                        const Icon(Icons.event, color: K.blue, size: 16),
                        const SizedBox(width: 6),
                        Text(formatSavedDate(at),
                            style: const TextStyle(
                                color: K.navy,
                                fontSize: 14,
                                fontWeight: FontWeight.w600)),
                      ],
                    ),
                  if (notes.isNotEmpty) ...[
                    if (at > 0) const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.sticky_note_2_outlined,
                            color: K.blue, size: 16),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(notes,
                              style: const TextStyle(
                                  color: K.navy, fontSize: 14, height: 1.35)),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(14),
              itemCount: lines.length,
              itemBuilder: (context, i) {
                final Map<String, dynamic> line =
                    (lines[i] as Map).cast<String, dynamic>();
                final bool mine = (line['mine'] ?? false) as bool;
                final String primary = (line['primary'] ?? '') as String;
                final String secondary = (line['secondary'] ?? '') as String;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child:
                      KBubble(primary: primary, secondary: secondary, mine: mine),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

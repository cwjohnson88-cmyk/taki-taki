/// Saved — your study PHRASES (bookmarked from Learn), CONVERSATION transcripts,
/// and PHOTOS. Teal function color. On-device only.
library;

import 'dart:io';

import 'package:flutter/material.dart';

import '../app_prefs.dart';
import '../pipeline/adapters/google_cloud_tts.dart';
import '../pipeline/adapters/hybrid_synthesizer.dart';
import '../pipeline/adapters/offline_synthesizer.dart';
import '../pipeline/synthesizer.dart';
import '../saved/conversation_saver.dart';
import '../saved/saved_store.dart';
import '../i18n/i18n.dart';
import '../taki.dart';
import 'practice_screen.dart';
import 'taki_ui.dart';

const Color _teal = Color(0xFF0D9488);

class SavedScreen extends StatefulWidget {
  const SavedScreen({super.key, required this.prefs});
  final AppPrefs prefs;

  @override
  State<SavedScreen> createState() => _SavedScreenState();
}

class _SavedScreenState extends State<SavedScreen> {
  static final Color _c = takiFn('saved').base; // teal
  late final Synthesizer _tts = HybridSynthesizer(
    GoogleCloudTts(() => widget.prefs.googleApiKey,
        gain: () => widget.prefs.volumeBoost),
    OfflineSynthesizer(),
    () => widget.prefs.googleApiKey.isNotEmpty,
  );

  SavedStore? _store;
  int _tab = 0; // 0 = phrases, 1 = conversations, 2 = photos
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

  /// Photo deletion removes the image file from disk — irreversible, so ask.
  Future<bool> _confirmDeletePhoto() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        backgroundColor: T.surface,
        title: Text(tr('sv_deletePhotoTitle'),
            style: TextStyle(color: T.text, fontFamily: 'Sora')),
        content: Text(tr('sv_deletePhotoBody'),
            style: TextStyle(color: T.subtext)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('cancel'), style: TextStyle(color: T.subtext)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(tr('sv_delete'),
                style: const TextStyle(color: Color(0xFFE5484D))),
          ),
        ],
      ),
    );
    return ok == true;
  }

  @override
  Widget build(BuildContext context) {
    final SavedStore? store = _store;
    final List<Map<String, dynamic>> phrases = store?.phrases ?? [];
    final List<Map<String, dynamic>> convos = store?.conversations ?? [];
    final List<Map<String, dynamic>> pics = store?.photos ?? [];
    return TakiFrame(
      color: _c,
      title: tr('fn_saved'),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
            child: Row(
              children: [
                _segment(tr('sav_phrases'), 0, phrases.length),
                const SizedBox(width: 8),
                _segment(tr('sav_chats'), 1, convos.length),
                const SizedBox(width: 8),
                _segment(tr('sav_photos'), 2, pics.length),
              ],
            ),
          ),
          Expanded(
            child: store == null
                ? Center(child: CircularProgressIndicator(color: _c))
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
      child: Material(
        color: active ? _c : T.surface,
        borderRadius: BorderRadius.circular(T.rPill),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => setState(() => _tab = index),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(T.rPill),
              border: active ? null : Border.all(color: _c, width: 1.5),
            ),
            child: Text('$label${count > 0 ? ' ($count)' : ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: active ? Colors.white : T.subtext,
                    fontSize: 15,
                    fontWeight: FontWeight.w800)),
          ),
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
              Icon(icon, color: T.subtext, size: 54),
              const SizedBox(height: 14),
              Text(text,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: T.subtext, fontSize: 16, height: 1.5)),
            ],
          ),
        ),
      );

  Widget _phrasesList(List<Map<String, dynamic>> phrases) {
    if (phrases.isEmpty) {
      return _empty(Icons.lightbulb_outline_rounded, tr('sav_noPhrases'));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 6),
          child: Row(
            children: [
              Icon(Icons.school_rounded, color: T.fg(_c), size: 18),
              const SizedBox(width: 8),
              Text(tr('sav_practice'),
                  style: TextStyle(
                      color: T.subtext,
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.4)),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 16),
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
    return InkWell(
      borderRadius: BorderRadius.circular(T.rCard),
      // Tap the phrase (anywhere but the speaker) to open it for practice.
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => PracticeScreen(
          prefs: widget.prefs,
          only: <Map<String, dynamic>>[p],
          onDelete: () async {
            await _store?.removePhrase(index);
            if (mounted) setState(() {});
          },
        ),
      )),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.fromLTRB(15, 13, 8, 13),
        decoration: BoxDecoration(
          color: T.surface,
          borderRadius: BorderRadius.circular(T.rCard),
          border: Border.all(color: _c, width: 1.5),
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
                      style: TextStyle(color: T.subtext, fontSize: 14)),
                if (prompt.isNotEmpty) const SizedBox(height: 3),
                Text(translation,
                    style: TextStyle(
                        color: T.text,
                        fontSize: 21,
                        fontWeight: FontWeight.w700)),
                if (pron.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: _c.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(pron,
                        style: TextStyle(
                            color: T.fg(_c),
                            fontSize: 15,
                            fontWeight: FontWeight.w700)),
                  ),
                ],
              ],
            ),
          ),
            IconButton(
              icon: Icon(Icons.volume_up_rounded, color: T.fg(_c), size: 28),
              onPressed: () => _play(translation, tgt),
            ),
          ],
        ),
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
              takiChatGlyph(size: 64, color: T.subtext),
              const SizedBox(height: 16),
              Text(
                  tr('sav_noConvos'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: T.subtext, fontSize: 16, height: 1.5)),
            ],
          ),
        ),
      );
    }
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
        _searchField(tr('sav_searchHint')),
        Expanded(
          child: shown.isEmpty
              ? Center(
                  child: Text(trv('sav_noMatches', {'q': _query.trim()}),
                      style: TextStyle(color: T.subtext, fontSize: 15)))
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 16),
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
      padding: const EdgeInsets.fromLTRB(14, 2, 14, 6),
      child: TextField(
        controller: _searchCtl,
        onChanged: (String v) => setState(() => _query = v),
        style: TextStyle(color: T.text),
        decoration: InputDecoration(
          isDense: true,
          hintText: hint,
          hintStyle: TextStyle(color: T.subtext),
          prefixIcon: Icon(Icons.search_rounded, color: T.fg(_c)),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  icon: Icon(Icons.clear_rounded, color: T.subtext),
                  onPressed: () {
                    _searchCtl.clear();
                    setState(() => _query = '');
                  },
                ),
          filled: true,
          fillColor: T.surface,
          enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(T.rPill),
              borderSide: BorderSide(color: _c, width: 1.5)),
          focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(T.rPill),
              borderSide: BorderSide(color: _c, width: 2)),
        ),
      ),
    );
  }

  Widget _convoCard(Map<String, dynamic> c, int index) {
    final String title = (c['title'] ?? tr('sav_conversation')) as String;
    final List<dynamic> lines = (c['lines'] ?? <dynamic>[]) as List<dynamic>;
    final int at = (c['at'] ?? 0) as int;
    final String sub = at > 0
        ? '${formatSavedDate(at)} · ${lines.length} lines'
        : '${lines.length} lines';
    return InkWell(
      onTap: () async {
        await Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) =>
                _ConversationView(store: _store!, index: index, convo: c)));
        if (mounted) setState(() {});
      },
      borderRadius: BorderRadius.circular(T.rCard),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.fromLTRB(15, 14, 8, 14),
        decoration: BoxDecoration(
          color: T.surface,
          borderRadius: BorderRadius.circular(T.rCard),
          border: Border.all(color: _c, width: 1.5),
        ),
        child: Row(
          children: [
            takiChatGlyph(size: 34, color: T.fg(_c)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                          color: T.text,
                          fontSize: 17,
                          fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: T.subtext, fontSize: 14)),
                ],
              ),
            ),
            IconButton(
              icon: Icon(Icons.delete_outline_rounded,
                  color: T.subtext, size: 24),
              // One mis-tap next to a tappable card used to destroy a transcript
              // with no confirm and no undo. Deleting still happens instantly
              // (no modal in the way) but is reversible for a few seconds.
              onPressed: () async {
                final SavedStore? st = _store;
                if (st == null) return;
                final List<Map<String, dynamic>> list = st.conversations;
                if (index < 0 || index >= list.length) return;
                final Map<String, dynamic> removed = list[index];
                await st.removeConversation(index);
                if (!mounted) return;
                setState(() {});
                ScaffoldMessenger.of(context)
                  ..hideCurrentSnackBar()
                  ..showSnackBar(SnackBar(
                    content: Text(tr('sv_deleted')),
                    duration: const Duration(seconds: 5),
                    action: SnackBarAction(
                      label: tr('sv_undo'),
                      onPressed: () async {
                        await st.restoreConversation(index, removed);
                        if (mounted) setState(() {});
                      },
                    ),
                  ));
              },
            ),
            Icon(Icons.chevron_right_rounded, color: T.fg(_c), size: 24),
          ],
        ),
      ),
    );
  }

  Widget _photosList(List<Map<String, dynamic>> pics) {
    if (pics.isEmpty) {
      return _empty(Icons.photo_camera_back_outlined, tr('sav_noPhotos'));
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 16),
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
      borderRadius: BorderRadius.circular(T.rCard),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: T.surface,
          borderRadius: BorderRadius.circular(T.rCard),
          border: Border.all(color: _c, width: 1.5),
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
                      color: T.subtext,
                      child: const Icon(Icons.broken_image, color: Colors.white)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(translation.isEmpty ? tr('sav_noText') : translation,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: T.text,
                      fontSize: 16,
                      fontWeight: FontWeight.w600)),
            ),
            IconButton(
              icon: Icon(Icons.delete_outline_rounded,
                  color: T.subtext, size: 24),
              // Confirm rather than undo: removePhoto() deletes the image FILE
              // from disk, so there is nothing to restore afterwards.
              onPressed: () async {
                final bool ok = await _confirmDeletePhoto();
                if (!ok || !mounted) return;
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
    return TakiFrame(
      color: _teal,
      title: tr('sav_photo'),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          if (f.existsSync())
            ClipRRect(
              borderRadius: BorderRadius.circular(T.rCard),
              child: Image.file(f),
            ),
          const SizedBox(height: 14),
          if (recognized.isNotEmpty) ...[
            TakiMetaCard(
                color: _teal,
                meta: src.isEmpty ? tr('sav_text') : languageLabel(src),
                text: recognized,
                big: false),
            const SizedBox(height: 10),
          ],
          TakiMetaCard(
              color: _teal,
              tint: true,
              meta: tgt.isEmpty ? tr('sav_translation') : languageLabel(tgt),
              text: translation.isEmpty ? tr('sav_noText') : translation),
        ],
      ),
    );
  }
}

/// Transcript of a saved conversation, with an editable date + name + notes header.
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
      dialogTitle: tr('sav_editConvo'),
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
    final String title = (c['title'] ?? tr('sav_conversation')) as String;
    final List<dynamic> lines = (c['lines'] ?? <dynamic>[]) as List<dynamic>;
    final int at = (c['at'] ?? 0) as int;
    final String notes = (c['notes'] ?? '') as String;
    final bool hasHeader = at > 0 || notes.isNotEmpty;
    final Color on = T.on(_teal);
    return TakiFrame(
      color: _teal,
      title: title,
      trailing: InkWell(
        onTap: _edit,
        borderRadius: BorderRadius.circular(22),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(Icons.edit_outlined, color: on, size: 26),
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
                color: T.surface,
                borderRadius: BorderRadius.circular(T.rCard),
                border: Border.all(color: _teal, width: 1.5),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (at > 0)
                    Row(
                      children: [
                        Icon(Icons.event_rounded, color: T.fg(_teal), size: 16),
                        const SizedBox(width: 6),
                        Text(formatSavedDate(at),
                            style: TextStyle(
                                color: T.text,
                                fontSize: 14,
                                fontWeight: FontWeight.w700)),
                      ],
                    ),
                  if (notes.isNotEmpty) ...[
                    if (at > 0) const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.sticky_note_2_outlined,
                            color: T.fg(_teal), size: 16),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(notes,
                              style: TextStyle(
                                  color: T.text, fontSize: 14, height: 1.35)),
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
                return _TxBubble(
                    primary: primary, secondary: secondary, mine: mine);
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// A transcript bubble: mine = tinted teal on the right, theirs = surface on the left.
class _TxBubble extends StatelessWidget {
  const _TxBubble(
      {required this.primary, required this.secondary, required this.mine});
  final String primary;
  final String secondary;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: mine
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(12),
        constraints: BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width * 0.80),
        decoration: BoxDecoration(
          color: mine ? _teal.withValues(alpha: 0.12) : T.surface,
          borderRadius: BorderRadius.circular(T.rCard),
          border: Border.all(color: mine ? _teal : T.border, width: 1.5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(primary,
                style: TextStyle(
                    color: T.text, fontSize: 18, fontWeight: FontWeight.w700)),
            if (secondary.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(secondary,
                  style: TextStyle(color: T.subtext, fontSize: 14)),
            ],
          ],
        ),
      ),
    );
  }
}

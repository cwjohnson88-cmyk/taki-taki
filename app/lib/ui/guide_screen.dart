/// How-to guide — a page-by-page, feature-by-feature walkthrough of the whole
/// app so a first-time traveler can operate it fluently. Opened from Settings.
/// Every string is localized (i18n), so it appears in the owner's language.
/// Function sections reuse the hub's colors + icons so the guide maps 1:1 onto
/// the tiles the user sees on the home screen.
library;

import 'package:flutter/material.dart';

import '../i18n/i18n.dart';
import '../taki.dart';
import 'taki_ui.dart';

/// One guide section: an accent [color] + [icon], a [title], and a [body].
class _Sec {
  const _Sec(this.color, this.icon, this.title, this.body);
  final Color color;
  final IconData icon;
  final String title;
  final String body;
}

class GuideScreen extends StatelessWidget {
  const GuideScreen({super.key});

  static const Color _c = T.indigo;

  List<_Sec> _sections() {
    // Function sections pull their color + icon straight from the hub list so
    // the guide visually matches the tiles; the title reuses the same fn_* key.
    _Sec fn(String key, String descKey) {
      final TakiFn f = takiFn(key);
      return _Sec(f.base, f.icon, tr('fn_$key'), tr(descKey));
    }

    return <_Sec>[
      _Sec(_c, Icons.swap_horiz_rounded, tr('guide_langs_t'),
          tr('guide_langs_d')),
      fn('quickchat', 'guide_quickchat_d'),
      fn('phonelink', 'guide_phonelink_d'),
      fn('seminar', 'guide_seminar_d'),
      fn('interpreter', 'guide_interpreter_d'),
      fn('camera', 'guide_camera_d'),
      fn('listen', 'guide_listen_d'),
      fn('message', 'guide_message_d'),
      fn('learn', 'guide_learn_d'),
      fn('saved', 'guide_saved_d'),
      fn('flashcards', 'guide_flashcards_d'),
      _Sec(_c, Icons.keyboard_rounded, tr('guide_keyboard_t'),
          tr('guide_keyboard_d')),
      _Sec(_c, Icons.settings_rounded, tr('guide_settings_t'),
          tr('guide_settings_d')),
      _Sec(_c, Icons.lightbulb_rounded, tr('guide_tips_t'), tr('guide_tips_d')),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final List<_Sec> secs = _sections();
    return TakiFrame(
      color: _c,
      neutral: true,
      title: tr('guide_title'),
      body: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
        itemCount: secs.length + 1,
        separatorBuilder: (_, __) => const SizedBox(height: 12),
        itemBuilder: (BuildContext context, int i) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(tr('guide_intro'),
                  style: TextStyle(color: T.text, fontSize: 16, height: 1.5)),
            );
          }
          return _card(secs[i - 1]);
        },
      ),
    );
  }

  Widget _card(_Sec s) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: s.color, width: 1.5),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: s.color.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(s.icon, color: T.fg(s.color), size: 24),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.title,
                    style: TextStyle(
                        fontFamily: 'Sora',
                        color: T.text,
                        fontSize: 17,
                        fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(s.body,
                    style:
                        TextStyle(color: T.subtext, fontSize: 14, height: 1.5)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

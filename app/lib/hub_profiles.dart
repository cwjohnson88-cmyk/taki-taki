/// Workspace profiles — tailor the home hub to who's using it. A café counter,
/// an airline desk, a classroom, and a home user all want different tools, so
/// each profile shows only its relevant function tiles (and whether the
/// client-facing "Ask language" button appears). Purely a presentation filter;
/// every feature still exists, profiles just declutter the entry screen.
library;

import 'package:flutter/material.dart';

class HubProfile {
  const HubProfile(this.key, this.name, this.icon, this.fns, {this.ask = false});

  final String key;
  final String name;
  final IconData icon;

  /// Function tile keys this profile shows (order follows kFunctions).
  final Set<String> fns;

  /// Show the client-facing "Ask language" button (counter/kiosk use).
  final bool ask;
}

/// The full set of function keys (mirrors kFunctions in taki.dart).
const Set<String> _all = {
  'quickchat', 'phonelink', 'seminar', 'interpreter', 'camera',
  'listen', 'learn', 'message', 'saved', 'flashcards',
};

const List<HubProfile> kHubProfiles = [
  HubProfile('full', 'Home · Full', Icons.home_rounded, _all),
  HubProfile('counter', 'Café · Counter', Icons.storefront_rounded,
      {'quickchat', 'camera', 'message'}, ask: true),
  HubProfile('frontdesk', 'Front Desk · Airline', Icons.flight_rounded,
      {'quickchat', 'camera', 'message', 'phonelink'}, ask: true),
  HubProfile('classroom', 'Classroom', Icons.school_rounded,
      {'seminar', 'quickchat', 'learn', 'flashcards'}, ask: true),
  HubProfile('events', 'Events · Interpreter', Icons.record_voice_over_rounded,
      {'interpreter', 'seminar', 'quickchat'}, ask: true),
];

HubProfile hubProfileFor(String key) =>
    kHubProfiles.firstWhere((p) => p.key == key, orElse: () => kHubProfiles.first);

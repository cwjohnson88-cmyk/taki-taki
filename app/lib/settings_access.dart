/// A tiny global hook so any screen's [TakiFrame] can open Settings without
/// threading `prefs`/`machine` through every widget. main.dart installs the
/// opener once; it pushes the Settings route, which keeps the current screen
/// (and any live Phone Link / Seminar connection) mounted underneath.
library;

import 'package:flutter/widgets.dart';

typedef SettingsOpener = void Function(BuildContext context);

class SettingsAccess {
  SettingsAccess._();

  static SettingsOpener? opener;

  /// True once main.dart has wired the opener (i.e. after first run).
  static bool get available => opener != null;

  static void open(BuildContext context) => opener?.call(context);
}
